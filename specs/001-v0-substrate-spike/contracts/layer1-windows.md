# Contract: Layer 1 Windows, Chrome, Actions, and 2-Pane Layout

**Feature**: `001-v0-substrate-spike` | **Target**: `api_level = 0` | **Layering**: Imports Layer 0 only (NEVER Layer 2)

## `lua/devon/win.lua` (Backs `devon.popup` & `devon.split`)

- `win.new(mode, opts) -> DevonWin` (`mode = "float" | "split"`):
  - `open() -> integer | nil`: opens window (applying explicit `border` on floats, baseline UI `win_opts` + `winfixbuf = true` ONLY when `role ~= "code"` and `win_opts ~= "inherit"`), records originating `(tabpage, winid)` for modal focus unwind, registers instance with `init` registry for `close_all(opts?)`.
  - `hide()` / `show()`: hides floats via `nvim_win_set_config({ hide = true })` preserving `winid`; restores visibility cleanly without leaking autocmds.
  - `update(cfg)`: updates geometry, title, or chrome in place via `nvim_win_set_config` / `nvim_win_set_width` / `nvim_win_set_height`, preserving `winid`.
  - `set_buf(bufnr, opts?)`: unlocks/restores `winfixbuf` safely inside `pcall`, executes `nvim_win_set_buf`, revalidates `winid` and active `bufnr` after autocmds, and reapplies Devon chrome only when still owned.
  - `focus() -> boolean`, `is_open() -> boolean`, `bufnr() -> integer`, `winid() -> integer | nil`, `set_chrome(slot, fragments)`, `scroll(delta)`, `destroy()`.
  - Focus restoration on close/destroy restores originating `(tabpage, winid)` ONLY if the closing window currently owns focus and the origin window/tabpage remains valid.

## `lua/devon/chrome.lua`

- `chrome.fit(slots, width, opts?) -> { level: integer, left: DevonFragment[], center: DevonFragment[], right: DevonFragment[], omit_winbar: boolean }` — strictly pure L0–L5 degradation ladder.
- `chrome.apply(win_handle, slots, opts?)` — automatically routes bordered floats to native `title` + `title_pos` + `footer` (fitted via `text.fit`) and borderless floats/splits to `winbar` (escaping `%` -> `%%`, collapsing array `DevonHl` to its last element for `%#Group#`, and inserting native `%l/%L` or `%P` only when content exceeds window height). Never emits `%{%v:lua...%}`.
- `chrome.set_focus(win_handle, active: boolean)` — applies coalesced active/inactive styling (`FloatBorder:DevonBorder[Active]`, `FloatTitle:DevonTitle[Active]` on floats; `WinBar`/`WinBarNC` + `DevonTitleActive` on splits); strictly no-ops on `role = "code"` windows.
- `chrome.restore(winid, owner_token)` — clears `winbar` ONLY if `winid` is valid and still carries Devon's recorded `winbar` value.

## `lua/devon/actions.lua` (Backs `devon.help`)

- `actions.attach(bufnr, specs, opts?) -> DevonActionsHandle` (`opts`: `{ source?: DevonSelectionSource, winid?: integer, pane?: string, widget?: DevonWidget, layout?: DevonLayout, help_key?: string, role?: string }`):
  - Validates uniqueness of `(mode, key)` across `specs` before modifying any keymaps (errors on duplicates).
  - Binds buffer-local mappings with `nowait = false` by default (`opts.nowait` opt-in), respecting global `help_key` (default `g?`, skipped by default on borrowed editable `role = "code"` buffers).
  - Dispatches shared-buffer keymaps by active `nvim_get_current_win()`, resolving `DevonActionCtx` (`id`, `ids`, `item`, `col_id`, `count`, `pane`, `bufnr`, `winid`, `widget`, `layout`) via `DevonSelectionSource`.
  - Records prior local vs. inherited mappings; `detach()` restores ONLY mappings Devon still owns (never deleting mappings later overwritten by another plugin/user).
- `actions.hints(specs, opts?) -> DevonFragment[]` — builds compact `{ key, "DevonKey" }` + `{ " " .. desc, "DevonMuted" }` pairs joined by `icons.hint_sep` in `DevonDim`.
- `actions.open_help(specs, opts?) -> DevonWin` — renders the `g?` multi-column cheat-sheet float at `help` zindex (`80`, `< 100`) with `DevonStyle` clamping (`max = 100`) and safe focus restoration.

## `lua/devon/layout.lua`

- `layout.new(spec: DevonLayoutSpec) -> DevonLayout`:
  - Rejects reserved `spec.root` in `v0.0.x` with an explicit error (`nested root boxes are reserved for v0.2.0`).
  - Supports 2-pane `mode = "float" | "split"`, `orientation = "auto" | "horizontal" | "vertical" | "single"`, `breakpoints?`, `hysteresis` (default `4`), `close_keys` (default `{ "q" }`), `on_pane_rebind`, `on_close`.
  - Exposes `open()`, `close()`, `destroy()`, `is_open()`, `pane(name) -> DevonPane?`, `winid(name) -> integer?`, `focus(name) -> boolean`, `orientation() -> "horizontal"|"vertical"|"single"`, `switch_pane(name)`, `cycle_pane(step?)`, `on(event, fn) -> unsubscribe`.
  - Installs ONE disposable augroup per layout listening to `VimResized`, `WinResized`, `WinEnter`, and `WinClosed` (always using `buffer` when buffer-local, never `buf`).
  - Separates internal relayout closures from external closures via `expected_winids` + `relayout_gen`.
  - Guards `E444` ONLY when Devon initiates closing the last ordinary window of the sole tabpage.
- `DevonPane`:
  - Exposes `name`, `bufnr()`, `winid()`, `is_visible()`, `set_buf(bufnr, opts?)`, `mount(widget: DevonWidget)`, `focus()`, `scroll(delta)`, `set_chrome(slot, fragments)`.
  - Calls `widget:attach(ctx)` with `{ pane, bufnr, winid, generation, on_dispose }`, `widget:on_resize(ctx)` on resize/rebind, `widget:detach()` on unmount/replace, and `widget:destroy()` on layout destroy.
