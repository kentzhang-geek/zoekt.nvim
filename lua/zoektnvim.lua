local config = require("config")
local curl = require("plenary.curl")
local json = require("json")
local base64 = require'base64'

local M = {}
local actions = {}

-- Escape regex special characters for exact Zoekt repo filter matching
local function escape_regex(value)
  return (value:gsub("([%.%*%+%?%^%$%{%}%(%)%|%[%]%\\])", "\\%1"))
end

local function get_server_url()
  local url = config.server_url or "http://localhost:6070"
  return (url:gsub("/+$", ""))
end

local function build_scope_text()
  local scope_parts = {}
  if config.SelectedRepo and config.SelectedRepo ~= "" then
    table.insert(scope_parts, "r:^" .. escape_regex(config.SelectedRepo) .. "$")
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

-- Function to set search filter
actions.set_search_filter = function(filter)
  -- If no filter provided, ask the user
  if not filter or filter == "" then
    vim.ui.input({ prompt = "Set search filter: ", default = config.SearchFilter }, function(input)
      if input then -- input can be empty to clear the filter
        config.SearchFilter = input
        vim.notify("Search filter set to: '" .. input .. "'", vim.log.levels.INFO)
      end
    end)
    return
  end

  -- Set the filter directly if provided
  config.SearchFilter = filter
  vim.notify("Search filter set to: '" .. filter .. "'", vim.log.levels.INFO)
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

    vim.ui.select(repos, {
      prompt = "Zoekt Repositories (" .. #repos .. ")",
      format_item = function(repo)
        if config.SelectedRepo and config.SelectedRepo ~= "" and repo == config.SelectedRepo then
          return repo .. " [active]"
        end
        return repo
      end,
    }, function(_, _) end)
  end)
end

-- Function to select a repository filter for Zoekt searches
actions.select_repo = function(repo)
  if repo and repo ~= "" then
    config.SelectedRepo = repo
    vim.notify("Selected repository: '" .. repo .. "' (r:^" .. escape_regex(repo) .. "$)", vim.log.levels.INFO)
    return
  end

  local notify_id = vim.notify("Fetching Zoekt repositories...", vim.log.levels.INFO)
  fetch_repositories(function(repos, err)
    if err then
      vim.notify(err, vim.log.levels.ERROR, { replace = notify_id })
      return
    end

    vim.notify("Fetched " .. #repos .. " repositories", vim.log.levels.INFO, { replace = notify_id })

    local items = {
      { label = "All Repositories", description = "Clear repository filter", repo = "" },
    }
    for _, name in ipairs(repos) do
      table.insert(items, {
        label = name,
        description = "r:^" .. escape_regex(name) .. "$",
        repo = name,
      })
    end

    vim.ui.select(items, {
      prompt = "Select a Zoekt repository filter",
      format_item = function(item)
        local active = (item.repo == (config.SelectedRepo or "")) and " [active]" or ""
        return item.label .. " (" .. item.description .. ")" .. active
      end,
    }, function(selection)
      if not selection then
        return
      end
      config.SelectedRepo = selection.repo
      if selection.repo == "" then
        vim.notify("Repository filter cleared (All Repositories)", vim.log.levels.INFO)
      else
        vim.notify("Selected repository: '" .. selection.repo .. "' (" .. selection.description .. ")", vim.log.levels.INFO)
      end
    end)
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
    table.insert(config_items, { key = key, value = tostring(value) })
  end
  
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

        -- Parse JSON response
        local ok, results = pcall(json.decode, response.body)
        if not ok or not results then
          vim.notify("Error parsing search results", vim.log.levels.ERROR)
          return
        end
        
        -- Create a new buffer for results
        local buf_name = "[Zoekt Search] " .. full_query
        
        -- Delete existing buffer with same name if it exists
        local existing_buf = vim.fn.bufnr(buf_name)
        if existing_buf ~= -1 then
           -- delete buffer if it is valid
           if vim.api.nvim_buf_is_valid(existing_buf) then
               vim.api.nvim_buf_delete(existing_buf, { force = true })
           end
        end

        local buf = vim.api.nvim_create_buf(true, true)
        vim.api.nvim_buf_set_name(buf, buf_name)
        vim.api.nvim_buf_set_option(buf, 'buftype', 'nofile')
        vim.api.nvim_buf_set_option(buf, 'swapfile', false)
        vim.api.nvim_buf_set_option(buf, 'filetype', 'zoekt')
        
        local lines = {}
        local matches = {} -- Store match data for jumping

        -- Check if we have file results
        if results.Result and results.Result.Files and #results.Result.Files > 0 then
          local match_count = 0
          
          table.insert(lines, "Search results for: " .. full_query)
          table.insert(lines, "Matches: " .. results.Result.MatchCount .. " in " .. #results.Result.Files .. " files")
          table.insert(lines, "") -- Empty line
          
          for _, file in ipairs(results.Result.Files) do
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
                  decoded = decoded:gsub("[\r\n]+$", "")
                  decoded = decoded:gsub("[\r\n]+", " … ")
                end
                
                local display_line = string.format("%s:%d: %s", file.FileName, line_num, decoded)
                table.insert(lines, display_line)
                
                -- Store match info keyed by line number (1-based)
                matches[#lines] = {
                  filename = file.FileName,
                  line_number = line_num
                }
              end
            end
          end
        else
          table.insert(lines, "No results found for: " .. full_query)
        end
        
        -- Set buffer lines
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        
        -- Switch to the new buffer
        vim.cmd("buffer " .. buf)
        
        -- Keybindings
        -- 'q' to close
        vim.keymap.set('n', 'q', '<cmd>bd<CR>', { buffer = buf, silent = true })
        
        -- 'Enter' to jump
        vim.keymap.set('n', '<CR>', function()
            local cursor_line = vim.api.nvim_win_get_cursor(0)[1]
            local match = matches[cursor_line]
            if match then
                -- Use textDocument/definition style jump? Or just edit
                vim.cmd("edit " .. vim.fn.fnameescape(match.filename))
                vim.api.nvim_win_set_cursor(0, {match.line_number, 0})
                vim.cmd("normal! zz")
            else
                -- Ignore clicks on headers
            end
        end, { buffer = buf, silent = true })
        
      end)
    end
  })
end

-- Setup function to initialize the plugin
function M.setup(opts)
  -- Merge user options with defaults
  if opts then
    local merged = vim.tbl_deep_extend("force", config, opts)
    for k, v in pairs(merged) do
      config[k] = v
    end
  end

  -- Add Neovim commands
  vim.api.nvim_create_user_command('ZoektConfig', function()
    actions.display_config()
  end, { desc = "Display zoekt.nvim configuration" })
  
  vim.api.nvim_create_user_command('ZoektSearch', function(cmd_opts)
    actions.search_code(cmd_opts.args)
  end, { nargs = "?", desc = "Search code using Zoekt" })

  vim.api.nvim_create_user_command('ZoektSearchBuffer', function(cmd_opts)
    actions.search_code_buffer(cmd_opts.args)
  end, { nargs = "?", desc = "Search code using Zoekt and show results in a buffer" })

  vim.api.nvim_create_user_command('ZoektSetSearchFilter', function(cmd_opts)
    actions.set_search_filter(cmd_opts.args)
  end, { nargs = "?", desc = "Set search filter for all Zoekt search queries" })

  vim.api.nvim_create_user_command('ZoektListRepos', function()
    actions.list_repos()
  end, { desc = "List indexed repositories from Zoekt" })

  vim.api.nvim_create_user_command('ZoektSelectRepo', function(cmd_opts)
    actions.select_repo(cmd_opts.args)
  end, { nargs = "?", desc = "Select a repository filter for Zoekt searches" })
  
  vim.api.nvim_create_user_command('ZoektDebug', function()
    actions.toggle_debug_mode()
  end, { desc = "Toggle debug mode to print server responses" })

end

return setmetatable(M, {
   __index = function(_, f)
      return actions[f]
   end,
})
