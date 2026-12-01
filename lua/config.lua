local M = {}
M.server_url = "http://localhost:6070"
M.SearchFilter = "" -- default empty search filter for search queries
M.SelectedRepos = {} -- selected repositories to filter searches (empty = all repositories)
M.DebugMode = false -- debug mode to print server responses
M.curl_timeout = 8000 -- timeout for curl requests

return M
