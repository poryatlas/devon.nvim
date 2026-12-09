**English** · [简体中文](PRD.zh-CN.md) · [Back to README](../README.md) · [Design](DESIGN.md) · [Roadmap](ROADMAP.md)

<a name="prd"></a>

# Devon.nvim Product Requirements

<a name="product-scope"></a>

## 1. Product Scope and Status

`poryatlas/devon.nvim` (`require("devon")`) takes its name from Devon Corporation in Rustboro City, Hoenn. The [icon depicts Devon Corporation Headquarters with a peeking Beldum](../assets/icon.png). The project uses the [MIT License](../LICENSE), Copyright 2026 Pory Atlas. The `v0.0.x` (`api_level = 0`) pre-release substrate spike is implemented and qualified ahead of `v0.1.0` (`api_level = 1`) Layer 2 widget implementation.

Devon.nvim is **the SSH-safe, zero-dependency, versioned native Lua UI kernel for Neovim frontends to external tools** (serving the editor host `poryatlas/azalea.nvim` and standalone tool consoles such as `poryatlas/Hoopa`'s `hoopa-ring.nvim`):

1. **Small, finished, high-craft kernel.** Provide a shared multi-line document renderer, unified window/layout engine with multi-resolution responsiveness, single-owner chrome and action dispatch, stable-ID tables and trees, paste-safe and textlock-safe prompts, Cancel-default and preview-capable confirmation dialogs, and disciplined borrowed-buffer handling—capped at **<= 20 public modules at `v1.0.0`**.
2. **Host-agnostic reuse as a versioned dependency.** Because Devon is a process-wide singleton (one highlight registry, one status store), it is designed to be declared as a plugin dependency rather than vendored. Standalone tool clients call `require("devon")` directly, customize appearance per instance via `DevonStyle`, and automatically inherit host theme links, colors, icons, borders, and progress integration when a host calls `devon.setup()` once.

<a name="core-boundaries"></a>

## 2. Platform Floor and Core Boundaries

### REQ-CORE-01

The minimum supported runtime is **Neovim >= 0.11.0**, targeting the `0.11.x` and `0.12.x` release lines (CI qualification targets: `0.11.0`, `0.12.0`, and `0.12.6`). Follow a rolling two-minor version floor: once Neovim `0.13` ships, raise the floor to `0.12` and retire `0.11` polyfills.

- Depend directly on stable Neovim `0.11+` APIs (`vim.hl`, modern `vim.validate`, `vim.str_utfindex` / `vim.str_byteindex`, array `hl_group` extmarks, native `nvim_open_win`, `winfixbuf`, `WinResized`, read-only `'winborder'`) with zero Neovim `0.10` compatibility shims.
- Use portable `0.11.0`-valid event spellings across all code paths: pass `buffer` (never `buf`) to buffer-local `nvim_create_autocmd`, and never combine `buffer` with `pattern`.
- Normalize control bytes, CR/LF, and table tabs explicitly before measuring display width with runtime `strdisplaywidth()` (respecting `ambiwidth` and `setcellwidths()`; when tabs are intentionally retained in code/log contexts, measure with the target window's actual starting column). Reserve space for `icons.truncate` (default ASCII `>`), handle zero- or one-cell budgets without error, place highlights strictly on final-line UTF-8 byte ranges `[start_byte, end_byte)`, and keep raw un-truncated values accessible for detail views and `yank()`.

### REQ-CORE-02

Devon.nvim MUST uphold strict clean-room, zero-dependency, size-budget, and stop-line boundaries:

| Boundary | Contract |
| --- | --- |
| Zero runtime dependencies | Depend solely on built-in Neovim Lua and Vim APIs. Require no third-party libraries (`nui.nvim`, `plenary.nvim`, icon packs) and no specific plugin manager. |
| Side-effect-free loading and pure formatters | Ship no top-level `plugin/` directory. `require("devon")`, `devon.has(unknown)`, and pure formatters (`text.compile`, `text.fit`, `kv.format`) perform zero option mutations, zero highlight registrations, zero autocmds, zero timers, and zero I/O. |
| Lazy highlight initialization | If the host has not called `setup()`, lazily register `default = true` `Devon*` highlight groups and a single `ColorScheme` augroup on the first highlight-applying buffer or window operation. Late `setup({ highlights = ... })` replaces Devon's own fallback defaults while preserving explicit user or colorscheme overrides. |
| Clean-room MIT & module budget | Implement all modules clean-room under the [MIT License](../LICENSE) and keep the `v1.0.0` surface within **<= 20 public modules**. Community projects cited in [docs/DESIGN.md](DESIGN.md) inform behavioral patterns only. |
| Explicit non-goals & stop lines | Never replace global `vim.ui.input`, `vim.ui.select`, `vim.notify`, or command-line/message UI. Never build a picker framework, notification popup UI, terminal manager, `oil.nvim`-style editable-buffer mutation engine, chat UI framework, CSS/Flexbox/responsive DSL, reactive virtual DOM / signal store, animation or spinner timers, backdrop windows / `winblend`, scrollbar floats, per-redraw Lua statusbar/statuscolumn callbacks (`%{%v:lua...%}`), subprocess runner, HTTP/RPC client, authentication layer, configuration merging engine, custom diff algorithm, or domain state persistence. |

<a name="isolation"></a>

## 3. Global UI, Terminal, and Lifecycle Isolation

### REQ-ISO-01

Devon.nvim MUST never hijack global editor options, global UI hooks, or user keyspaces:

- **Global `'winborder'` isolation (read-only respect):** Never modify `vim.o.winborder`. Resolve the default border for visible floats in order: **per-instance `border` -> host `setup({ border })` -> non-empty read-only `vim.o.winborder` -> `"rounded"`**, passing an explicit `border` to every floating window (structural/transparent floats always pass `"none"`). Only fit rescue (§6) may degrade a visible float's border to `"none"` on tiny screens. Compute border occupancy from occupied edges (including asymmetric custom borders).
- **Global prompts, keys, and mouse:** Never override `vim.ui.input`, `vim.ui.select`, or `vim.notify`. Never modify `vim.o.mouse` or `vim.o.clipboard`, and never implicitly read or write registers `+` or `*`. Never bind `<leader>`, never shadow native reverse search `?` (default help key `g?`, configurable via `setup()`, disabled by default on borrowed editable code buffers), and default buffer-local action mappings to `nowait = false` so single-key actions never shadow multi-key sequences such as `gg` or `g?`.
- **Offline and timer discipline:** Perform zero network I/O and spawn zero subprocesses. Register at most one persistent global augroup (`ColorScheme`, lazily created). Scope instance autocmds (`VimResized`, `WinResized`, `WinClosed`, `WinEnter`, `TabClosed`, `VimLeavePre`) per mounted instance and tear them down on `destroy()`. Never run background polling or animation timers; permit only explicit event-driven one-shot timers cancelled on cleanup.

### REQ-ISO-02

All interactive workflows MUST operate fully over keyboard-only SSH (`mouse = ""`) with zero idle redraws and clear ownership boundaries:

- Render searchable and copyable content (labels, IDs, badges, right-aligned auxiliary columns, summaries, and logs) into real buffer lines so native `/`, `yy`, and Visual selection work seamlessly. Never mask primary data content with virtual text over empty lines.
- Separate **buffer lifetime**, **text-write permission**, and **window ownership** into three explicit attachment modes:
  1. **Devon-owned scratch buffer:** Devon manages lifetime, buffer options, and unique naming (`devon://...#n`, customizable `filetype` plus `b:devon_role` / `b:devon_client`). Read-only display buffers remain `modifiable = false`; owned interactive `prompt` and `composer` buffers remain `modifiable = true` while open and lock to `modifiable = false` once closed or destroyed.
  2. **Caller-lent display buffer:** Caller owns buffer lifetime and explicitly grants exclusive text-rendering rights to a single Devon renderer. Devon never deletes the buffer on `destroy()` and never destroys pre-existing undo history unintentionally.
  3. **Borrowed code or preview buffer (`role = "code"`):** Caller or user owns content, undo history, `modifiable`, `filetype`, and editor options (`diff`, `scrollbind`, `number`, `signcolumn`, `statuscolumn`). Devon MUST NOT rewrite text, set `modifiable = false` or `filetype`, apply baseline UI window options, apply focus-cue `winhighlight`, or force `winfixbuf = true` on `role = "code"` panes. Multiple namespace-isolated decoration-only attachments may coexist, and teardown removes only extmarks, autocmds, mappings, and `winbar` values Devon still owns.
- Expose `yank(text, opts?)` for explicit raw-value copying (bypassing padding or formatting). Write to the unnamed `"` register by default (respecting the user's existing `'clipboard'` setting without mutating it), write to `+` only when explicitly requested (`register = "+"`), and never query the clipboard.

<a name="visual-appearance"></a>

## 4. Visual Polish, Theming, Colors, and Icons

### REQ-VIS-01 — Titles, Chrome Polish, Focus Cues, and Spacing

- **Styled titles & unified `DevonStyle` mixin:** Accept a single `DevonStyle` mixin across `popup`, `split`, `layout`, panes, and modals supporting styled fragment titles (`DevonTitle = string | DevonFragment[]`), `title_pos` (`"left" | "center" | "right"`; modals default `"center"`, panels default `"left"`), `border`, horizontal `padding` (floats default `1` leading space with right-side reserved width and zero trailing spaces; splits default `0`; no vertical filler rows), `width`/`height` (`DevonSize`), `icons`, per-instance `highlights` remapping, and `zindex_base`.
- **Automatic native surface mapping:** Bordered floats map `DevonTitle` to native `title` chunks + `title_pos` and hints to `footer`; borderless floats and splits route titles and hints into `winbar` automatically so callers never trigger Neovim's borderless-`title` error. Fit titles and footers with `text.fit()` before passing them to Neovim.
- **Active vs. inactive focus cues:** In multi-pane layouts (>= 2 visible panes), distinguish the focused pane visually via coalesced `WinEnter` updates—updating Devon-owned `FloatBorder:DevonBorder[Active]` and `FloatTitle:DevonTitle[Active]` on floats, and native `WinBar`/`WinBarNC` + `DevonTitleActive` on splits—while NEVER touching `winhighlight` on `role = "code"` panes.
- **Key hints & position indicator:** Render compact key hints as styled `{ key, "DevonKey" }` + `{ " " .. desc, "DevonMuted" }` pairs joined by `icons.hint_sep` in `DevonDim`. Display a position indicator only when content exceeds window height—using native zero-Lua-cost `%l/%L` (tables/trees) or `%P` (logs/details) in `winbar`, and coalesced `CursorMoved` updates (`12/80`) in float footers. Never use `%{%v:lua...%}` per-redraw callbacks, backdrop windows, `winblend`, scrollbar floats, or animation timers.

### REQ-VIS-02 — Highlights, Colors, and Icon Presets

- **Bounded semantic token palette (21 tokens, hard cap 24 until `v1.0.0`):** Register 21 semantic `Devon*` tokens (`DevonNormal`, `DevonBorder`, `DevonBorderActive`, `DevonTitle`, `DevonTitleActive`, `DevonFooter`, `DevonCursorLine`, `DevonHeader`, `DevonAccent`, `DevonKey`, `DevonDim`, `DevonMatch`, `DevonOk`, `DevonWarn`, `DevonError`, `DevonInfo`, `DevonMuted`, `DevonStale`, `DevonUnknown`, `DevonEstimated`, `DevonMark`). Built-in defaults stay link-only so both truecolor themes and 16-color / `notermguicolors` SSH terminals remain legible. Dual text + color encoding remains mandatory for all status badges.
- **Three highlight customization forms + per-instance remapping:** `setup({ highlights = ... })` MUST accept (1) link strings (`"DiagnosticOk"`), (2) explicit `nvim_set_hl` attribute tables (`fg`/`bg`/`bold`/`italic`/`reverse`/`ctermfg`/`ctermbg`; missing `cterm*` on explicit RGB emits a `:checkhealth devon` warning), and (3) a dynamic `fun(ctx: DevonThemeCtx): table` callback evaluated lazily and re-evaluated inside `ColorScheme` (wrapped in `pcall` with graceful fallback and `:checkhealth` reporting). Per-instance `DevonStyle.highlights` supports **token-name remapping** (`{ DevonBorder = "MyBorder" }`) without mutating global highlight definitions or calling `nvim_win_set_hl_ns`. Ignore unknown highlight keys (reporting them in `:checkhealth`) for forward compatibility.
- **Built-in icon presets & `ambiwidth` width contract:** Ship three built-in presets—`"ascii"` (deterministic default, universal SSH & `ambiwidth=double` safe), `"unicode"` (crisp non-emoji box-drawing/geometric glyphs), and `"nerd"` (explicit opt-in Nerd Font v3 preset using stable Font Awesome BMP PUA + box-drawing glyphs; never auto-detected)—plus partial table overrides (`DevonIconsSpec`) covering a bounded ~14-slot UI chrome catalog (cap 20: twisties `expanded`/`collapsed`/`leaf`, `indent_guide`, `mark`, `truncate`, `separator`, `hint_sep`, `prompt`, `ok`/`warn`/`error`/`info`/`loading`). Keep file-type/domain icon databases (e.g., `mini.icons`, `nvim-web-devicons`) outside Devon's zero-dependency kernel—callers compose them via `DevonFragment[]` in `format_node`, `cells`, or `DevonTitle`—and document `vim.g.have_nerd_font` wiring and `blend()` as `doc/devon.txt` recipes. Measure every icon slot under runtime `strdisplaywidth()` (respecting `setcellwidths()`), pad same-width groups (e.g., twisties) to uniform width, fall back any `"unicode"` slot whose width changes under `ambiwidth=double` to `"ascii"`, and report `"unicode"` fallbacks or `"nerd"` + `ambiwidth=double` without `setcellwidths()` in `:checkhealth`. Never animate `loading`.

<a name="consumer-scenarios"></a>

## 5. Target Consumer Scenarios

### REQ-USE-01

Devon.nvim is driven by **named, real consumers** first and remains extensible to future pull-driven frontends without speculative scope creep:

| Consumer / Archetype | Pull status | Core requirements | Required toolkit capabilities |
| --- | --- | --- | --- |
| **A. `poryatlas/azalea.nvim`** (Editor host Base UI) | **Named consumer (`v0.1.0`)** | Keyboard-only SSH operation; owned & lent multilingual tables/trees; paste-safe & textlock-safe local filter prompts; Cancel-default confirmation; concurrent MRU single-line progress and one-shot notification delegation; responsive relayout and live log streaming while a prompt is open; explicit `yank()`. | `theme`, `style`, `text`, `render`, `buf`, `guard`, `win` (`popup`/`split`), `layout`, `chrome`, `actions` (`help`), `table`, `tree`, `log`, `prompt`, `confirm`, `status`, `require()`, `:checkhealth devon` |
| **B. `poryatlas/Hoopa` — `hoopa-ring.nvim`** (Daemon & multi-route / telemetry console) | **Named consumer (`v0.2.0` Committed)** | Multi-view SSH/tmux console (collapsible group/node trees, connection tables, health/quota summaries, live logs); cancellable probes with single-node `tree:update_node` & right-aligned latency columns; master-detail `preview.follow`; Cancel-default dry-run diff `confirm` with drift regeneration tokens; pane zoom toggle; dual-encoded `kv.format` summaries; log `pause()`/`resume()`. | `preview.follow`, `confirm.preview` + regeneration tokens + `handle:update()`, `tree:update_node` + right-aligned columns + lazy `on_expand`, `kv.format`, `log` `pause()`/`resume()`, `layout:toggle_zoom()`, multi-resolution orientation & responsive columns |
| **C. Layered config & resource control planes** | **Pull-driven candidate (`v0.2.0` Candidate Pool)** | Cell-level toggle matrices (`ctx.col_id`), multi-select batch actions (`ctx.ids`), collapsible sections, match highlights, console-local `select`, pane-bound `tabs`. | Promoted from Candidate Pool when a named consumer files an issue |
| **D. Review / approval workbenches** | **Pull-driven candidate (Review/Approval Profile)** | Borrowed multi-window `role = "code"` diff panes (via `:tabnew` + split recipe), extmark-backed `decor` anchors + `m'` nav, float + pane-embeddable `composer` (`on_persist`, `VimLeavePre`), runtime `layout:set_root()`. | Promoted when a named review/approval consumer commits to integrating it |

<a name="window-layout"></a>

## 6. Windows, Multi-Resolution Layouts, Chrome, Actions, and Preview

### REQ-LAY-01 — Windows, Clamped Sizing, and Z-Index

- Back `popup` and `split` handles with one unified internal window engine (`win`) exposing idempotent `open()`, `hide()`, `show()`, `update(cfg)`, `focus()`, `is_open()`, `bufnr()`, `winid()`, `set_chrome()`, and `destroy()`. Allow open string `role` names with built-in presets (`"panel"`, `"detail"`, `"prompt"`, `"confirm"`, `"select"`, `"help"`, `"composer"`, `"code"`).
- Support clamped responsive sizing **`DevonSize`** (`number | "auto" | { ratio?, cells?, min?, max? }`) with sensible role defaults (e.g., console float width capped at `max = 180`, height at `max = 60` so 4K/ultrawide monitors stay readable; modals capped at `max = 72–80`), clamping `min` to available space so tiny terminals degrade gracefully instead of failing unless usable interior content is `< 1` cell (`fits = false`). Support `relative = "editor" | "win" | "cursor"`.
- Keep Devon's default `zindex` ladder strictly below `100` (Neovim reserves `100` for insert completion, `200` for message scrollback, and `250` for cmdline completion), ordered locally as **`layout < prompt < composer < confirm / select < help`**, with host-configurable `zindex_base` and relative elevation above elevated owner floats.
- Apply explicit baseline UI `win_opts` (including `winfixbuf = true`) only to Devon-managed UI panes, never to `role = "code"` borrowed panes. Unlock and restore `winfixbuf` safely around internal buffer swaps, revalidating both window and active buffer after autocmds.
- Expose client-scoped `devon.close_all(opts?)` (`{ client = "..." }` to close only one client's instances, or omitted to tear down all Devon-owned scratch panes cleanly before `:mksession`).

### REQ-LAY-02 — Multi-Resolution Orientation, Chrome Ladder, Attachment, and Preview

- **Orientation chain, hysteresis, and zoom:** Support `mode = "float" | "split"` (`:tabnew` + split layout documented as the tabpage recipe) and `orientation = "auto" | "horizontal" | "vertical" | "single"` with `breakpoints?` and `hysteresis` (default `4` cells, preventing thrashing while dragging tmux borders). Under `"auto"`: choose `horizontal` when the sum of pane `size.min` widths + borders fits; otherwise `vertical` when the sum of pane `size.min` heights + chrome rows fits (handling tall portrait tmux splits such as `70×55`); otherwise `single` (focused pane visible, hidden panes `winid = nil`, switching via `switch_pane` / `cycle_pane`). Emit `layout:on("orientation", fn)` and provide `layout:toggle_zoom(name?)` (`v0.2.0` Committed, reusing `single` mode with no hardcoded default key). Each mounted console owns one disposable resize watcher listening to both `VimResized` and `WinResized`.
- **Window stability & close separation:** Preserve `winid`s across resizes and hides whenever possible (`nvim_win_set_config`, `hide = true`, split resize), recreating windows only on topology changes. Separate internal topology changes from external closures (`q`, `:close`, `:only`, `:tabclose`) using expected window IDs and relayout generation. Arrange a blank replacement window ONLY for a Devon-initiated close that would otherwise close the last ordinary window of the sole tabpage (`E444`), preserving intentional `:tabclose`, `:only`, and exit. Track originating `(tabpage, winid)` per nested modal (`help -> confirm -> prompt`) and restore focus only while the closing interaction still owns focus and its origin remains valid.
- **Chrome degradation ladder & fit rescue:** Assign a single Layer 1 `chrome` composer to own `winbar` and float `footer` slots via pure `chrome.fit(slots, W)` across levels **L0** (`left + center + right`) -> **L1** (drop `center`) -> **L2** (`right` shrinks to `g? help`) -> **L3** (truncated title + counter) -> **L4** (truncated title only) -> **L5** (omit `winbar` on 1-row borderless floats to avoid `E36`). **Fit rescue:** if a visible float cannot fit with its configured border yet fits with `border = "none"`, drop the border and move chrome into `winbar` when height allows.
- **Explicit `DevonWidget` mount protocol:** Define a typed `DevonWidget` contract (`attach(ctx)`, `detach()`, `on_resize?(ctx)`, `selection_source?()`, `destroy()`) and `DevonAttachmentContext` (`pane`, `bufnr`, optional `winid`, `generation`, `on_dispose`) so built-in widgets and custom caller-rendered panes survive hide/show, resize, orientation switches, and window rebinding cleanly. Define per-window cursor/view semantics when two windows display the same buffer.
- **Decoupled actions & reusable preview:** Resolve buffer-local actions through Layer 0 `DevonSelectionSource` (zero Layer 1 -> Layer 2 imports), reject duplicate `(mode, key)` entries, dispatch shared-buffer maps by active window, and restore only mappings/`winbar` values Devon still owns on `detach()`. Provide reusable Layer 1 `preview.follow` (`v0.2.0` Committed) supporting rendered docs and non-mutating borrowed read-only file buffers plus remote `<C-d>/<C-u>` scrolling, composed directly inside preview-capable `confirm`.

<a name="widgets"></a>

## 7. Data Views and Interactive Controls

### REQ-WID-01 — Shared Render Core, Async Guards, States, and Events

- Back multi-line views (`table`, `tree`, `select`, `help` sheet, `confirm` body, and custom caller panes) with the shared Layer 0 `render` core producing typed `DevonSpan` / `DevonLine` / `DevonDoc` snapshots and independent text, span, and identity diffs. A no-op render MUST issue **0** buffer text writes; a single-row or highlight-only update MUST leave unrelated lines, extmarks, and named marks intact. Coalesce high-frequency widget updates to at most one render per event-loop tick (plus optional `batch(fn)`).
- Keep handle-returning constructors synchronous on the main loop (with immediate validation errors), and route asynchronous data delivery through explicit request tokens (`guard:next()` / `is_current(token)`) and `vim.in_fast_event()` scheduling.
- `table`, `tree`, and `log` implement `:set_state("ready" | "loading" | "empty" | "error", msg?: string | DevonFragment[])` as a non-destructive state overlay rendering real text with semantic highlights bound to no item ID.
- `table` and `tree` emit coalesced, deduplicated `on_cursor(id | nil, ctx)` callbacks carrying `winid`, preserve cursor identity and relative scroll offset per attached window via `winsaveview()`, expose `:get(id)` and scoped `:on(event, fn) -> unsubscribe`, and support multi-select (`v0.2.0` Candidate: `toggle_mark`, `marked_ids`, `ids_in_range` 1-based inclusive with live Visual `line("v")`/`line(".")` `ctx.ids`).

### REQ-WID-02 — Data Views (`table`, `tree`, `log`, `kv`)

- **`table` & `tree` (Unified Row Engine & Responsive Column Allocation):** Keep `table` and `tree` as ergonomic public façades over one shared row/column/document engine. Reject duplicate IDs before mutating the buffer. Callers own sorting and filtering and pass ordered rows/nodes to `:render()`; Devon preserves stable `id`, viewport offset, and optional cell `match?: integer[]` highlights (styled with `DevonMatch`). Allocate columns cleanly via `min_width`, `priority`, and `flex`: drop lowest-priority columns when `sum(min_width) + separators` exceeds available width (showing `+N cols` in `DevonDim` in the right chrome slot, never pointing `ctx.col_id` at a hidden column, while full data stays accessible via `get(id)` and preview), cap natural widths at `width`/`max_width`, distribute leftover space by `flex`, or shrink down to `min_width` before truncating with `icons.truncate`. Narrow tree indentation to `1` cell (dropping guides to spaces) when `depth * indent` exceeds 40% of width, and pass `width` and `icons` into `format_node`. In `v0.2.0` Committed, add `tree:update_node(id, patch)`, right-aligned real-text `columns`, and per-node generation-guarded lazy `on_expand(id, done)`.
- **`log`:** Set local `undolevels = -1` on owned log buffers before the first write (never on borrowed user buffers). Stitch partial lines across chunks, batch writes via `flush_ms`, strip ANSI escapes and `\r` overwrites, and bound **displayed `max_lines`**, **queued bytes**, and **unterminated partial-line length**. Adjust reader cursor and `topline` per window on top-trim, auto-scroll only when `follow` is active and the window sits at the tail, drop late appends post-destroy, and add `pause()`/`resume()` with unread and truncation indicators in `v0.2.0` Committed. (Rich mutable/streaming documents use `render`, not `log`.)
- **`kv.format` (`v0.2.0` Committed):** Pure formatter in Layer 0 `text` (re-exported as `devon.kv.format`) compiling structured label/value/badge summaries (`width`, `indent`) into typed `DevonDoc` lines and spans, enforcing dual-encoded text + highlight badges (`[stale]`, `[unknown]`, `[est]`).

### REQ-WID-03 — Interactive Controls (`prompt`, `confirm`, `select`, `composer`)

Standardize interactive controls on a typed `DevonHandle` (`cancel()`, `close()`, `is_open()`, `on(event, fn)`, `update(patch)`).

- **`prompt`:** Usable both as a floating prompt and as an embeddable layout pane (`opts.pane`). Return `DevonHandle` synchronously. Assign `filetype = "devon_prompt"` (plus `b:devon_role`/`b:devon_client`). Coalesce and deduplicate `TextChangedI`/`TextChanged`/`TextChangedP` dispatches outside `on_lines` textlock (`E565`). Pre-fill `default` with `startinsert!` at end-of-line without firing an initial `on_change`. Treat `<CR>` as a **commit request**: keep the prompt buffer, focus, and insert-mode context valid until pending TUI input (including same-burst bracketed paste) is applied, reject duplicate `<CR>` and honor cancellation/owner destruction during the commit window, then read live lines, join newlines with `join_newlines` (default `" "`, never trimming whitespace), invalidate pending `on_change`, close, restore eligible focus, and invoke `done(val | nil)` once. Handle completion-menu `<CR>` cleanly and map `i_<Esc>`, `n_<Esc>`, `n_q`, and explicit `i_<C-c>`.
- **`confirm`:** Preselect Cancel. Return `true` only on explicit confirmation; every other exit (Cancel, `<Esc>`, `q`, external close, `handle:cancel()`, or triggered `cancel_on` token / disappeared bound item—distinguishing removed vs. filtered-out records) invokes `done(false)` exactly once. In `v0.2.0` Committed, compose `preview` (`<C-d>/<C-u>` scroll from menu focus), expose `handle:mark_stale(reason?)` and `handle:update({ preview?, message?, enabled?, reason? })`, and pass a regeneration request token to `on_regenerate(handle, token)` so late completions from superseded drifts cannot re-arm Confirm (Confirm stays disabled until the latest regeneration succeeds, and authoritative validation MUST run in the backend at execution time). Keep `arm_delay_ms` optional; compose phrase confirmation with `prompt`.
- **`select` (`v0.2.0` Candidate):** Keyboard-only console-local float picker (`j`/`k`/`<CR>`/`<Esc>`/`q`), skipping `disabled` items, invoking `done(item | nil, idx | nil)` once and restoring valid focus.
- **`composer` (Review/Approval Candidate Profile):** Multi-line editor usable as a float or embedded layout pane (retaining native undo), accepting optional display-only `context?: DevonFragment[]`, persisting drafts synchronously via `on_persist(text)` on pane switch or `VimLeavePre` without invoking `done`, and distinguishing `{ status = "submitted", text = text }`, `{ status = "cancelled" }`, and `{ status = "closed" }` on interactive exit.

<a name="feedback-integration"></a>

## 8. Host Integration, Progress, and Capabilities

### REQ-INT-01

- Expose `devon.api_level` (cumulative monotonic integer), `devon.features` (advertised capability map separating `stable` and `experimental` tiers), side-effect-free `devon.has(feature: string) -> boolean`, and helper `devon.require({ api = n, features = { ... } }) -> boolean, string?`. Stable feature strings never break silently; any deprecation requires at least one full API level of notice. Experimental features (such as `devon.testing`) are explicitly marked and may evolve across minors.
- Expose idempotent `devon.setup(opts?)` with documented merge semantics for one-time host configuration (`border`, `help_key`, `icons`, `highlights`, `zindex_base`, `notify_sink`, `progress_sink`, `on_status_change`). Resolve host defaults at open/render time so clients loaded before `setup()` pick up host styling, and permit per-instance overrides via `DevonStyle` so standalone clients never need to call `setup()`.
- Register all 21 semantic `Devon*` highlight groups (hard cap 24 until `v1.0.0`) with `default = true` linked to standard Neovim groups, re-linking automatically in the lazy `ColorScheme` augroup and supporting all three `highlights` customization forms (link string, attribute table, `DevonThemeCtx` function).
- Provide `:checkhealth devon` reporting Neovim version compatibility, zero-dependency and `plugin/` isolation checks, global `'winborder'`/`'clipboard'` state, active `api_level` and `stable`/`experimental` features, missing `cterm*` warnings on explicit RGB highlights, unknown highlight keys, `ambiwidth=double` icon fallbacks or `"nerd"` width advisories, and host setup diagnostics.

### REQ-INT-02

- **`notify(text, level?, opts?)`**: Without `opts.key`, delegate directly to `notify_sink` (dynamically resolving current `vim.notify`). With `opts.key`, maintain an MRU-ordered progress table keyed by client namespace (`"<client>:probe"`) with optional Neovim `0.12`-aligned metadata (`status`, `percent`, `title`, `source`), retaining terminal states for `clear_after_ms` (`3000` ms default, guarded by `key` + `generation`), forwarding `WARN+` terminal states to `notify_sink`, and triggering throttled `on_status_change` (at most once per `100` ms) plus `User DevonStatus` strictly on mutation or expiry. Support an opt-in `progress_sink` (including a lightweight built-in Neovim `0.12+` `nvim_echo({ kind = "progress" })` adapter) so hosts can mirror progress one-way without duplicate display; treat Devon's internal MRU store as a `0.11` compatibility layer eligible for sunset once the floor advances to `0.12+`.
- **`status(opts?) -> string`** and **`status_items() -> DevonStatusItem[]`**: Strictly pure, side-effect-free reads. `status()` formats the active MRU item with `(+N)`, strips `\r`/`\n`, truncates to `max_width` (`48` default), returns `""` when idle, and escapes literal `%` to `%%` once when `{ escape_statusline = true }`. `status_items()` returns an MRU-ordered snapshot array (`{}` when idle). Never emit redraws or autocmds from getters.

<a name="verification"></a>

## 9. Verification and Quality Gates

### REQ-VER-01

| Verification tier | Required evidence |
| --- | --- |
| Offline headless (`0.11` / `0.12`) | Network-isolated checks on CI qualification targets Neovim `0.11.0`, `0.12.0`, and `0.12.6` (plus a `0.12` `ui2`/`vim._core.ui2` attached-UI + `cmdheight = 0` row) covering Lua syntax, zero-side-effect `require("devon")` / `has()` / pure formatters, single lazy highlight/ColorScheme init, late-`setup()` highlight precedence, **6-point multi-resolution matrix** (`40×12`, `60×20`, `80×24`, `70×55`, `120×40`, `220×65`/`320×80`, plus `notermguicolors` and `ambiwidth=double` with `"unicode"` / `"nerd"` presets), deterministic render-cost gates (0 writes on no-op 500-row render, 1-row isolation preserving unrelated marks), 2-window buffer view & out-of-order `detach()`, `WinResized`/`VimResized`, prompt textlock safety, Cancel-default confirm & superseded regeneration tokens, bounded log line/byte/partial-line caps, pure statusline getters & `%` escaping, and `:checkhealth devon`. |
| PTY / SSH (`mouse = ""` & redraw) | Real pseudo-terminal verification of same-burst bracketed-paste + `<CR>` prompt submission, completion-menu `<CR>`, `i_<C-c>` / `<Esc>`, orientation/resize collapse and restore, `yank()` without implicit clipboard queries, and SSH output byte metrics. |
| Host / standalone client integration | Identical console fixture executed both standalone (zero host config) and under a real/simulated host bridge (`azalea.nvim` + `hoopa-ring.nvim`) verifying single `setup()`, load-order independence, shared `Devon*` theme links, and statusline progress integration. |

### REQ-VER-02

Report exact commands, Neovim versions, and pass, fail, or unavailable results separately across offline-headless, grid-snapshot (experimental), PTY/SSH, and host/standalone tiers in pull requests. Enforce deterministic render-cost and resolution-matrix gates from `v0.1.0`, and calibrate cross-platform latency and SSH byte metrics against documented baselines before `v1.0.0`.
