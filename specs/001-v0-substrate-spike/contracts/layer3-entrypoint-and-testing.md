# Contract: Layer 3 Entrypoint (`init.lua`) & Experimental Testing (`testing.lua`)

**Feature**: `001-v0-substrate-spike` | **Target**: `api_level = 0`

## `lua/devon/init.lua`

- **Side-effect guarantee**: `require("devon")` MUST perform zero highlight definitions, zero autocmds, zero option mutations, zero timers, and zero I/O.
- **Exports**:
  - `api_level = 0` (pre-release substrate spike)
  - `features`:
    - `stable`: `{}` (no frozen `api_level >= 1` features yet; spike primitives advertised via `experimental` or versioned once `v0.1.0` freezes)
    - `experimental`: `{ render = true, buf = true, guard = true, win = true, layout = true, chrome = true, actions = true, testing = true, ["testing.grid"] = true }`
  - `has(feature: string) -> boolean`: pure check across `features.stable` and `features.experimental`; returns `false` for unknown strings with zero side effects.
  - `require(spec: { api?: integer, features?: string[] }) -> boolean, string?`: validates `api_level >= (spec.api or 0)` and every listed feature via `has()`, returning `(false, descriptive_message)` on mismatch.
  - `setup(opts?)`: idempotent host configuration merging `border`, `help_key`, `icons`, `highlights`, `zindex_base`, `notify_sink`, `progress_sink`, `on_status_change`, and forwarding highlight/icon updates to `theme.apply_setup()`.
  - `close_all(opts?)`: destroys all registered Devon instances matching `opts.client` (or all Devon-owned scratch instances when `opts` is omitted).
  - `yank(text, opts?)`: delegates to Layer 0 `buf.yank`.
  - Lazy submodules/façades via metatable `__index` (avoiding eager loading on `require("devon")`): `theme`, `style`, `text`, `render`, `buf`, `guard`, `win`, `popup`, `split`, `layout`, `chrome`, `actions`, `help`, `testing`.

## `lua/devon/testing.lua` (`experimental`)

- `testing.grid(opts?) -> { lines: string[], width: integer, height: integer }` — executes `vim.cmd("redraw!")` and captures the visible Neovim headless grid (`1..vim.o.lines`, `1..vim.o.columns`) using `vim.fn.screenstring(r, c)`, skipping trailing double-width continuation cells cleanly.
- `testing.buffer_lines(bufnr) -> string[]` — returns live buffer lines.
- `testing.extmarks(bufnr, ns) -> table[]` — returns sorted extmark descriptors `{ row, start_col, end_col, hl_group, priority }` for deterministic span assertions.
- `testing.count_hl_groups(prefix?) -> table<string, boolean>` — snapshots defined highlight groups matching `^Devon`.
- `testing.count_autocmds(opts?) -> integer` — snapshots autocmd count for leak and idempotency assertions.
- `testing.with_size(cols, lines, fn)` — temporarily resizes headless UI (`vim.o.columns`, `vim.o.lines`, triggers `VimResized`) and restores original dimensions inside `pcall` cleanup.
- `testing.run_fast_event(fn)` — exercises `vim.schedule` / `guard.schedule` paths reliably in headless tests.
