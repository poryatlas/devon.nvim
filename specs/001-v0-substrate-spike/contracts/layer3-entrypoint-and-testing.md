# Contract: Layer 3 Entrypoint (`init.lua`) & Experimental Testing (`testing.lua`)

**Feature**: `001-v0-substrate-spike` | **Target**: `api_level = 0` | **Layering**: Imports Layer 0 / lazy façades only (no upward cycles)

## `lua/devon/init.lua`

- **Side-effect guarantee**: `require("devon")` MUST perform zero highlight definitions, zero autocmds, zero option mutations, zero timers, and zero I/O.
- **Exports**:
  - `api_level = 0` (pre-release substrate spike)
  - `features`:
    - `stable`: `{}` (no frozen `api_level >= 1` features yet)
    - `experimental`: `{ render = true, buf = true, guard = true, win = true, layout = true, chrome = true, actions = true, testing = true, ["testing.grid"] = true }`
  - `has(feature: string) -> boolean`: pure check across `features.stable` and `features.experimental`; returns `false` for unknown strings with zero side effects.
  - `require(spec: { api?: integer, features?: string[] }) -> boolean, string?`: validates `api_level >= (spec.api or 0)` and every listed feature via `has()`, returning `(false, descriptive_message)` on mismatch.
  - `setup(opts?)`: idempotent host configuration:
    - Merges explicitly supplied top-level keys (`border`, `help_key`, `zindex_base`, `notify_sink`, `progress_sink`, `on_status_change`) over prior host settings (omitted keys stay intact).
    - Atomically replaces prior host `highlights` or `icons` when explicitly supplied (`setup({ highlights = {} })` withdraws still-owned host overrides back to Devon defaults; omission preserves prior values).
    - Any `setup()` call (including `setup()` / `setup({})`) immediately initializes all 21 canonical `Devon*` highlight tokens and the single `DevonTheme` `ColorScheme` augroup via `theme.apply_setup()`.
  - `close_all(opts?)`: delegates to Layer 0 `guard.close_all(opts?)`, destroying all matching open OR reversibly closed Devon instances for `opts.client` (or all Devon-owned scratch instances when `opts` is omitted).
  - `yank(text, opts?)`: delegates to Layer 0 `buf.yank`.
  - Lazy submodules/façades via metatable `__index` (zero eager loading on `require("devon")`): `theme`, `style`, `text`, `render`, `buf`, `guard`, `win`, `popup`, `split`, `layout`, `chrome`, `actions`, `help`, `testing`.

## `lua/devon/testing.lua` (`experimental`)

- `testing.grid(opts?) -> { lines: string[], width: integer, height: integer }` — drains pending scheduled layout work, runs **two** full `vim.cmd("redraw!")` passes (required on Neovim `0.11.0`, `0.12.0`, and `0.12.6` with zero attached UIs so float titles and geometry settle accurately), and samples 1-based `vim.fn.screenstring(r, c)` across `1..vim.o.lines` and `1..vim.o.columns`, keeping spaces and combining characters while treating empty wide-cell continuation `""` as zero bytes.
- `testing.buffer_lines(bufnr) -> string[]` — returns live buffer lines.
- `testing.extmarks(bufnr, ns) -> table[]` — returns sorted extmark descriptors `{ row, start_col, end_col, hl_group, priority }` (noting that Neovim's `nvim_buf_get_extmarks` detail query returns the last group of a stacked `hl_group` array).
- `testing.count_hl_groups(prefix?) -> table<string, boolean>` — snapshots defined highlight groups matching `^Devon` without creating new highlight names.
- `testing.count_autocmds(opts?) -> integer` — snapshots autocmd count for leak and idempotency assertions.
- `testing.with_size(cols, lines, fn, opts?)` — temporarily sets `vim.o.columns` and `vim.o.lines`, optionally triggers a controlled `VimResized` notification and flushes scheduled work (since `-l` dimension changes emit zero automatic resize events), and restores original dimensions inside `pcall` cleanup even if `fn` throws.
- `testing.run_fast_event(fn)` — uses a one-shot `vim.uv.new_async` handle (closed cleanly in `pcall`) to invoke `fn` from a genuine `vim.in_fast_event() == true` context and verify scheduled delivery returns `vim.in_fast_event() == false`.
