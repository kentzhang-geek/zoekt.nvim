# zoekt.nvim

A Neovim plugin that uses a [Zoekt](https://github.com/sourcegraph/zoekt) webserver to search code and jump to target lines.

## Installation

Using [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "kentzhang-geek/zoekt.nvim",
  opts = {
    -- default configuration
    server_url = "http://localhost:6070",
    curl_timeout = 8000,
    SearchFilter = "", -- e.g. "f:main" to filter by filename
    SelectedRepos = {}, -- e.g. { "repo-a", "repo-b" } to restrict search to specific repositories
  },
}
```

## Configuration

You can configure the plugin by passing options to the `setup` function:

| Option | Default | Description |
|---|---|---|
| `server_url` | `http://localhost:6070` | The URL of your local Zoekt webserver. |
| `curl_timeout` | `8000` | Timeout for API requests in milliseconds. |
| `SearchFilter` | `""` | A default search filter prepended to all search queries. |
| `SelectedRepos` | `{}` | Active repository filters (`r:^<repo>$` or `r:^(<repo1>|<repo2>)$`); empty searches all repositories. |

## Commands

### `ZoektSearch`
Perform a code search. Results are displayed in a selection UI (using `vim.ui.select`).
- **Usage**: `:ZoektSearch [query]`
- **Action**: Select a result to open the file at the matching line.

### `ZoektSearchBuffer`
Perform a search and display highlighted results in a read-only buffer.
- **Usage**: `:ZoektSearchBuffer [query]`
- **Buffer Keybindings**:
  - `<CR>`: Jump to the selected match line.
  - `r`: Refresh the current search in-place.
  - `q`: Close the results buffer.

### `ZoektFiles`
Search files by filename/path using Zoekt (`f:<pattern>`), respecting active repository and search filters.
- **Usage**: `:ZoektFiles [pattern]`
- **Action**: Select a file to open it.

### `ZoektCloseAll`
Close all open Zoekt search result buffers.
- **Usage**: `:ZoektCloseAll`

### `ZoektListRepos`
Fetch and list all indexed repositories from the Zoekt server (`/api/list`).
- **Usage**: `:ZoektListRepos`

### `ZoektSelectRepo`
Select one or more repository filters for subsequent searches (or choose `All Repositories (None)` to search all).
- **Usage**: `:ZoektSelectRepo [repo1,repo2 | none]`
- If called without arguments, fetches repositories from `/api/list` and opens a multi-select checklist popup:
  - `<Space>` / `<Tab>`: Toggle repository selection (supports selecting multiple repositories).
  - `<CR>`: Confirm selection (or quickly select the item under cursor if nothing was toggled).
  - `a`: Toggle select all / clear all.
  - `c`: Clear selection (`All Repositories`).
  - `q` / `<Esc>`: Cancel.

### `ZoektSetSearchFilter`
Set a persistent search filter for all subsequent searches (e.g., to restrict search to specific file types or paths).
- **Usage**: `:ZoektSetSearchFilter [filter]`
- If called without arguments, it prompts for input.

### `ZoektConfig`
Display the current configuration settings in a selection list.

### `ZoektDebug`
Toggle debug mode. When enabled, raw server responses are printed to a detailed window for troubleshooting.

## Statusline

Call `require("zoektnvim").statusline()` to display the active repository/filter scope (returns `""` when no scope is active, or e.g. `[Zoekt: repo1,repo2 | f:\.lua$]`).