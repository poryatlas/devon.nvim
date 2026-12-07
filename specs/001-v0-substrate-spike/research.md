# Phase 0 Research & Technical Decisions: v0.0.x Substrate Spike

**Feature**: `001-v0-substrate-spike` | **Date**: 2026-12-07 | **Spec**: [spec.md](spec.md)

## D1. Neovim 0.11.0 / 0.12.0 / 0.12.6 Portable API Floor

- **Decision**: Target stable Neovim `0.11.0+` APIs uniformly with zero `0.10` shims: `vim.hl`, modern `vim.validate`, `vim.str_utfindex`/`vim.str_byteindex`, array `hl_group` extmarks, `nvim_open_win` (`title`, `title_pos`, `footer`, `footer_pos`, `hide`), `winfixbuf`, `WinResized`, and read-only `vim.o.winborder`.
- **Portability Rule**: Always pass `buffer = bufnr` (never `buf = bufnr`) to `nvim_create_autocmd` and never combine `buffer` with `pattern`.
- **Rationale**: `buf` in `nvim_create_autocmd` is `0.12.6`-only, whereas `buffer` works identically across `0.11.0`, `0.12.0`, and `0.12.6`.

## D2. Lazy Highlight Initialization & Late `setup()` Default-Tracking

- **Decision**: Keep `require("devon")`, `devon.has()`, `devon.text.compile()`, and `devon.text.fit()` 100% pure. Track highlight provenance per canonical `Devon*` token in an internal state table (`"uninitialized" | "devon_default" | "host_override" | "user_preexisting"`).
- **Algorithm**:
  1. On first highlight-applying operation (`theme.ensure_highlights()`), inspect each of the 21 canonical tokens via `vim.api.nvim_get_hl(0, { name = token, link = true })`.
  2. If the returned table is empty (`next(existing) == nil`), register the default link (`default = true`) and record provenance `"devon_default"` (or `"host_override"` if `setup()` already provided an override). Otherwise record `"user_preexisting"` and do NOT overwrite it.
  3. Register a single global `ColorScheme` augroup (`DevonTheme`, `clear = true`). On `ColorScheme`, re-apply Devon defaults (`default = true`) and re-evaluate any `setup({ highlights = ... })` overrides (wrapping `DevonThemeCtx` callbacks in `pcall`, capturing errors for `:checkhealth`, and falling back to default links).
  4. When a host calls `setup({ highlights = ... })` *after* a standalone client already triggered `ensure_highlights()`, update tokens whose provenance is `"devon_default"` or `"host_override"` without clobbering `"user_preexisting"` tokens.
- **Rationale**: Satisfies both CI zero-side-effect smoke checks and standalone-before-host `setup()` precedence across link strings, attribute tables, and `DevonThemeCtx` callbacks.

## D3. Runtime `strdisplaywidth()` & `ambiwidth=double` Icon Resolution

- **Decision**: Ship three built-in 14-slot presets (`"ascii"` default, `"unicode"`, and opt-in Nerd Font v3 `"nerd"` using stable Font Awesome BMP PUA codepoints `U+F000..U+F2FF` + box drawing) plus partial table overrides (`DevonIconsSpec`). Never auto-detect Nerd Fonts.
- **Measurement Strategy**:
  1. Resolve glyphs via `vim.fn.nr2char(codepoint)` (portable LuaJIT 5.1, avoiding Lua 5.3 `\u{...}` escapes).
  2. Measure every resolved slot with runtime `vim.fn.strdisplaywidth(s)` (respecting `vim.o.ambiwidth` and `vim.fn.setcellwidths()`).
  3. Pad uniform width groups (`expanded`/`collapsed`/`leaf`, and `mark`/unmarked) to `max(width)` in the group.
  4. For `"unicode"`, if `vim.o.ambiwidth == "double"` causes any slot width to exceed its expected single-cell width, fall back that slot to `"ascii"` and record a diagnostic entry.
  5. For `"nerd"`, preserve the user's explicit opt-in glyph (aligned by runtime `strdisplaywidth()`) and record a `:checkhealth` advisory if `ambiwidth == "double"` without `setcellwidths()` override.
- **Rationale**: Prevents CJK and `ambiwidth=double` misalignment while honoring explicit Nerd Font opt-in cleanly.

## D4. Incremental `render.apply` Patcher & Mark Preservation

- **Decision**: Maintain a per-`(bufnr, ns)` cache storing the previously rendered `{ lines, spans, ids }` snapshot and `b:changedtick`.
- **Diff Strategy**:
  1. Validate duplicate `DevonLine.id` entries before mutating the buffer.
  2. Compute rendered text lines (applying horizontal `padding` as leading spaces only, zero trailing spaces, zero vertical filler rows) and byte-offset-shifted `DevonSpan[]`.
  3. If `buf_changedtick` matches cache and every line string matches `prev.lines`, issue **0** buffer text writes (skip `nvim_buf_set_lines`/`nvim_buf_set_text` entirely) and only patch extmarks on rows whose `spans` changed.
  4. When line count is unchanged and a subset of lines changed, patch changed lines in-place using `nvim_buf_set_text(bufnr, row, 0, row, #old_line, { new_line })` (preserving named marks, folds, and external-namespace extmarks on every untouched line!). When line count changes, shrink to the minimal changed prefix/suffix window (`first_diff .. last_diff`) via `nvim_buf_set_lines`.
  5. Maintain `id_to_row` and `row_to_id` maps atomically to implement `DevonSelectionSource`.
- **Rationale**: Guarantees `0` text writes on 500-row no-op renders and protects unrelated marks/extmarks on 1-row edits.

## D5. Window Engine (`win.lua`), Chrome Ladder (`chrome.lua`) & `preview` Non-Blocker

- **Decision**: Unify `popup` and `split` behind `lua/devon/win.lua`, keeping a single handle object (`open`, `hide`, `show`, `update`, `focus`, `is_open`, `bufnr`, `winid`, `set_chrome`, `destroy`).
- **Key Mechanics**:
  - **Border & Fit Rescue**: Resolve visible border via `instance > setup() > non-empty vim.o.winborder > "rounded"` (structural floats `"none"`). Compute occupied edges (supporting asymmetric 8-element borders) and dynamic `cmdheight` (including `0`), `laststatus`, `showtabline`. If bordered float interior `< 1` cell yet borderless interior `>= 1` cell, degrade `border = "none"` and route chrome to `winbar` (or omit `winbar` at L5 when height == 1).
  - **`winfixbuf` Buffer Swaps (for `preview.follow` readiness)**: `pane:set_buf(bufnr, opts)` saves prior `winfixbuf`, unlocks inside `pcall`, executes `nvim_win_set_buf`, revalidates `winid` and actual `bufnr` after autocmds, restores `winfixbuf` (only for non-`role = "code"` panes), and reapplies chrome only if Devon still owns `winbar`.
  - **Close Separation & `E444`**: Record `expected_close_winids` and monotonic `relayout_gen` before internal topology changes so `WinClosed` distinguishes internal relayouts from external user closures. Guard `E444` ONLY when Devon itself initiates closing the sole ordinary window of the sole tabpage.
- **Rationale**: Proves `DevonPane` + `DevonWidget` supports swapping between owned scratch docs and borrowed read-only file buffers + remote `pane:scroll(delta)` without breaking schema changes when `v0.2.0` adds `preview.follow`.

## D6. Experimental Headless Grid Snapshots (`devon.testing.grid()`)

- **Decision**: Implement `testing.grid(opts?)` using Neovim's built-in screen inspection in headless mode (`vim.cmd("redraw!")` followed by reading rows `1..vim.o.lines` and cols `1..vim.o.columns` via `vim.fn.screenstring(row, col)` / `vim.fn.screenattr(row, col)`), returning `{ lines = string[], width = integer, height = integer }` plus helper assertions (`assert_contains`, `extmarks_at`, `flush_fast_event`).
- **Verification**: Validate deterministic screen output across `0.11.0`, `0.12.0`, and `0.12.6` in `tests/run.sh`, keeping `devon.testing` explicitly tagged `experimental` in `devon.features`.
- **Rationale**: Zero external test dependencies; directly verifies float borders, native `title`/`footer`, `winbar` chrome truncation, and multi-pane geometry at arbitrary terminal resolutions (`40×12` to `320×80`).
