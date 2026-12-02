local config = require("config")
local curl = require("plenary.curl")
local json = require("json")
local base64 = require'base64'

local M = {}
local actions = {}
local search_ns = vim.api.nvim_create_namespace("zoekt_search_highlights")

-- Escape regex special characters for exact Zoekt repo filter matching
local function escape_regex(value)
  return (value:gsub("([%.%*%+%?%^%$%{%}%(%)%|%[%]%\\])", "\\%1"))
end

local function get_server_url()
  local url = config.server_url or "http://localhost:6070"
  return (url:gsub("/+$", ""))
end

local function normalize_repos(repos)
  local list = {}
  local seen = {}

  local function add_name(name)
    if type(name) ~= "string" then
      return
    end
    local trimmed = vim.trim(name)
    if trimmed ~= "" and not seen[trimmed] then
      seen[trimmed] = true
      table.insert(list, trimmed)
    end
  end

  if type(repos) == "string" then
    local trimmed = vim.trim(repos)
    local lower = trimmed:lower()
    if trimmed ~= "" and lower ~= "none" and lower ~= "all" then
      for token in trimmed:gmatch("[^,%s]+") do
        add_name(token)
      end
    end
  elseif type(repos) == "table" then
    for _, item in ipairs(repos) do
      add_name(item)
    end
  end

  return list
end

local function get_selected_repos()
  if type(config.SelectedRepos) ~= "table" then
    config.SelectedRepos = normalize_repos(config.SelectedRepos)
  end
  return config.SelectedRepos
end

local function build_repo_filter(repos)
  local list = repos or get_selected_repos()
  if #list == 0 then
    return ""
  end
  if #list == 1 then
    return "r:^" .. escape_regex(list[1]) .. "$"
  end
  local escaped = {}
  for _, name in ipairs(list) do
    table.insert(escaped, escape_regex(name))
  end
  return "r:^(" .. table.concat(escaped, "|") .. ")$"
end

local function build_scope_text()
  local scope_parts = {}
  local repo_filter = build_repo_filter()
  if repo_filter ~= "" then
    table.insert(scope_parts, repo_filter)
  end
  if config.SearchFilter and config.SearchFilter ~= "" then
    table.insert(scope_parts, config.SearchFilter)
  end
  return table.concat(scope_parts, " ")
end

local function build_full_query(query)
  local scope_text = build_scope_text()
  if scope_text ~= "" then
    return scope_text .. " " .. query
  end
  return query
end

local function build_file_query(query)
  local parts = {}
  for token in query:gmatch("%S+") do
    local lower = token:lower()
    if lower:match("^%-?f:")
      or lower:match("^%-?file:")
      or lower:match("^%-?r:")
      or lower:match("^%-?repo:")
      or lower:match("^case:")
    then
      table.insert(parts, token)
    else
      table.insert(parts, "f:" .. token)
    end
  end
  return build_full_query(table.concat(parts, " "))
end

local function format_api_error(response, default_prefix)
  local detail = tostring(response and response.status or "unknown")
  if response and response.body and response.body ~= "" then
    local ok, err_json = pcall(json.decode, response.body)
    if ok and type(err_json) == "table" and err_json.Error and err_json.Error ~= "" then
      detail = err_json.Error
    end
  end
  return default_prefix .. detail
end

local function fetch_repositories(callback)
  local api_endpoint = get_server_url() .. "/api/list"
  local post_data = { Q = "" }

  curl.post({
    url = api_endpoint,
    body = json.encode(post_data),
    headers = {
      ["Content-Type"] = "application/json",
      ["Accept"] = "application/json",
    },
    timeout = config.curl_timeout,
    on_error = function(err)
      vim.schedule(function()
        local msg = (type(err) == "table" and err.message) or tostring(err)
        callback(nil, "Error: Could not list Zoekt repositories: " .. msg)
      end)
    end,
    callback = function(response)
      vim.schedule(function()
        if response.status ~= 200 then
          callback(nil, format_api_error(response, "Error: Could not list Zoekt repositories. Status: "))
          return
        end

        local ok, data = pcall(json.decode, response.body)
        if not ok or not data then
          callback(nil, "Error parsing Zoekt repository list")
          return
        end

        local raw_repos = (data.List and data.List.Repos) or data.Repos or {}
        local repos = {}
        for _, item in ipairs(raw_repos) do
          local name = item.Repository and item.Repository.Name
          if name and name ~= "" then
            table.insert(repos, name)
          end
        end
        table.sort(repos, function(a, b)
          local al, bl = a:lower(), b:lower()
          if al == bl then
            return a < b
          end
          return al < bl
        end)

        callback(repos, nil)
      end)
    end,
  })
end

local function refresh_statusline()
  vim.cmd("redrawstatus")
end

-- Function to set search filter
actions.set_search_filter = function(filter)
  -- If no filter provided, ask the user
  if not filter or filter == "" then
    vim.ui.input({ prompt = "Set search filter: ", default = config.SearchFilter }, function(input)
      if input then -- input can be empty to clear the filter
        config.SearchFilter = input
        refresh_statusline()
        vim.notify("Search filter set to: '" .. input .. "'", vim.log.levels.INFO)
      end
    end)
    return
  end

  -- Set the filter directly if provided
  config.SearchFilter = filter
  refresh_statusline()
  vim.notify("Search filter set to: '" .. filter .. "'", vim.log.levels.INFO)
end

-- Return formatted statusline string for active Zoekt scope (empty when no repo/filter active)
actions.statusline = function()
  local parts = {}
  local repos = get_selected_repos()
  if #repos > 0 then
    table.insert(parts, table.concat(repos, ","))
  end
  if config.SearchFilter and config.SearchFilter ~= "" then
    table.insert(parts, config.SearchFilter)
  end
  if #parts == 0 then
    return ""
  end
  return "[Zoekt: " .. table.concat(parts, " | ") .. "]"
end

-- Function to list indexed repositories from Zoekt /api/list
actions.list_repos = function(callback)
  if type(callback) == "function" then
    fetch_repositories(callback)
    return
  end

  local notify_id = vim.notify("Fetching Zoekt repositories...", vim.log.levels.INFO)
  fetch_repositories(function(repos, err)
    if err then
      vim.notify(err, vim.log.levels.ERROR, { replace = notify_id })
      return
    end

    vim.notify("Fetched " .. #repos .. " repositories", vim.log.levels.INFO, { replace = notify_id })

    if #repos == 0 then
      vim.notify("No repositories found in Zoekt", vim.log.levels.INFO)
      return
    end

    local active_set = {}
    for _, name in ipairs(get_selected_repos()) do
      active_set[name] = true
    end

    vim.ui.select(repos, {
      prompt = "Zoekt Repositories (" .. #repos .. ")",
      format_item = function(repo)
        if active_set[repo] then
          return repo .. " [active]"
        end
        return repo
      end,
    }, function(_, _) end)
  end)
end

local function notify_selected_repos(selected_list)
  if #selected_list == 0 then
    vim.notify("Repository filter cleared (All Repositories)", vim.log.levels.INFO)
  else
    local filter = build_repo_filter(selected_list)
    vim.notify("Selected repositories: " .. table.concat(selected_list, ", ") .. " (" .. filter .. ")", vim.log.levels.INFO)
  end
end

local function open_repo_multiselect(repos)
  local selected = {}
  for _, name in ipairs(get_selected_repos()) do
    selected[name] = true
  end
  local dirty = false

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_option(buf, "buftype", "nofile")
  vim.api.nvim_buf_set_option(buf, "bufhidden", "wipe")
  vim.api.nvim_buf_set_option(buf, "swapfile", false)

  local function count_selected()
    local n = 0
    for _, name in ipairs(repos) do
      if selected[name] then
        n = n + 1
      end
    end
    return n
  end

  local function build_lines()
    local lines = {}
    local all_checked = count_selected() == 0
    table.insert(lines, (all_checked and "[x] " or "[ ] ") .. "All Repositories (None - search all)")
    for _, name in ipairs(repos) do
      table.insert(lines, (selected[name] and "[x] " or "[ ] ") .. name)
    end
    return lines
  end

  local function render()
    local lines = build_lines()
    vim.api.nvim_buf_set_option(buf, "modifiable", true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_set_option(buf, "modifiable", false)
  end

  local initial_lines = build_lines()
  local max_line_width = 0
  for _, line in ipairs(initial_lines) do
    if #line > max_line_width then
      max_line_width = #line
    end
  end

  local title = " Zoekt Repo Select (Space/Tab: toggle, Enter: confirm, c: clear, q: cancel) "
  local width = math.min(math.max(max_line_width + 4, #title + 2), math.max(20, math.floor(vim.o.columns * 0.85)))
  local height = math.min(#initial_lines, math.max(1, math.floor(vim.o.lines * 0.6)))
  local win_opts = {
    relative = "editor",
    width = width,
    height = height,
    col = math.floor((vim.o.columns - width) / 2),
    row = math.floor((vim.o.lines - height) / 2),
    border = "rounded",
    style = "minimal",
  }
  if vim.fn.has("nvim-0.9") == 1 then
    win_opts.title = title
    win_opts.title_pos = "center"
  end

  render()
  local win = vim.api.nvim_open_win(buf, true, win_opts)
  vim.api.nvim_win_set_option(win, "cursorline", true)
  vim.api.nvim_win_set_option(win, "wrap", false)

  local function close_win()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  local function toggle_current(advance)
    local row = vim.api.nvim_win_get_cursor(win)[1]
    dirty = true
    if row == 1 then
      selected = {}
    else
      local repo_name = repos[row - 1]
      if repo_name then
        if selected[repo_name] then
          selected[repo_name] = nil
        else
          selected[repo_name] = true
        end
      end
    end
    render()
    if advance and row < #repos + 1 then
      vim.api.nvim_win_set_cursor(win, { row + 1, 0 })
    end
  end

  local function confirm()
    local result = {}
    if not dirty then
      local row = vim.api.nvim_win_get_cursor(win)[1]
      if row > 1 and repos[row - 1] then
        table.insert(result, repos[row - 1])
      end
    else
      for _, name in ipairs(repos) do
        if selected[name] then
          table.insert(result, name)
        end
      end
    end
    config.SelectedRepos = result
    close_win()
    refresh_statusline()
    notify_selected_repos(result)
  end

  local map_opts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "<Space>", function() toggle_current(false) end, map_opts)
  vim.keymap.set("n", "<Tab>", function() toggle_current(true) end, map_opts)
  vim.keymap.set("n", "<CR>", confirm, map_opts)
  vim.keymap.set("n", "c", function()
    dirty = true
    selected = {}
    render()
  end, map_opts)
  vim.keymap.set("n", "a", function()
    dirty = true
    if count_selected() == #repos then
      selected = {}
    else
      selected = {}
      for _, name in ipairs(repos) do
        selected[name] = true
      end
    end
    render()
  end, map_opts)
  vim.keymap.set("n", "q", close_win, map_opts)
  vim.keymap.set("n", "<Esc>", close_win, map_opts)
end

-- Function to select one or more repositories to filter Zoekt searches
actions.select_repo = function(repo_arg)
  if type(repo_arg) == "table" or (type(repo_arg) == "string" and vim.trim(repo_arg) ~= "") then
    local normalized = normalize_repos(repo_arg)
    config.SelectedRepos = normalized
    refresh_statusline()
    notify_selected_repos(normalized)
    return
  end

  local notify_id = vim.notify("Fetching Zoekt repositories...", vim.log.levels.INFO)
  fetch_repositories(function(repos, err)
    if err then
      vim.notify(err, vim.log.levels.ERROR, { replace = notify_id })
      return
    end

    vim.notify("Fetched " .. #repos .. " repositories", vim.log.levels.INFO, { replace = notify_id })
    open_repo_multiselect(repos)
  end)
end

-- Function to toggle debug mode
actions.toggle_debug_mode = function()
  config.DebugMode = not config.DebugMode
  local status = config.DebugMode and "enabled" or "disabled"
  vim.notify("Zoekt debug mode " .. status, vim.log.levels.INFO)
end

-- Function to display configuration settings
actions.display_config = function()
  local config_items = {}
  
  for key, value in pairs(config) do
    local formatted
    if type(value) == "table" then
      formatted = #value > 0 and table.concat(value, ", ") or "(all)"
    else
      formatted = tostring(value)
    end
    table.insert(config_items, { key = key, value = formatted })
  end
  table.sort(config_items, function(a, b)
    return a.key < b.key
  end)
  
  vim.ui.select(config_items, {
    prompt = "Zoekt Configuration",
    format_item = function(item)
      return item.key .. ": " .. item.value
    end
  }, function(_, _) end)
end

-- Function to perform search and display results
actions.search_code = function(query)
  -- If no query provided, ask the user
  if not query or query == "" then
    local scope_text = build_scope_text()
    local prompt = scope_text ~= "" and ("Search code [" .. scope_text .. "]: ") or "Search code: "
    vim.ui.input({ prompt = prompt }, function(input)
      if input and input ~= "" then
        actions.search_code(input)
      end
    end)
    return
  end

  -- Apply repo filter and search filter to query if set
  local full_query = build_full_query(query)

  -- Show searching indicator
  local notify_id = vim.notify("Searching for: " .. full_query, vim.log.levels.INFO)

  -- Get zoekt server URL from config
  local api_endpoint = get_server_url() .. "/api/search"

  -- Prepare POST request data
  local post_data = {
    Q = full_query
  }

  -- Perform API request
  curl.post({
    url = api_endpoint,
    body = json.encode(post_data),
    headers = {
      ["Content-Type"] = "application/json",
      ["Accept"] = "application/json",
    },
    timeout = config.curl_timeout,
    on_error = function(err)
      vim.schedule(function()
        local msg = (type(err) == "table" and err.message) or tostring(err)
        vim.notify("Error: Could not connect to Zoekt server: " .. msg, vim.log.levels.ERROR, {
          replace = notify_id
        })
      end)
    end,
    callback = function(response)
      -- Schedule to run on the main Neovim thread
      vim.schedule(function()
        -- Clear the searching notification
        vim.notify("Search complete", vim.log.levels.INFO, {
          replace = notify_id
        })
        
        if response.status ~= 200 then
          vim.notify(format_api_error(response, "Error: Could not connect to Zoekt server. Status: "), vim.log.levels.ERROR)
          return
        end

        -- Debug mode: print the response body
        if config.DebugMode then
          -- popup a buffer containing the response and the query
          local buf = vim.api.nvim_create_buf(false, true)
          vim.api.nvim_buf_set_lines(buf, 0, -1, false, { response.body, json.encode(post_data) })        
          local win = vim.api.nvim_open_win(buf, true, {
            relative = 'editor',
            width = math.floor(vim.o.columns * 0.8),
            height = math.floor(vim.o.lines * 0.8),
            col = math.floor((vim.o.columns - vim.o.columns * 0.8) / 2),
            row = math.floor((vim.o.lines - vim.o.lines * 0.8) / 2),
            border = 'rounded',
            style = 'minimal'
          })
          vim.api.nvim_win_set_option(win, 'winhl', 'Normal:Normal')
          vim.api.nvim_win_set_option(win, 'wrap', true)
          vim.api.nvim_win_set_option(win, 'scrolloff', 0)
          vim.api.nvim_win_set_option(win, 'foldmethod', 'manual')
          vim.api.nvim_win_set_option(win, 'foldenable', false)
          vim.api.nvim_win_set_option(win, 'cursorline', true)
          vim.api.nvim_win_set_option(win, 'cursorcolumn', true)
          return
        end

        -- Parse JSON response
        local ok, results = pcall(json.decode, response.body)
        if not ok or not results then
          vim.notify("Error parsing search results", vim.log.levels.ERROR)
          return
        end

        -- Format results for selection UI - flat format with no separate file entries
        local select_items = {}
        
        -- Check if we have file results
        if results.Result and results.Result.Files and #results.Result.Files > 0 then
          local match_count = 0
          
          for _, file in ipairs(results.Result.Files) do
            -- Add line matches if available
            if file.LineMatches then
              for _, match in ipairs(file.LineMatches) do
                match_count = match_count + 1
                local line_num = match.LineNumber
                if not line_num or line_num < 1 then line_num = 1 end
                
                -- Decode base64 line content if present
                local line_text = match.Line or ""
                local decoded = ""
                
                if line_text ~= "" then
                  decoded = base64.decode(line_text) or "[Failed to decode content]"
                  -- Remove trailing newlines
                  decoded = decoded:gsub("[\r\n]+$", "")
                  -- Replace newlines with spaces for display
                  decoded = decoded:gsub("[\r\n]+", " … ")
                end
                
                local match_entry = {
                  filename = file.FileName,
                  line_number = line_num,
                  content = decoded
                }
                
                table.insert(select_items, match_entry)
              end
            end
          end
          
          -- Use vim.ui.select to display and select from search results
          vim.ui.select(select_items, {
            prompt = "Search results for: " .. full_query .. " (" .. match_count .. " matches in " .. #results.Result.Files .. " files)",
            format_item = function(item)
              -- Format as filename:linenum->content
              return item.filename .. ":" .. item.line_number .. "->" .. item.content
            end
          }, function(item)
            -- If a match was selected, navigate to the file and line
            if item then
              -- Open the file and jump to the line
              vim.cmd("edit " .. vim.fn.fnameescape(item.filename))
              vim.api.nvim_win_set_cursor(0, {item.line_number, 0})
              -- Center the view on the line
              vim.cmd("normal! zz")
            end
          end)
        else
          vim.notify("No results found for: " .. full_query, vim.log.levels.INFO)
          return
        end
      end)
    end
  })
end

local function open_match(match, open_cmd)
  if not match then
    return
  end
  vim.cmd(open_cmd .. " " .. vim.fn.fnameescape(match.filename))
  vim.api.nvim_win_set_cursor(0, { match.line_number, 0 })
  vim.cmd("normal! zz")
end

local function render_search_buffer(buf, full_query, results)
  local lines = {}
  local matches = {} -- Store match data for jumping (keyed by 1-based line number)
  local highlights = {}

  if results.Result and results.Result.Files and #results.Result.Files > 0 then
    table.insert(lines, "Search results for: " .. full_query)
    table.insert(highlights, { 0, 0, #lines[1], "Title", 100 })

    local summary = "Matches: " .. (results.Result.MatchCount or 0) .. " in " .. #results.Result.Files .. " files  (CR: jump, r: refresh, q: close)"
    table.insert(lines, summary)
    table.insert(highlights, { 1, 0, #summary, "Comment", 100 })
    table.insert(lines, "") -- Empty line

    for _, file in ipairs(results.Result.Files) do
      if file.LineMatches then
        for _, match in ipairs(file.LineMatches) do
          local line_num = match.LineNumber
          if not line_num or line_num < 1 then line_num = 1 end

          -- Decode base64 line content if present
          local line_text = match.Line or ""
          local decoded = ""

          if line_text ~= "" then
            decoded = base64.decode(line_text) or "[Failed to decode content]"
            decoded = decoded:gsub("[\r\n]+$", "")
            decoded = decoded:gsub("[\r\n]+", " … ")
          end

          local line_num_str = tostring(line_num)
          local display_line = string.format("%s:%s: %s", file.FileName, line_num_str, decoded)
          table.insert(lines, display_line)

          local line_idx = #lines - 1 -- 0-based for extmarks
          local file_end = #file.FileName
          local lnum_start = file_end + 1
          local lnum_end = lnum_start + #line_num_str
          local content_start = lnum_end + 2 -- ": "

          table.insert(highlights, { line_idx, 0, file_end, "Directory", 100 })
          table.insert(highlights, { line_idx, lnum_start, lnum_end, "Number", 100 })

          if type(match.LineFragments) == "table" then
            for _, frag in ipairs(match.LineFragments) do
              if type(frag.LineOffset) == "number" and type(frag.MatchLength) == "number" and frag.MatchLength > 0 then
                local start_col = content_start + frag.LineOffset
                local end_col = math.min(#display_line, start_col + frag.MatchLength)
                if start_col >= content_start and end_col > start_col then
                  table.insert(highlights, { line_idx, start_col, end_col, "Search", 200 })
                end
              end
            end
          end

          matches[#lines] = {
            filename = file.FileName,
            line_number = line_num,
          }
        end
      end
    end
  else
    table.insert(lines, "No results found for: " .. full_query)
    table.insert(highlights, { 0, 0, #lines[1], "WarningMsg", 100 })
  end

  vim.api.nvim_buf_set_option(buf, "modifiable", true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_buf_clear_namespace(buf, search_ns, 0, -1)
  for _, hl in ipairs(highlights) do
    vim.api.nvim_buf_set_extmark(buf, search_ns, hl[1], hl[2], {
      end_row = hl[1],
      end_col = hl[3],
      hl_group = hl[4],
      priority = hl[5],
      strict = false,
    })
  end
  vim.api.nvim_buf_set_option(buf, "modifiable", false)

  return matches
end

local function execute_search_buffer(full_query, target_buf)
  local notify_id = vim.notify("Searching for: " .. full_query, vim.log.levels.INFO)
  local api_endpoint = get_server_url() .. "/api/search"
  local post_data = { Q = full_query }

  curl.post({
    url = api_endpoint,
    body = json.encode(post_data),
    headers = {
      ["Content-Type"] = "application/json",
      ["Accept"] = "application/json",
    },
    timeout = config.curl_timeout,
    on_error = function(err)
      vim.schedule(function()
        local msg = (type(err) == "table" and err.message) or tostring(err)
        vim.notify("Error: Could not connect to Zoekt server: " .. msg, vim.log.levels.ERROR, {
          replace = notify_id
        })
      end)
    end,
    callback = function(response)
      vim.schedule(function()
        vim.notify("Search complete", vim.log.levels.INFO, {
          replace = notify_id
        })

        if response.status ~= 200 then
          vim.notify(format_api_error(response, "Error: Could not connect to Zoekt server. Status: "), vim.log.levels.ERROR)
          return
        end

        local ok, results = pcall(json.decode, response.body)
        if not ok or not results then
          vim.notify("Error parsing search results", vim.log.levels.ERROR)
          return
        end

        local buf = target_buf
        local is_refresh = buf and vim.api.nvim_buf_is_valid(buf)

        if not is_refresh then
          local buf_name = "[Zoekt Search] " .. full_query
          local existing_buf = vim.fn.bufnr(buf_name)
          if existing_buf ~= -1 and vim.api.nvim_buf_is_valid(existing_buf) then
            vim.api.nvim_buf_delete(existing_buf, { force = true })
          end

          buf = vim.api.nvim_create_buf(true, true)
          vim.api.nvim_buf_set_name(buf, buf_name)
          vim.api.nvim_buf_set_option(buf, "buftype", "nofile")
          vim.api.nvim_buf_set_option(buf, "swapfile", false)
          vim.api.nvim_buf_set_option(buf, "filetype", "zoekt")
          vim.cmd("buffer " .. buf)
        end

        local matches = render_search_buffer(buf, full_query, results)

        local map_opts = { buffer = buf, silent = true }
        vim.keymap.set("n", "q", "<cmd>bd<CR>", map_opts)
        vim.keymap.set("n", "<CR>", function()
          local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
          open_match(matches[cursor_line], "edit")
        end, map_opts)
        vim.keymap.set("n", "r", function()
          execute_search_buffer(full_query, buf)
        end, map_opts)
      end)
    end
  })
end

-- Function to perform search and display results in a buffer
actions.search_code_buffer = function(query)
  -- If no query provided, ask the user
  if not query or query == "" then
    local scope_text = build_scope_text()
    local prompt = scope_text ~= "" and ("Search code (Buffer) [" .. scope_text .. "]: ") or "Search code (Buffer): "
    vim.ui.input({ prompt = prompt }, function(input)
      if input and input ~= "" then
        actions.search_code_buffer(input)
      end
    end)
    return
  end

  local full_query = build_full_query(query)
  execute_search_buffer(full_query, nil)
end

-- Function to search file names via Zoekt (f:<pattern>)
actions.search_files = function(query)
  if not query or query == "" then
    local scope_text = build_scope_text()
    local prompt = scope_text ~= "" and ("Search files [" .. scope_text .. "]: ") or "Search files: "
    vim.ui.input({ prompt = prompt }, function(input)
      if input and input ~= "" then
        actions.search_files(input)
      end
    end)
    return
  end

  local full_query = build_file_query(query)
  local notify_id = vim.notify("Searching files: " .. full_query, vim.log.levels.INFO)
  local api_endpoint = get_server_url() .. "/api/search"
  local post_data = { Q = full_query }

  curl.post({
    url = api_endpoint,
    body = json.encode(post_data),
    headers = {
      ["Content-Type"] = "application/json",
      ["Accept"] = "application/json",
    },
    timeout = config.curl_timeout,
    on_error = function(err)
      vim.schedule(function()
        local msg = (type(err) == "table" and err.message) or tostring(err)
        vim.notify("Error: Could not connect to Zoekt server: " .. msg, vim.log.levels.ERROR, {
          replace = notify_id
        })
      end)
    end,
    callback = function(response)
      vim.schedule(function()
        vim.notify("File search complete", vim.log.levels.INFO, {
          replace = notify_id
        })

        if response.status ~= 200 then
          vim.notify(format_api_error(response, "Error: Could not connect to Zoekt server. Status: "), vim.log.levels.ERROR)
          return
        end

        local ok, results = pcall(json.decode, response.body)
        if not ok or not results then
          vim.notify("Error parsing file search results", vim.log.levels.ERROR)
          return
        end

        local select_items = {}
        local seen = {}
        if results.Result and results.Result.Files and #results.Result.Files > 0 then
          for _, file in ipairs(results.Result.Files) do
            if file.FileName and file.FileName ~= "" and not seen[file.FileName] then
              seen[file.FileName] = true
              table.insert(select_items, {
                filename = file.FileName,
                repository = file.Repository or "",
              })
            end
          end
        end

        if #select_items == 0 then
          vim.notify("No files found for: " .. full_query, vim.log.levels.INFO)
          return
        end

        vim.ui.select(select_items, {
          prompt = "Zoekt files for: " .. full_query .. " (" .. #select_items .. " files)",
          format_item = function(item)
            return item.filename
          end,
        }, function(item)
          if item then
            vim.cmd("edit " .. vim.fn.fnameescape(item.filename))
          end
        end)
      end)
    end,
  })
end

-- Function to close all zoekt result buffers
actions.close_all_buffers = function()
  local buffers = vim.api.nvim_list_bufs()
  local closed_count = 0
  for _, buf in ipairs(buffers) do
    if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_option(buf, "filetype") == "zoekt" then
      vim.api.nvim_buf_delete(buf, { force = true })
      closed_count = closed_count + 1
    end
  end
  vim.notify("Closed " .. closed_count .. " zoekt buffer(s).", vim.log.levels.INFO)
end

-- Setup function to initialize the plugin
function M.setup(opts)
  -- Merge user options with defaults
  if opts then
    local merged = vim.tbl_deep_extend("force", config, opts)
    for k, v in pairs(merged) do
      config[k] = v
    end
    if opts.SelectedRepo ~= nil and opts.SelectedRepos == nil then
      config.SelectedRepos = normalize_repos(opts.SelectedRepo)
      config.SelectedRepo = nil
    else
      config.SelectedRepos = normalize_repos(config.SelectedRepos)
    end
  end

  -- Add Neovim commands
  vim.api.nvim_create_user_command('ZoektConfig', function()
    actions.display_config()
  end, { desc = "Display zoekt.nvim configuration" })
  
  vim.api.nvim_create_user_command('ZoektSearch', function(cmd_opts)
    actions.search_code(cmd_opts.args)
  end, { nargs = "*", desc = "Search code using Zoekt" })

  vim.api.nvim_create_user_command('ZoektSearchBuffer', function(cmd_opts)
    actions.search_code_buffer(cmd_opts.args)
  end, { nargs = "*", desc = "Search code using Zoekt and show results in a buffer" })

  vim.api.nvim_create_user_command('ZoektFiles', function(cmd_opts)
    actions.search_files(cmd_opts.args)
  end, { nargs = "*", desc = "Search files by name using Zoekt" })

  vim.api.nvim_create_user_command('ZoektCloseAll', function()
    actions.close_all_buffers()
  end, { desc = "Close all Zoekt search result buffers" })

  vim.api.nvim_create_user_command('ZoektSetSearchFilter', function(cmd_opts)
    actions.set_search_filter(cmd_opts.args)
  end, { nargs = "*", desc = "Set search filter for all Zoekt search queries" })

  vim.api.nvim_create_user_command('ZoektListRepos', function()
    actions.list_repos()
  end, { desc = "List indexed repositories from Zoekt" })

  vim.api.nvim_create_user_command('ZoektSelectRepo', function(cmd_opts)
    actions.select_repo(cmd_opts.args)
  end, { nargs = "*", desc = "Select one or more repository filters for Zoekt searches" })
  
  vim.api.nvim_create_user_command('ZoektDebug', function()
    actions.toggle_debug_mode()
  end, { desc = "Toggle debug mode to print server responses" })

end

return setmetatable(M, {
   __index = function(_, f)
      return actions[f]
   end,
})
