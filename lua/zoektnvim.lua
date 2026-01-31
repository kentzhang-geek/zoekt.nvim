local config = require("config")
local curl = require("plenary.curl")
local json = require("json")
local base64 = require'base64'

local M = {}
local actions = {}

-- Function to set search query prefix
actions.set_query_prefix = function(prefix)
  -- If no prefix provided, ask the user
  if not prefix or prefix == "" then
    vim.ui.input({ prompt = "Set search query prefix: ", default = config.QueryPrefix }, function(input)
      if input then -- input can be empty to clear the prefix
        config.QueryPrefix = input
        vim.notify("Search query prefix set to: '" .. input .. "'", vim.log.levels.INFO)
      end
    end)
    return
  end
  
  -- Set the prefix directly if provided
  config.QueryPrefix = prefix
  vim.notify("Search query prefix set to: '" .. prefix .. "'", vim.log.levels.INFO)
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
    vim.ui.input({ prompt = "Search code: " }, function(input)
      if input and input ~= "" then
        actions.search_code(input)
      end
    end)
    return
  end

  -- Apply prefix to query if set
  local full_query = query
  if config.QueryPrefix and config.QueryPrefix ~= "" then
    full_query = config.QueryPrefix .. " " .. query
  end

  -- Show searching indicator
  local notify_id = vim.notify("Searching for: " .. full_query, vim.log.levels.INFO)

  -- Get zoekt server URL from config
  local zoekt_url = config.server_url or "http://localhost:6070"
  local api_endpoint = zoekt_url .. "/api/search"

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
    },
    timeout = config.curl_timeout,
    callback = function(response)
      -- Schedule to run on the main Neovim thread
      vim.schedule(function()
        -- Clear the searching notification
        vim.notify("Search complete", vim.log.levels.INFO, {
          replace = notify_id
        })
        
        if response.status ~= 200 then
          vim.notify("Error: Could not connect to Zoekt server. Status: " .. 
            (response.status or "unknown"), vim.log.levels.ERROR)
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
    vim.ui.input({ prompt = "Search code (Buffer): " }, function(input)
      if input and input ~= "" then
        actions.search_code_buffer(input)
      end
    end)
    return
  end

  -- Apply prefix to query if set
  local full_query = query
  if config.QueryPrefix and config.QueryPrefix ~= "" then
    full_query = config.QueryPrefix .. " " .. query
  end

  -- Show searching indicator
  local notify_id = vim.notify("Searching for: " .. full_query, vim.log.levels.INFO)

  -- Get zoekt server URL from config
  local zoekt_url = config.server_url or "http://localhost:6070"
  local api_endpoint = zoekt_url .. "/api/search"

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
    },
    timeout = config.curl_timeout,
    callback = function(response)
      -- Schedule to run on the main Neovim thread
      vim.schedule(function()
        -- Clear the searching notification
        vim.notify("Search complete", vim.log.levels.INFO, {
          replace = notify_id
        })
        
        if response.status ~= 200 then
          vim.notify("Error: Could not connect to Zoekt server. Status: " .. 
            (response.status or "unknown"), vim.log.levels.ERROR)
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

        local buf = vim.api.nvim_create_buf(false, true)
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
    config = vim.tbl_deep_extend("force", config, opts)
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

  vim.api.nvim_create_user_command('ZoektSetQueryPrefix', function(cmd_opts)
    actions.set_query_prefix(cmd_opts.args)
  end, { nargs = "?", desc = "Set prefix for all Zoekt search queries" })
  
  vim.api.nvim_create_user_command('ZoektDebug', function()
    actions.toggle_debug_mode()
  end, { desc = "Toggle debug mode to print server responses" })

end

return setmetatable(M, {
   __index = function(_, f)
      return actions[f]
   end,
})
