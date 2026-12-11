**English** · [简体中文](PRD.zh-CN.md) · [Back to README](../README.md) · [Design](DESIGN.md) · [Roadmap](ROADMAP.md)

<a name="prd"></a>

# Devon.nvim Product Requirements

<a name="product-scope"></a>

## 1. Product Scope and Status

`poryatlas/devon.nvim` (`require("devon")`) takes its name from Devon Corporation in Rustboro City, Hoenn. The [icon depicts Devon Corporation Headquarters with a peeking Beldum](../assets/icon.png). The project uses the [MIT License](../LICENSE), Copyright 2026 Pory Atlas. This branch implements `v0.1.0` Base UI (`api_level = 1`) on the qualified `v0.0.x` substrate (`api_level = 0`). The `v0.1.0` release tag is pending.

Devon.nvim is **the SSH-safe, zero-dependency, versioned native Lua UI kernel for Neovim frontends to external tools** (serving the editor host `poryatlas/azalea.nvim` and standalone tool consoles such as `poryatlas/Hoopa`'s `hoopa-ring.nvim`):

1. **Small, finished, high-craft kernel.** Provide a shared multi-line document renderer, unified window/layout engine with multi-resolution responsiveness, single-owner chrome and action dispatch, stable-ID tables and trees, paste-safe and textlock-safe prompts, Cancel-default confirmation dialogs, and disciplined borrowed-buffer handling—capped at **<= 20 public modules at `v1.0.0`**. Composed confirmation previews are planned for `v0.2.0`.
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
| Side-effect-free loading and pure formatters | Ship no top-level `plugin/` directory. `require("devon")`, `devon.has()`, `devon.require()`, the `text.compile` and `text.fit` formatters, and the status getters perform zero option mutations, zero highlight registrations, zero autocmds, zero timers, and zero I/O. |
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
- Expose `yank(text, opts?)` for explicit raw-value copying (bypassing padding or formatting). Write to the unnamed `"` register by default, bypassing `'clipboard'` redirection. Write to `+` or `*` only when explicitly requested, and never query the clipboard.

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
- **Built-in icon presets & `ambiwidth` width contract:** Ship three built-in presets—`"ascii"` (deterministic default, universal SSH & `ambiwidth=double` safe), `"unicode"` (crisp non-emoji box-drawing/geometric glyphs), and `"nerd"` (explicit opt-in Nerd Font v3 preset using stable Font Awesome BMP PUA + box-drawing glyphs; never auto-detected)—plus partial table overrides (`DevonIconsSpec`) covering a 14-slot UI chrome catalog (cap 20: twisties `expanded`/`collapsed`/`leaf`, `indent_guide`, `mark`, `truncate`, `separator`, `hint_sep`, `prompt`, `ok`/`warn`/`error`/`info`/`loading`). Keep file-type/domain icon databases (e.g., `mini.icons`, `nvim-web-devicons`) outside Devon's zero-dependency kernel—callers compose them via `DevonFragment[]` in `format_node`, `cells`, or `DevonTitle`—and document `vim.g.have_nerd_font` wiring and `blend()` as `doc/devon.txt` recipes. Measure every icon slot under runtime `strdisplaywidth()` (respecting `setcellwidths()`), pad same-width groups (e.g., twisties) to uniform width, fall back any `"unicode"` slot whose width changes under `ambiwidth=double` to `"ascii"`, and report `"unicode"` fallbacks or `"nerd"` + `ambiwidth=double` without `setcellwidths()` in `:checkhealth`. Never animate `loading`.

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
- The typed **`DevonWidget` mount protocol** defines `attach(ctx)`, `detach(ctx?)`, `on_resize?(ctx)`, `selection_source?()`, and `destroy()`. `DevonAttachmentContext` carries `pane`, `bufnr`, `winid?`, `generation`, `attachment?`, `role?`, and `on_dispose`. On detach, the layout runs disposal hooks before passing the same context so widgets can release one window's attachment, including when windows detach out of order. Built-in widgets and custom caller-rendered panes preserve state across hide/show, resize, orientation switches, and window rebinding.
- **Decoupled actions & reusable preview:** Resolve buffer-local actions through Layer 0 `DevonSelectionSource` (zero Layer 1 -> Layer 2 imports), reject duplicate `(mode, key)` entries, dispatch shared-buffer maps by active window, and restore only mappings/`winbar` values Devon still owns on `detach()`. Provide reusable Layer 1 `preview.follow` (`v0.2.0` Committed) supporting rendered docs and non-mutating borrowed read-only file buffers plus remote `<C-d>/<C-u>` scrolling, composed directly inside preview-capable `confirm`.

<a name="widgets"></a>

## 7. Data Views and Interactive Controls

### REQ-WID-01 — Shared Render Core, Async Guards, States, and Events

- Back multi-line views (`table`, `tree`, the `help` sheet, `confirm` body, and custom caller panes) with the shared Layer 0 `render` core producing typed `DevonSpan` / `DevonLine` / `DevonDoc` snapshots and independent text, span, and identity diffs. A no-op render MUST issue **0** buffer text writes. A single-row or highlight-only update MUST leave unrelated lines, extmarks, and named marks intact. Coalesce high-frequency widget updates to at most one render per event-loop tick (plus optional `batch(fn)`).
- Keep handle-returning constructors synchronous on the main loop (with immediate validation errors), and route asynchronous data delivery through explicit request tokens (`guard:next()` / `is_current(token)`) and `vim.in_fast_event()` scheduling.
- `table`, `tree`, and `log` implement `:set_state("ready" | "loading" | "empty" | "error", msg?: string | DevonFragment[])` as a non-destructive state overlay rendering real text with semantic highlights bound to no item ID.
- `table` and `tree` emit coalesced, deduplicated `on_cursor(id | nil, ctx)` callbacks carrying `winid`, preserve cursor identity and relative scroll offset per attached window via `winsaveview()`, expose `:get(id)` and scoped `:on(event, fn) -> unsubscribe`, and support multi-select (`v0.2.0` Candidate: `toggle_mark`, `marked_ids`, `ids_in_range` 1-based inclusive with live Visual `line("v")`/`line(".")` `ctx.ids`).

### REQ-WID-02 — Data Views (`table`, `tree`, `log`, `kv`)

- **`table` and `tree`** share the row and document engine. Reject duplicate IDs before mutating the buffer. Callers own sorting and filtering and pass ordered rows or nodes to `:render()`. `:get(id)` reads the latest accepted data, while actions resolve against committed screen rows. Preserve cursor identity and viewport offset per window, and size shared views by the narrowest visible participating window. The table column allocator uses `min_width`, `priority`, and `flex`. It drops lowest-priority columns when `sum(min_width) + separators` exceeds available width and contributes `+N cols` in `DevonDim` to the right chrome slot, subject to chrome fitting. Full data stays accessible via `:get(id)`. Cap natural widths at `width`/`max_width`, distribute leftover space by `flex`, or shrink down to `min_width` before truncating with `icons.truncate`. Pass `width` and `icons` into tree `format_node`. Planned `v0.2.0` commitments include `tree:update_node(id, patch)`, right-aligned real-text `columns`, indent narrowing to `1` cell when `depth * indent` exceeds 40% of width, and per-node generation-guarded lazy `on_expand(id, done)`. Cell `match?: integer[]` and `ctx.col_id` remain in the Candidate Pool.
- **`log`** sets local `undolevels = -1` on owned log buffers before the first write. It preserves undo history in caller-lent display buffers. Stitch partial lines across chunks, batch writes via `flush_ms`, strip ANSI escapes, handle `\r` overwrites, and bound **displayed `max_lines`**, **queued bytes**, and **unterminated partial-line length**. Adjust reader cursor and `topline` per window on top-trim, auto-scroll only when `follow` is active and the window sits at the tail, and drop late appends after destruction. The `v0.2.0` plan adds `pause()`/`resume()` with unread and truncation indicators. Rich mutable or streaming documents use `render`.
- **`kv.format` (`v0.2.0` Committed):** Pure formatter in Layer 0 `text` (re-exported as `devon.kv.format`) compiling structured label/value/badge summaries (`width`, `indent`) into typed `DevonDoc` lines and spans, enforcing dual-encoded text + highlight badges (`[stale]`, `[unknown]`, `[est]`).

### REQ-WID-03 — Interactive Controls (`prompt`, `confirm`, `select`, `composer`)

The typed `DevonHandle` and `DevonConfirmHandle` expose `cancel()`, `close()`, `is_open()`, `on(event, fn)`, and `update(patch)`. Both modal handles finish cleanup and eligible focus restoration, then dispatch their outcome and `"close"` events before calling `done(...)` once. [Modal event signatures and ordering](DESIGN.md#layer-2-widgets)

- **`prompt`:** Usable both as a floating prompt and as an embeddable layout pane (`opts.pane`). Return `DevonHandle` synchronously. Assign `filetype = "devon_prompt"` (plus `b:devon_role`/`b:devon_client`). Coalesce and deduplicate `TextChangedI`/`TextChanged`/`TextChangedP` dispatches outside `on_lines` textlock (`E565`). Pre-fill `default` with `startinsert!` at end-of-line without firing an initial `on_change`. Treat `<CR>` as a **commit request**: keep the prompt buffer, focus, and insert-mode context valid until pending TUI input (including same-burst bracketed paste) is applied, reject duplicate `<CR>` and honor cancellation/owner destruction during the commit window, then read live lines, join newlines with `join_newlines` (default `" "`, never trimming whitespace), invalidate pending `on_change`, close, restore eligible focus, and invoke `done(val | nil)` once. Handle completion-menu `<CR>` cleanly and map `i_<Esc>`, `n_<Esc>`, `n_q`, and explicit `i_<C-c>`.
- **`confirm`** preselects Cancel and calls `done(true)` only on explicit confirmation. Every other exit calls `done(false)` exactly once. `cancel_on` and `bind` cancel independently. For `bind`, `:render()` defines membership. Removing the ID cancels, and a collapsed tree descendant cancels only with `cancel_on_hidden = true`. Externally filtered tables that need cancellation only on backend deletion pass a backend-driven `cancel_on` token alone. The level-1 `update()` patch changes presentation and resets the choice to Cancel when wording changes. The optional `mark_stale`, composed `preview` with `<C-d>/<C-u>` scrolling, extended `update()`, token-guarded `on_regenerate`, and `arm_delay_ms` are planned for `v0.2.0`. Authoritative validation MUST run in the backend at execution time. Compose phrase confirmation with `prompt`.
- **`select` (`v0.2.0` Candidate):** Keyboard-only console-local float picker (`j`/`k`/`<CR>`/`<Esc>`/`q`), skipping `disabled` items, invoking `done(item | nil, idx | nil)` once and restoring valid focus.
- **`composer` (Review/Approval Candidate Profile):** Multi-line editor usable as a float or embedded layout pane (retaining native undo), accepting optional display-only `context?: DevonFragment[]`, persisting drafts synchronously via `on_persist(text)` on pane switch or `VimLeavePre` without invoking `done`, and distinguishing `{ status = "submitted", text = text }`, `{ status = "cancelled" }`, and `{ status = "closed" }` on interactive exit.

<a name="feedback-integration"></a>

## 8. Host Integration, Progress, and Capabilities

### REQ-INT-01

- Expose `devon.api_level` (cumulative monotonic integer), `devon.features` (14 stable and 2 experimental keys at level 1), side-effect-free `devon.has(feature: string) -> boolean`, and helper `devon.require({ api = n, features = { ... } }) -> boolean, string?`. Stable feature strings never break silently. Any deprecation requires at least one full API level of notice. Experimental features (such as `devon.testing`) are explicitly marked and may evolve across minors.
- Expose idempotent `devon.setup(opts?)` with documented merge semantics for one-time host configuration (`border`, `help_key`, `icons`, `highlights`, `zindex_base`, `notify_sink`, `progress_sink`, `on_status_change`). Resolve host defaults at open/render time so clients loaded before `setup()` pick up host styling, and permit per-instance overrides via `DevonStyle` so standalone clients never need to call `setup()`.
- Register all 21 semantic `Devon*` highlight groups (hard cap 24 until `v1.0.0`) with `default = true` linked to standard Neovim groups, re-linking automatically in the lazy `ColorScheme` augroup and supporting all three `highlights` customization forms (link string, attribute table, `DevonThemeCtx` function).
- Provide `:checkhealth devon` reporting Neovim version compatibility, zero-dependency and `plugin/` isolation checks, global `'winborder'`/`'clipboard'` state, active `api_level` and `stable`/`experimental` features, missing `cterm*` warnings on explicit RGB highlights, unknown highlight keys, `ambiwidth=double` icon fallbacks or `"nerd"` width advisories, and host setup diagnostics.

### REQ-INT-02

- **`notify(text, level?, opts?)`** delegates keyless calls to `notify_sink` or the current `vim.notify`. Keyed calls synchronously update an MRU progress table using client-namespaced keys such as `"<client>:probe"` and optional Neovim `0.12`-aligned metadata (`status`, `percent`, `title`, `source`). Deliver host callbacks on the main loop. Forward current terminal `WARN+` items to the notification sink and deliver a fresh snapshot of each current keyed publication to the optional `progress_sink(item)`. Retain terminal entries for `clear_after_ms` (`3000` ms default), guarding expiry by key and generation. Emit `User DevonStatus` and throttle `on_status_change` to at most once per `100` ms on mutation or expiry. The built-in Neovim `0.12+` `nvim_echo({ kind = "progress" })` adapter is planned for `v0.2.0`. The MRU store is eligible for retirement once the floor advances to `0.12+`.
- **`status(opts?) -> string`** and **`status_items() -> DevonStatusItem[]`** are strictly pure reads. `status()` replaces line breaks with spaces and fits the active MRU message and `(+N)` suffix to `max_width` display cells (`48` default). It returns `""` when idle or when the width is nonpositive and escapes literal `%` to `%%` once after fitting when `escape_statusline = true`. `status_items()` returns fresh MRU-ordered snapshots (`{}` when idle).

<a name="verification"></a>

## 9. Verification and Quality Gates

### REQ-VER-01

| Verification tier | Required evidence |
| --- | --- |
| Offline headless (`0.11` / `0.12`) | Network-isolated checks on Neovim `0.11.0`, `0.12.0`, and `0.12.6`, plus attached `ui2` (`vim._core.ui2`) + `cmdheight = 0` on both `0.12` versions. Cover Lua syntax, zero-side-effect loading, capability queries, pure formatters and status getters, single lazy highlight/ColorScheme init, late-`setup()` highlight precedence, **6-point multi-resolution matrix** (`40×12`, `60×20`, `80×24`, `70×55`, `120×40`, `220×65`/`320×80`, plus `notermguicolors` and `ambiwidth=double` with `"unicode"` / `"nerd"` presets), deterministic render-cost gates (0 writes on no-op 500-row render, 1-row isolation preserving unrelated marks), 2-window buffer view & out-of-order `detach(ctx)`, `WinResized`/`VimResized`, prompt textlock safety, Cancel-default confirm and modal event order, bounded log line/byte/partial-line caps, statusline `%` escaping, and `:checkhealth devon`. |
| Experimental grid snapshots | Screen-cell layout and chrome-fit assertions via `devon.testing.grid()`, reported separately from stable contracts. |
| PTY / SSH (`mouse = ""` & redraw) | Real local PTY verification of same-burst bracketed-paste + `<CR>` prompt submission, completion-menu `<CR>`, `i_<C-c>` / `<Esc>`, orientation/resize collapse and restore, and `yank()` without implicit clipboard queries. Real SSH sessions and output byte metrics are separate evidence. |
| Host / standalone client integration | Run the same level-1 console fixture standalone and with a simulated `azalea.nvim` bridge before and after client load, verifying `setup()` merging, load-order independence, shared `Devon*` theme links, and statusline progress integration. Real host and external client runs are separate evidence. |

### REQ-VER-02

Report exact commands, Neovim versions, and pass, fail, or unavailable results separately across offline-headless, grid-snapshot (experimental), PTY/SSH, and host/standalone tiers in pull requests. Enforce deterministic render-cost and resolution-matrix gates from `v0.1.0`, and calibrate cross-platform latency and SSH byte metrics against documented baselines before `v1.0.0`. [Base UI local results](ROADMAP.md#v010-exit-criteria)
