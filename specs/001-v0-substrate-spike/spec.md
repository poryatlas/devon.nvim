# Feature Specification: v0.0.x Pre-Release Substrate Spike (`api_level = 0`)

**Feature Branch**: `feat/v0-substrate-spike` (Spec ID: `001-v0-substrate-spike`)

**Created**: 2026-12-07

**Status**: Ready for Implementation

**Input**: Roadmap milestone `v0.0.x` ([ROADMAP.md](../../docs/ROADMAP.md#v00x)), Product Requirements ([PRD.md](../../docs/PRD.md)), and Architecture & API Design ([DESIGN.md](../../docs/DESIGN.md)) — prototype and validate the shared Layer 0 + Layer 1 substrate, pure entrypoint, LuaCATS types, and experimental headless grid harness before freezing `api_level = 1` in `v0.1.0`.

## User Scenarios & Testing *(mandatory)*

### User Story 1 — Pure Entrypoint, Lazy Theming & Late Host Setup (Priority: P1)

A Neovim plugin author or editor host (`azalea.nvim`) loads `require("devon")`, checks capabilities via `devon.has(...)` / `devon.require(...)`, formats lines with pure `text.compile` / `text.fit`, and later invokes `devon.setup({ highlights = ..., icons = ..., border = ... })` without suffering eager side effects or losing pre-existing user colorscheme overrides.

**Why this priority**: Zero-side-effect loading and deterministic lazy highlight precedence are non-negotiable CI smoke gates enforced on Neovim `0.11.0`, `0.12.0`, and `0.12.6`; every higher layer depends on `init`, `theme`, `style`, and `text`.

**Independent Test**: Load `require("devon")` under `nvim --headless -u NONE -i NONE --noplugin`, assert zero highlight groups/autocmds/option mutations after `require()`, `has("__unknown__")`, `text.compile()`, and `text.fit()`, trigger a single `render.apply()`, verify all 21 canonical `Devon*` highlight groups and exactly one `ColorScheme` autocmd exist, then verify late `setup({ highlights = ... })` overrides Devon's defaults across link, attribute-table, and `DevonThemeCtx` function forms while preserving pre-existing user highlight definitions.

**Acceptance Scenarios**:

1. **Given** a clean headless Neovim (`0.11.0`, `0.12.0`, or `0.12.6`) with no `setup()` call, **When** a client executes `require("devon")`, `devon.has("__unknown__")`, `devon.text.compile(...)`, and `devon.text.fit(...)`, **Then** zero `Devon*` highlight groups are defined, zero autocmds are registered, and `vim.o.winborder`, `vim.o.mouse`, `vim.o.clipboard`, `vim.ui.input`, `vim.ui.select`, and `vim.notify` remain unchanged.
2. **Given** no prior highlight initialization, **When** a caller performs the first highlight-applying buffer or window operation (`render.apply` or opening a Devon window), **Then** all 21 canonical `Devon*` highlight groups are registered with `default = true` and exactly one `ColorScheme` autocmd is created; subsequent calls do not duplicate the autocmd.
3. **Given** a standalone client initialized Devon's default highlights first and a user already defined `DevonWarn` explicitly, **When** the host later calls `devon.setup({ highlights = { DevonBorder = "DiagnosticInfo", DevonWarn = "ErrorMsg" } })`, **Then** `DevonBorder` updates to the host override while the user's explicit `DevonWarn` remains preserved.
4. **Given** `vim.o.ambiwidth = "double"` with `icons = "unicode"` or `icons = "nerd"`, **When** icon slots are resolved, **Then** `"unicode"` slots whose display width shifts fall back automatically to `"ascii"` (recorded for health diagnostics), and same-width groups (twisties, marks) are padded to uniform runtime `strdisplaywidth()`.

---

### User Story 2 — Shared Incremental Document Patcher, 3-Way Buffer Ownership & Async Guards (Priority: P1)

A widget or caller builds typed `DevonDoc` snapshots (`DevonLine` + UTF-8 byte `DevonSpan`s), applies them incrementally via Layer 0 `render.apply()`, manages buffers cleanly across owned, caller-lent, and borrowed `role = "code"` modes, copies raw text via `yank()`, and guards async callbacks with request/cancel tokens.

**Why this priority**: Layer 0 `render`, `buf`, and `guard` form the core rendering and safety substrate for every widget (`table`, `tree`, `log`, `confirm`, custom panes) and prevent regressions in CJK alignment, mark preservation, and race conditions.

**Independent Test**: Render a 500-row `DevonDoc` twice identically and assert 0 buffer text writes on the second pass; update 1 row or 1 highlight span and verify unrelated lines, extmarks, and named marks stay intact; exercise `owned_display`, `owned_editable`, `lent_display`, and `borrowed_readonly` (`role = "code"`) teardown; verify `guard:next()` / `is_current()` and `DevonCancelToken` suppress stale callbacks.

**Acceptance Scenarios**:

1. **Given** a rendered 500-row `DevonDoc` with named marks and external-namespace extmarks on untouched lines, **When** `render.apply()` runs again with identical content, **Then** **0** buffer text writes occur; **When** a single row's text or highlight span changes, **Then** unrelated lines, extmarks, and named marks remain intact.
2. **Given** text containing tabs, control bytes, CJK double-width characters, and truncation budgets of `0`, `1`, or narrow widths, **When** `text.compile()` / `text.fit()` and the responsive column allocator (`min_width`, `priority`, `flex`) run, **Then** widths match runtime `strdisplaywidth()`, highlight spans remain valid 0-based UTF-8 byte ranges `[start_byte, end_byte)` within line bounds, and dropped low-priority columns are reported cleanly.
3. **Given** a borrowed `role = "code"` buffer with user text, folds, `modifiable = true`, `filetype = "lua"`, and `undolevels = 1000`, **When** Devon attaches decoration or mounts it in a pane and later detaches/destroys the pane, **Then** Devon never writes buffer text, never alters `modifiable`/`filetype`/`undolevels`/`winfixbuf`/focus `winhighlight`, and removes only Devon-owned extmarks/maps/autocmds.
4. **Given** a `guard` instance and a `DevonCancelToken`, **When** request `t1` is superseded by `t2 = guard:next()` or cancelled before completion, **Then** `guard:is_current(t1)` returns `false` and late delivery is dropped; `vim.in_fast_event()` callbacks defer safely via `vim.schedule`.

---

### User Story 3 — Unified Window Engine, 2-Pane Responsive Layout, Chrome Ladder & Actions (Priority: P2)

A tool frontend creates a 2-pane responsive `float` or `split` console via `devon.layout.new(...)`, mounts a custom caller-rendered `DevonWidget` detail pane alongside a primary pane, resizes across wide, portrait, and tiny terminal dimensions, invokes buffer-local actions and `g?` help, and verifies `winid` preservation and clean focus unwinding.

**Why this priority**: Validates the Layer 1 window/layout/chrome/actions/handle ergonomics with real multi-pane resizing and custom widgets before freezing `api_level = 1`, while confirming no architectural blocker for Layer 1 `preview.follow` in `v0.2.0`.

**Independent Test**: Mount a 2-pane layout (`list` + caller-rendered custom `DevonWidget` detail pane) in headless Neovim, test hide/show (`winid` preserved), orientation switching (`horizontal` -> `vertical` -> `single` with hysteresis), `chrome.fit` L0–L5 degradation + fit rescue on `40×12`, active-pane focus cue (skipped on `role = "code"`), decoupled actions via `DevonSelectionSource` + `g?` cheat sheet, and `devon.close_all({ client = ... })`.

**Acceptance Scenarios**:

1. **Given** a 2-pane `float` or `split` layout with `orientation = "auto"` and `hysteresis = 4`, **When** terminal size transitions across `120×40` (wide), `70×55` (tall portrait), `60×20` (narrow), and `40×12` (tiny), **Then** the layout selects `horizontal`, `vertical`, `single`, and fit-rescue borderless `single` respectively without errors, emits `orientation` events, and preserves mounted `DevonWidget` state across rebinds.
2. **Given** a visible float with `DevonStyle` (`title`, `title_pos`, `width`/`height` clamps) and no explicit border, **When** opened while `vim.o.winborder` is `"single"` and host `setup()` has no border, **Then** Devon passes explicit `border = "single"` without mutating `vim.o.winborder`, maps `title`/`footer` natively on bordered floats and to `winbar` on borderless floats/splits, and degrades chrome cleanly across L0–L5.
3. **Given** two windows displaying the same buffer with buffer-local `actions` bound (`nowait = false`), **When** an action triggers from window B or window A detaches out of order, **Then** dispatch resolves `ctx.winid` / `DevonSelectionSource` for the active window, duplicate `(mode, key)` registration errors cleanly, and `detach()` restores only Devon-owned mappings and `winbar`.
4. **Given** a Devon-owned pane that is the sole ordinary window of the sole tabpage, **When** Devon initiates closing it, **Then** Devon opens a clean blank replacement window to avoid `E444`, whereas external `:close` / `:only` / `:tabclose` is never intercepted into unwanted windows.

---

### User Story 4 — Experimental Headless Grid Snapshot Harness & `preview` Non-Blocker Proof (Priority: P2)

A contributor runs `tests/run.sh` offline against Neovim `0.11.0`, `0.12.0`, and `0.12.6`, captures deterministic screen-cell layout snapshots via `devon.testing.grid()`, and verifies that Layer 1 `DevonPane` + `DevonWidget` supports swapping buffers and remote scrolling as required for `preview.follow` in `v0.2.0`.

**Why this priority**: `testing.grid()` unlocks deterministic multi-resolution and chrome-fit testing from `v0.0.x` onward without needing external test frameworks, and validating `DevonPane` buffer-swap + `scroll()` de-risks `v0.2.0` before freezing `v0.1.0`.

**Independent Test**: Execute `tests/run.sh` in network-isolated headless Neovim; capture `devon.testing.grid()` output on a bordered float and a 2-pane layout to assert rendered borders, titles, chrome truncation, and interior cells; mount a prototype `DevonWidget` that calls `pane:set_buf(borrowed_buf, { attachment = "borrowed_readonly" })` and `pane:scroll(5)` and verify `winfixbuf` restoration, zero borrowed-buffer mutation, and clean teardown.

**Acceptance Scenarios**:

1. **Given** `devon.testing` (advertised under `experimental` features), **When** tests call `testing.grid()` on an open float or 2-pane layout in headless Neovim, **Then** it returns deterministic screen rows/cells reflecting borders, titles, `winbar`/footer chrome, and buffer lines across Neovim `0.11.0`, `0.12.0`, and `0.12.6`.
2. **Given** a `DevonPane` displaying an owned scratch buffer, **When** a caller swaps it to a borrowed read-only file buffer via `pane:set_buf(bufnr, { attachment = "borrowed_readonly" })` and invokes `pane:scroll(delta)`, **Then** `winfixbuf` is unlocked/restored safely inside `pcall`, borrowed buffer options remain untouched, and switching back to an owned buffer re-applies Devon chrome cleanly.

---

### Edge Cases

- What happens when `DevonLayoutSpec` passes the reserved `root` key in `v0.0.x`? It raises a clear validation error stating nested boxes are reserved for `v0.2.0`.
- What happens when a user's dynamic `setup({ highlights = fn })` callback throws an error during `ColorScheme`? `pcall` catches the error, preserves fallback default links, and records the diagnostic for `:checkhealth devon`.
- What happens when a float's `size.min` exceeds the current terminal dimensions (e.g., `40×12`)? `DevonSize` clamps `min` to available space; if borders consume all space yet borderless fits (`>= 1×1` interior), fit rescue degrades `border` to `"none"`; if usable interior is `< 1` cell, geometry returns `fits = false` without raising a Neovim window error.
- What happens when `buf` or `win` receives invalid/already-deleted `bufnr`/`winid` during an async or `WinClosed` callback? Operations guard with `nvim_buf_is_valid` / `nvim_win_is_valid` and no-op safely without errors.
- What happens when a modal (`help` over `layout`) closes after the user already moved focus elsewhere? Focus is NOT stolen back because the closing modal no longer owns focus.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001 (Toolchain & Types)**: Ship `stylua.toml` (2-space indentation, LF), `lua/devon/types.lua` codifying all public LuaCATS contracts from [DESIGN.md](../../docs/DESIGN.md#types), and POSIX `tests/run.sh` runnable offline across Neovim `0.11.0`, `0.12.0`, and `0.12.6`.
- **FR-002 (Pure Entrypoint & Capabilities)**: Ship `lua/devon/init.lua` exporting `api_level = 0`, `features` (separating `stable` and `experimental`), side-effect-free `has()`, `require({ api, features })`, idempotent `setup(opts?)` with merge semantics, client-scoped `close_all(opts?)`, `yank()`, and lazy façades (`popup`, `split`, `help`, `theme`, `style`, `text`, `render`, `buf`, `guard`, `win`, `layout`, `chrome`, `actions`, `testing`).
- **FR-003 (Layer 0 Theme & Icons)**: Implement `lua/devon/theme.lua` with all 21 canonical `default = true` `Devon*` highlight tokens (cap 24), all 3 `setup({ highlights })` forms (link string, attribute table with missing-`cterm*` diagnostic tracking, `pcall`-wrapped `DevonThemeCtx` function), default-tracking late `setup()` precedence, single lazy `ColorScheme` augroup, per-instance token-name remapping helper, and the 14-slot `"ascii"` (default) / `"unicode"` / opt-in Nerd Font v3 `"nerd"` icon catalog with runtime `strdisplaywidth()` padding and `ambiwidth=double` handling.
- **FR-004 (Layer 0 Style & Sizing)**: Implement `lua/devon/style.lua` resolving `DevonStyle`, clamped `DevonSize` role defaults, read-only `vim.o.winborder` border precedence (`instance > setup() > non-empty vim.o.winborder > "rounded"`; structural floats `"none"`), asymmetric border geometry, dynamic `cmdheight`/`laststatus`/`showtabline` deduction, `role = "code"` / `win_opts = "inherit"` guards, and local `zindex < 100` ladder (`layout = 50 < prompt = 60 < composer = 65 < confirm/select = 70 < help = 80`).
- **FR-005 (Layer 0 Pure Text & Incremental Render)**: Implement pure `lua/devon/text.lua` (`text.compile`, `text.fit` with tab/control normalization and `icons.truncate`) and `lua/devon/render.lua` (`render.apply` incremental line/span/id diff patcher, horizontal `padding` with zero trailing spaces and zero vertical filler rows, pure O(columns) responsive column allocator with `min_width`/`priority`/`flex` + hidden-column count, and `DevonSelectionSource`).
- **FR-006 (Layer 0 Buffer Ownership & Guards)**: Implement `lua/devon/buf.lua` (3-way attachment modes `owned_display`/`owned_editable`, `lent_display`, `borrowed_readonly`; `b:devon_role`/`b:devon_client`; namespace isolation; `yank(text, opts?)` without implicit clipboard queries) and `lua/devon/guard.lua` (`guard.new()` request tokens, `guard.token()` `DevonCancelToken`, per-tick coalescing `batch`, `vim.in_fast_event()` scheduling).
- **FR-007 (Layer 1 Unified Window Engine)**: Implement `lua/devon/win.lua` (backing `devon.popup` and `devon.split`) with idempotent `open()`, `hide()`, `show()`, `update(cfg)`, `focus()`, `is_open()`, `bufnr()`, `winid()`, `set_chrome()`, `destroy()`, `winid` preservation across hide/resize, `pcall`-guarded `winfixbuf` swaps, and nested modal `(tabpage, winid)` focus unwinding.
- **FR-008 (Layer 1 Chrome Owner)**: Implement `lua/devon/chrome.lua` routing bordered floats to native `title`/`title_pos`/`footer` and borderless floats/splits to `winbar` (with `%` -> `%%` escaping and `text.fit()` truncation), executing pure `chrome.fit(slots, W)` across L0–L5, applying fit rescue border drop on tiny screens, rendering coalesced `WinEnter` focus cues (never touching `winhighlight` on `role = "code"`), and displaying overflow-only `%l/%L`/`%P` or coalesced footer position counters with zero per-redraw Lua callbacks.
- **FR-009 (Layer 1 Decoupled Actions & Help)**: Implement `lua/devon/actions.lua` (backing `devon.help`) resolving `DevonActionCtx` through Layer 0 `DevonSelectionSource` (zero Layer 1 -> Layer 2 imports), enforcing `nowait = false` default, rejecting duplicate `(mode, key)`, dispatching shared-buffer maps by active window, restoring only Devon-owned maps/`winbar` on `detach()`, styling compact `DevonKey`/`DevonMuted`/`DevonDim` hints, and rendering the `g?` cheat-sheet float.
- **FR-010 (Layer 1 2-Pane Responsive Layout & `DevonWidget` Mount)**: Implement `lua/devon/layout.lua` (`DevonLayout`, `DevonPane`, `DevonHandle` primitives) with 2-pane `float`/`split` modes, `orientation = "auto" | "horizontal" | "vertical" | "single"` + `hysteresis = 4` + `layout:on("orientation", fn)`, single disposable `VimResized` + `WinResized` watcher, expected-winid external close separation, sole-tab `E444` guard, typed `DevonWidget` mount/rebind protocol (`attach`/`detach`/`on_resize?`/`selection_source?`/`destroy`), and reserved `root` validation error.
- **FR-011 (Experimental Testing Harness)**: Implement `lua/devon/testing.lua` (marked `experimental` in `devon.features`) providing headless buffer/extmark assertions, deterministic `testing.grid()` screen-cell capture, and fast-event simulation helpers.
- **FR-012 (Layering & Compatibility Hygiene)**: All buffer-local autocmds MUST use `buffer` (never `buf`) without mixing `buffer` and `pattern`. Zero top-level `plugin/` directory. Zero Layer 1 -> Layer 2 imports. Zero network I/O, subprocesses, or idle/animation timers.

### Key Entities

- **`DevonDoc` / `DevonLine` / `DevonSpan`**: Compiled immutable snapshot passed to `render.apply()` carrying real buffer text, 0-based UTF-8 byte spans, optional stable row `id`, and column metadata.
- **`DevonStyle` / `DevonSize` / `DevonIconsSpec`**: Unified appearance, clamping, border precedence, token-remapping, and icon preset configuration shared across windows, panes, and layouts.
- **`DevonGuard` / `DevonCancelToken`**: Monotonic request-token and cancellation primitives gating async delivery and tick coalescing.
- **`DevonHandle` / `DevonWin` / `DevonPane` / `DevonLayout` / `DevonWidget`**: Window, pane, layout, and mounted-widget lifecycle abstractions preserving `winid`s and separating ownership.
- **`DevonSelectionSource` / `DevonActionCtx`**: Layer 0 abstraction decoupling Layer 1 `actions` from Layer 2 widgets.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: CI smoke check (`smoke_require.lua` in [.github/workflows/ci.yml](../../.github/workflows/ci.yml)) passes on Neovim `0.11.0`, `0.12.0`, and `0.12.6` under `unshare -rn`: zero highlights/autocmds/mutations from `require("devon")`, `has()`, `text.compile()`, `text.fit()`; all 21 canonical `Devon*` tokens and exactly 1 `ColorScheme` autocmd on first `render.apply()`; idempotent on second `render.apply()`.
- **SC-002**: Late `setup({ highlights = ... })` overrides Devon default links across link, attribute-table, and `DevonThemeCtx` function forms while leaving pre-existing user highlight groups intact.
- **SC-003**: A no-op 500-row `render.apply()` executes **0** buffer text writes (`b:changedtick` unchanged); a 1-row text or span edit modifies only the affected row and preserves unrelated extmarks and named marks.
- **SC-004**: A 2-pane layout hosting a caller-rendered custom `DevonWidget` detail pane survives `hide`/`show`, resize across `120×40`, `70×55`, `60×20`, and `40×12`, and `pane:set_buf()` swap to a borrowed `role = "code"` buffer + `pane:scroll()`, confirming zero architectural blocker for `v0.2.0` `preview.follow`.
- **SC-005**: `devon.testing.grid()` produces deterministic, non-empty screen-cell snapshots in offline headless mode across `0.11.0`, `0.12.0`, and `0.12.6`, and `stylua --check .` + `sh -n tests/run.sh` pass with zero warnings.

## Assumptions

- `v0.0.x` (`api_level = 0`) intentionally excludes Layer 2 widgets (`table`, `tree`, `log`, `prompt`, `confirm`), `status.lua`, `health.lua`, and `doc/devon.txt`, which land on top of this validated substrate in `v0.1.0` (`api_level = 1`).
- Unpinned `azalea.nvim` integration verification can run once Neovim `0.11.0`/`0.12.x` and `azalea.nvim` are exercised together on a host with `nvim` installed; inside this sandbox (which lacks `nvim` and `stylua`), static syntax, hook, and CI verification prepare the spike for immediate execution on the host or GitHub Actions.
- `devon.testing` and `testing.grid()` remain explicitly tagged `experimental` outside `api_level` stability guarantees.
