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
    SelectedRepo = "", -- e.g. "my-repo" to restrict search to one repository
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
| `SelectedRepo` | `""` | Active repository filter (`r:^<repo>$`) applied to all search queries. |

## Commands

### `ZoektSearch`
Perform a code search. Results are displayed in a selection UI (using `vim.ui.select`).
- **Usage**: `:ZoektSearch [query]`
- **Action**: Select a result to open the file at the matching line.

### `ZoektSearchBuffer`
Perform a search and display results in a dedicated, disposable buffer.
- **Usage**: `:ZoektSearchBuffer [query]`
- **Buffer Keybindings**:
  - `<CR>`: Jump to the selected match.
  - `q`: Close the results buffer.

### `ZoektListRepos`
Fetch and list all indexed repositories from the Zoekt server (`/api/list`).
- **Usage**: `:ZoektListRepos`

### `ZoektSelectRepo`
Select a repository filter for subsequent searches (or choose `All Repositories` to clear the filter).
- **Usage**: `:ZoektSelectRepo [repo]`
- If called without arguments, fetches repositories from `/api/list` and prompts for selection.

### `ZoektSetSearchFilter`
Set a persistent search filter for all subsequent searches (e.g., to restrict search to specific file types or paths).
- **Usage**: `:ZoektSetSearchFilter [filter]`
- If called without arguments, it prompts for input.

### `ZoektConfig`
Display the current configuration settings in a selection list.

### `ZoektDebug`
Toggle debug mode. When enabled, raw server responses are printed to a detailed window for troubleshooting.