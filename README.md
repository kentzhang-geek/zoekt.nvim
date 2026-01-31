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
    QueryPrefix = "", -- e.g. "f:main" to filter by filename
  },
}
```

## Configuration

You can configure the plugin by passing options to the `setup` function:

| Option | Default | Description |
|Params|---|---|
| `server_url` | `http://localhost:6070` | The URL of your local Zoekt webserver. |
| `curl_timeout` | `8000` | Timeout for API requests in milliseconds. |
| `QueryPrefix` | `""` | A default prefix prepended to all search queries. |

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

### `ZoektSetQueryPrefix`
Set a persistent prefix for all subsequent searches (e.g., to restrict search to specific repositories or file types).
- **Usage**: `:ZoektSetQueryPrefix [prefix]`
- If called without arguments, it prompts for input.

### `ZoektConfig`
Display the current configuration settings in a notification.

### `ZoektDebug`
Toggle debug mode. When enabled, raw server responses are printed to a detailed window for troubleshooting.