**English** · [简体中文](PRD.zh-CN.md) · [Back to README](../README.md) · [Design](DESIGN.md) · [Roadmap](ROADMAP.md)

<a name="prd"></a>

# Devon.nvim Product Requirements

<a name="product-scope"></a>

## 1. Product Scope and Status

`poryatlas/devon.nvim` (`require("devon")`) takes its name from Devon Corporation in Rustboro City, Hoenn. The [icon depicts Devon Corporation Headquarters with a peeking Beldum](../assets/icon.png). The project uses the [MIT License](../LICENSE), Copyright 2026 Pory Atlas. [PR #2](https://github.com/poryatlas/devon.nvim/pull/2) passed the original three-version hosted checks and merged `v0.1.0` Base UI (`api_level = 1`) on the qualified `v0.0.x` substrate (`api_level = 0`). The `v0.1.0` tag remains unpublished. The unpublished `v0.2.0` candidate adds API level 2. Its 19 core modules include `preview.lua`. The type-only `types.lua` and experimental `testing.lua` are counted separately.

Devon.nvim is **the SSH-safe, zero-dependency, versioned native Lua UI kernel for Neovim frontends to external tools** (serving the editor host `poryatlas/azalea.nvim` and standalone tool consoles such as `poryatlas/Hoopa`'s `hoopa-ring.nvim`):

1. **Small, finished, high-craft kernel.** Provide a shared multi-line document renderer, unified window/layout engine with multi-resolution responsiveness, single-owner chrome and action dispatch, stable-ID tables and trees, paste-safe and textlock-safe prompts, Cancel-default confirmation dialogs, and disciplined borrowed-buffer handling—capped at **<= 20 public modules at `v1.0.0`**. Level 2 adds confirmation previews.
2. **Host-agnostic reuse as a versioned dependency.** Because Devon is a process-wide singleton (one highlight registry, one status store), it is designed to be declared as a plugin dependency rather than vendored. Standalone tool clients call `require("devon")` directly, customize appearance per instance via `DevonStyle`, and automatically inherit host theme links, colors, icons, borders, and progress integration when a host calls `devon.setup()` once.

<a name="core-boundaries"></a>

## 2. Platform Floor and Core Boundaries

### REQ-CORE-01

**Stage B requires Neovim 0.12.0 or later** and targets stable releases on `0.12.x` and `0.13.x`. The [fixed samples](#verification) are `0.12.0`, `0.12.7` and `0.13.0`. Version `0.12.6` remains in range outside the fixed matrix.

The [governance amendment](../.specify/memory/constitution.md#governance) is in effect and authorizes B development. Public support switches when an authorized maintainer publishes a passing record for B’s final commit in the B pull request discussion. Until then, including after a merge, failed checks, missing evidence or a revision mismatch, the [stage A record](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863) governs support for `0.11.x` and `0.12.x` from `0.11.0`.

Users on `0.11` can pin [A’s accepted commit](https://github.com/poryatlas/devon.nvim/commit/316cf0793f2a32bcbb6b05014eefa8dcf56a957f) or upgrade to a target release before using B. Level-1 clients keep their existing API and progress semantics, including most-recent-first order, independent snapshots and expiry by full key and generation. See the [migration notes](../README.md#readme-platforms) to find results by revision.

- Use native APIs available at `0.12.0`, including `vim.text.diff`, `vim.validate`, array `hl_group` extmarks, `nvim_open_win`, `winfixbuf`, `WinResized` and read-only `'winborder'`. Do not add `0.10` compatibility shims. Only adaptations proven exclusive to `0.11` may retire.
- Preserve `0.12.0` support for split resizing, measurement on the owning tab and named-mark restoration. Pass `buffer` (never `buf`) to buffer-local `nvim_create_autocmd`, and never combine `buffer` with `pattern`.
- Normalize control bytes, CR/LF, and table tabs explicitly before measuring display width with runtime `strdisplaywidth()` (respecting `ambiwidth` and `setcellwidths()`; when tabs are intentionally retained in code/log contexts, measure with the target window's actual starting column). Reserve space for `icons.truncate` (default ASCII `>`), handle zero- or one-cell budgets without error, place highlights strictly on final-line UTF-8 byte ranges `[start_byte, end_byte)`, and keep raw un-truncated values accessible for detail views and `yank()`.

### REQ-CORE-02

Devon.nvim MUST uphold strict clean-room, zero-dependency, size-budget, and stop-line boundaries:

| Boundary | Contract |
| --- | --- |
| Zero runtime dependencies | Depend solely on built-in Neovim Lua and Vim APIs. Require no third-party libraries (`nui.nvim`, `plenary.nvim`, icon packs) and no specific plugin manager. |
| Side-effect-free loading and pure formatters | Ship no top-level `plugin/` directory. `require("devon")`, `devon.has()`, `devon.require()`, the `text.compile`, `text.fit` and `kv.format` formatters, and the status getters perform zero option mutations, zero highlight registrations, zero autocmds, zero timers, and zero I/O. |
| Lazy highlight initialization | If the host has not called `setup()`, lazily register `default = true` `Devon*` highlight groups and a single `ColorScheme` augroup on the first highlight-applying buffer or window operation. Late `setup({ highlights = ... })` replaces Devon's own fallback defaults while preserving explicit user or colorscheme overrides. |
| Clean-room MIT & module budget | Implement all modules clean-room under the [MIT License](../LICENSE) and keep the `v1.0.0` surface within **<= 20 public modules**. Community projects cited in [docs/DESIGN.md](DESIGN.md) inform behavioral patterns only. |
| Explicit non-goals & stop lines | Never replace global `vim.ui.input`, `vim.ui.select`, `vim.notify`, or command-line/message UI. Never build a picker framework, notification popup UI, terminal manager, `oil.nvim`-style editable-buffer mutation engine, chat UI framework, CSS/Flexbox/responsive DSL, reactive virtual DOM / signal store, animation or spinner timers, backdrop windows / `winblend`, scrollbar floats, per-redraw Lua statusbar/statuscolumn callbacks (`%{%v:lua...%}`), subprocess runner, HTTP/RPC client, authentication layer, configuration merging engine, custom diff algorithm, or domain state persistence. |

<a name="isolation"></a>

## 3. Global UI, Terminal, and Lifecycle Isolation

### REQ-ISO-01

Devon.nvim MUST never hijack global editor options, global UI hooks, or user keyspaces:

- **Global `'winborder'` isolation (read-only respect):** Never modify `vim.o.winborder`. Resolve the default border for visible floats in order: **per-instance `border` -> host `setup({ border })` -> non-empty read-only `vim.o.winborder` -> `"rounded"`**, passing an explicit `border` to every floating window (structural/transparent floats always pass `"none"`). Only fit rescue (§6) may degrade a visible float's border to `"none"` on tiny screens. Compute border occupancy from occupied edges (including asymmetric custom borders).
- Never override `vim.ui.input`, `vim.ui.select` or `vim.notify`, change `vim.o.mouse` or `vim.o.clipboard`, or implicitly read or write registers `+` or `*`. Buffer-local actions default to `nowait = false` to preserve sequences such as `gg` and `g?`. Never bind `<leader>` or `<SID>`. In Normal, Visual and operator-pending modes, reject every expanded key beginning with `?`. Validate actions, help and close keys as a batch before installation. A conflict leaves user mappings intact.
- Display panes default to `q` to close and the host help key or `g?`. Borrowed panes (`role = "code"` or `borrowed_readonly`) inherit neither shortcut. They retain user mappings, macro recording (`qa`), native follow (`q=` where available) and reverse search. Set layout `close_keys = { "q" }` to take over that prefix and close once in a matching pane, or `false` or `{}` to disable close keys. Set pane `help_key` explicitly to enable help on borrowed code, or use `false` or `""` to disable it.
- **Offline and timer discipline:** Perform zero network I/O and spawn zero subprocesses. Register at most one persistent global augroup (`ColorScheme`, lazily created). Scope instance autocmds (`VimResized`, `WinResized`, `WinClosed`, `WinEnter`, `TabClosed`, `VimLeavePre`) per mounted instance and tear them down on `destroy()`. Never run background polling or animation timers; permit only explicit event-driven one-shot timers cancelled on cleanup.

### REQ-ISO-02

All interactive workflows MUST operate fully over keyboard-only SSH (`mouse = ""`) with zero idle redraws and clear ownership boundaries:

- Render searchable and copyable content (labels, IDs, badges, right-aligned auxiliary columns, summaries, and logs) into real buffer lines so native `/`, `yy`, and Visual selection work seamlessly. Never mask primary data content with virtual text over empty lines.
- Separate **buffer lifetime**, **text-write permission**, and **window ownership** into three explicit attachment modes:
  1. For an **owned scratch buffer**, Devon manages lifetime, options and unique names (`devon://...#n`, customizable `filetype` plus `b:devon_role` and `b:devon_client`). Display buffers keep `modifiable = false`. An owned `prompt` is editable while open and locks on close or destruction. The candidate `composer` would follow the same rule.
  2. **Caller-lent display buffer:** Caller owns buffer lifetime and explicitly grants exclusive text-rendering rights to a single Devon renderer. Devon never deletes the buffer on `destroy()` and never destroys pre-existing undo history unintentionally.
  3. For a **borrowed code or preview buffer** (`role = "code"`), the caller or user controls content, undo history, `modifiable`, `filetype` and editor options (`diff`, `scrollbind`, `number`, `signcolumn`, `statuscolumn`). Devon leaves these intact and applies no baseline UI window options, focus-cue `winhighlight` or `winfixbuf = true`. Multiple namespace-isolated decoration attachments may coexist. Teardown removes only extmarks, autocmds, mappings and `winbar` values Devon still owns.
- Expose `yank(text, opts?)` for explicit raw-value copying (bypassing padding or formatting). Write to the unnamed `"` register by default, bypassing `'clipboard'` redirection. Write to `+` or `*` only when explicitly requested, and never query the clipboard.

<a name="visual-appearance"></a>

## 4. Visual Polish, Theming, Colors, and Icons

### REQ-VIS-01 — Titles, Chrome Polish, Focus Cues, and Spacing

- Use one `DevonStyle` mixin across `popup`, `split`, `layout`, panes, and modals supporting styled fragment titles (`DevonTitle = string | DevonFragment[]`), `title_pos` (`"left" | "center" | "right"`; modals default `"center"`, panels default `"left"`), `border`, horizontal `padding` (floats default `1` leading space with right-side reserved width and zero trailing spaces; splits default `0`; no vertical filler rows), `width`/`height` (`DevonSize`), `icons`, per-instance `highlights` remapping, and `zindex_base`.
- Bordered floats use native `title` chunks, `title_pos` and `footer`. Borderless floats and splits use `winbar` when space permits. Fit titles and footers with `text.fit()`. Both surfaces must display `~/repo $HOME 50%` literally without expanding paths or variables or doubling visible percent signs, even when truncated.
- **Active vs. inactive focus cues:** In multi-pane layouts (>= 2 visible panes), distinguish the focused pane visually via coalesced `WinEnter` updates—updating Devon-owned `FloatBorder:DevonBorder[Active]` and `FloatTitle:DevonTitle[Active]` on floats, and native `WinBar`/`WinBarNC` + `DevonTitleActive` on splits—while NEVER touching `winhighlight` on `role = "code"` panes.
- Render compact key hints as styled `{ key, "DevonKey" }` + `{ " " .. desc, "DevonMuted" }` pairs joined by `icons.hint_sep` in `DevonDim`. Display a position indicator only when content exceeds window height—using native zero-Lua-cost `%l/%L` (tables/trees) or `%P` (logs/details) in `winbar`, and coalesced `CursorMoved` updates (`12/80`) in the float `footer`. Never use `%{%v:lua...%}` per-redraw callbacks, backdrop windows, `winblend`, scrollbar floats, or animation timers.

### REQ-VIS-02 — Highlights, Colors, and Icon Presets

- **Bounded semantic token palette (21 tokens, hard cap 24 until `v1.0.0`):** Register 21 semantic `Devon*` tokens (`DevonNormal`, `DevonBorder`, `DevonBorderActive`, `DevonTitle`, `DevonTitleActive`, `DevonFooter`, `DevonCursorLine`, `DevonHeader`, `DevonAccent`, `DevonKey`, `DevonDim`, `DevonMatch`, `DevonOk`, `DevonWarn`, `DevonError`, `DevonInfo`, `DevonMuted`, `DevonStale`, `DevonUnknown`, `DevonEstimated`, `DevonMark`). Built-in defaults stay link-only so both truecolor themes and 16-color / `notermguicolors` SSH terminals remain legible. Dual text + color encoding remains mandatory for all status badges.
- **Three highlight customization forms + per-instance remapping:** `setup({ highlights = ... })` MUST accept (1) link strings (`"DiagnosticOk"`), (2) explicit `nvim_set_hl` attribute tables (`fg`/`bg`/`bold`/`italic`/`reverse`/`ctermfg`/`ctermbg`; missing `cterm*` on explicit RGB emits a `:checkhealth devon` warning), and (3) a dynamic `fun(ctx: DevonThemeCtx): table` callback evaluated lazily and re-evaluated inside `ColorScheme` (wrapped in `pcall` with graceful fallback and `:checkhealth` reporting). Per-instance `DevonStyle.highlights` supports **token-name remapping** (`{ DevonBorder = "MyBorder" }`) without mutating global highlight definitions or calling `nvim_win_set_hl_ns`. Ignore unknown highlight keys (reporting them in `:checkhealth`) for forward compatibility.
- **Built-in icon presets & `ambiwidth` width contract:** Ship three built-in presets—`"ascii"` (deterministic default, universal SSH & `ambiwidth=double` safe), `"unicode"` (crisp non-emoji box-drawing/geometric glyphs), and `"nerd"` (explicit opt-in Nerd Font v3 preset using stable Font Awesome BMP PUA + box-drawing glyphs; never auto-detected)—plus partial table overrides (`DevonIconsSpec`) covering a 14-slot UI chrome catalog (cap 20: twisties `expanded`/`collapsed`/`leaf`, `indent_guide`, `mark`, `truncate`, `separator`, `hint_sep`, `prompt`, `ok`/`warn`/`error`/`info`/`loading`). Keep file-type/domain icon databases (e.g., `mini.icons`, `nvim-web-devicons`) outside Devon's zero-dependency kernel—callers compose them via `DevonFragment[]` in `format_node`, `cells`, or `DevonTitle`—and document `vim.g.have_nerd_font` wiring and `blend()` as `doc/devon.txt` recipes. Measure every icon slot under runtime `strdisplaywidth()` (respecting `setcellwidths()`), pad same-width groups (e.g., twisties) to uniform width, fall back any `"unicode"` slot whose width changes under `ambiwidth=double` to `"ascii"`, and report `"unicode"` fallbacks or `"nerd"` + `ambiwidth=double` without `setcellwidths()` in `:checkhealth`. Never animate `loading`.

<a name="consumer-scenarios"></a>

## 5. Target Consumer Scenarios

### REQ-USE-01

[Acceptance criteria](#future-acceptance) separate the commitments to named consumers from candidates. Each candidate, including the review workbench, requires a named consumer to file an issue committing to integrate it.

| Consumer / Archetype | Pull status | Core requirements | Required toolkit capabilities |
| --- | --- | --- | --- |
| **A. `poryatlas/azalea.nvim`** (Editor host Base UI) | **Named consumer (`v0.1.0`)** | Keyboard-only SSH operation; owned & lent multilingual tables/trees; paste-safe & textlock-safe local filter prompts; Cancel-default confirmation; concurrent MRU single-line progress and one-shot notification delegation; responsive relayout and live log streaming while a prompt is open; explicit `yank()`. | `theme`, `style`, `text`, `render`, `buf`, `guard`, `win` (`popup`/`split`), `layout`, `chrome`, `actions` (`help`), `table`, `tree`, `log`, `prompt`, `confirm`, `status`, `require()`, `:checkhealth devon` |
| **B. `poryatlas/Hoopa` — `hoopa-ring.nvim`** (Daemon & multi-route / telemetry console) | **Named consumer (`v0.2.0` candidate)** | Multi-view SSH/tmux console (collapsible group/node trees, connection tables, health/quota summaries, live logs); cancellable probes with single-node `tree:update_node` & right-aligned latency columns; master-detail `preview.follow`; Cancel-default dry-run diff `confirm` with drift regeneration tokens; pane zoom toggle; dual-encoded `kv.format` summaries; log `pause()`/`resume()`. | `preview.follow`, `confirm.preview` + regeneration tokens + `handle:update()`, `tree:update_node` + right-aligned columns + lazy `on_expand`, `kv.format`, `log` `pause()`/`resume()`, `layout:toggle_zoom()`, multi-resolution orientation & responsive columns |
| **C. Layered config & resource control planes** | **Pull-driven candidate (`v0.2.0` Candidate Pool)** | Cell-level toggle matrices (`ctx.col_id`), multi-select batch actions (`ctx.ids`), collapsible sections, match highlights, console-local `select`, pane-bound `tabs`. | Requires a named consumer’s integration commitment in an issue. |
| **D. Review / approval workbenches** | **Pull-driven candidate (Review/Approval Profile)** | Borrowed multi-window `role = "code"` diff panes (via `:tabnew` + split recipe), extmark-backed `decor` anchors + `m'` nav, float + pane-embeddable `composer` (`on_persist`, `VimLeavePre`), runtime `layout:set_root()`. | Requires a named review consumer’s integration commitment in an issue. |

<a name="window-layout"></a>

## 6. Windows, Multi-Resolution Layouts, Chrome, Actions, and Preview

### REQ-LAY-01 — Windows, Clamped Sizing, and Z-Index

- Back `popup` and `split` handles with one unified internal window engine (`win`) exposing idempotent `open()`, `hide()`, `show()`, `update(cfg)`, `focus()`, `is_open()`, `bufnr()`, `winid()`, `set_chrome()`, and `destroy()`. Allow open string `role` names with built-in presets (`"panel"`, `"detail"`, `"prompt"`, `"confirm"`, `"select"`, `"help"`, `"composer"`, `"code"`).
- Support clamped responsive sizing **`DevonSize`** (`number | "auto" | { ratio?, cells?, min?, max? }`) with sensible role defaults (e.g., console float width capped at `max = 180`, height at `max = 60` so 4K/ultrawide monitors stay readable; modals capped at `max = 72–80`), clamping `min` to available space so tiny terminals degrade gracefully instead of failing unless usable interior content is `< 1` cell (`fits = false`). Support `relative = "editor" | "win" | "cursor"`.
- Keep Devon's default `zindex` ladder strictly below `100` (Neovim reserves `100` for insert completion, `200` for message scrollback, and `250` for cmdline completion), ordered locally as **`layout < prompt < composer < confirm / select < help`**, with host-configurable `zindex_base` and relative elevation above elevated owner floats.
- Apply explicit baseline UI `win_opts` (including `winfixbuf = true`) only to Devon-managed UI panes, never to `role = "code"` borrowed panes. Unlock and restore `winfixbuf` safely around internal buffer swaps, revalidating both window and active buffer after autocmds.
- Before `:mksession`, the host calls `devon.close_all({ client = "example-a" })` on the main loop. This releases the client’s registered instances including borrowed views, preserving caller-owned buffers, other clients and progress. Without arguments, only Devon-owned scratch instances close. The host decides whether to save after a cleanup failure. Devon leaves session hooks and options alone.

### REQ-LAY-02 — Multi-Resolution Orientation, Chrome Ladder, Attachment, and Preview

- Use `mode = "float" | "split"` with one to three `panes` or a nested `root` of type `DevonLayoutBox`. Require unique leaf names and at most three leaves. Level 1 accepts only one or two flat panes. In `orientation = "auto"`, try the requested topology, then a flat layout on the opposite axis and, for nested boxes, a flat layout on the original axis. Use a single visible pane when no multi-pane arrangement fits. Fixed `"horizontal"`, `"vertical"` and `"single"` retain their orientation. Respect minimum sizes, borders, `breakpoints` and `hysteresis` (default `4` cells).
- `layout:toggle_zoom(name?)` uses single-pane mode with no default binding. A different name switches the zoom target. Repeat the name or omit it to restore in the latest available space. Hidden panes report `winid = nil`. Retain `switch_pane`, `cycle_pane` and `layout:on("orientation", fn)`.
- Each mounted console owns one disposable set of listeners including `VimResized` and `WinResized`. Size layouts, standalone floats and splits against their own tabpage. Persistent changes in rows occupied by the command line, statusline or tabline must take effect without a manual resize. A command-line overlay consumes no extra rows. Recheck background pages by the time they become visible, without taking focus. Changing just a title must preserve a 23-row background float.
- Preserve selection, viewport and focus as space returns. Resizing a split on one axis must leave the other axis and unrelated windows unchanged, without deprecated resize calls. During `DiffUpdated`, Neovim `0.13` can reject synchronous layout changes. A rejected open must preserve the original error or refusal and leave no partial layout. The caller can use `vim.schedule()` to open once after the event, rechecking the client, request, tabpage, window, buffer and attachment. Discard stale requests.
- **Window stability & close separation:** Preserve `winid`s across resizes and hides whenever possible (`nvim_win_set_config`, `hide = true`, split resize), recreating windows only on topology changes. Separate internal topology changes from external closures (`q`, `:close`, `:only`, `:tabclose`) using expected window IDs and relayout generation. Arrange a blank replacement window ONLY for a Devon-initiated close that would otherwise close the last ordinary window of the sole tabpage (`E444`), preserving intentional `:tabclose`, `:only`, and exit. Track originating `(tabpage, winid)` per nested modal (`help -> confirm -> prompt`) and restore focus only while the closing interaction still owns focus and its origin remains valid.
- A single Layer 1 `chrome` composer owns `winbar` and the float `footer`. Pure `chrome.fit(slots, W)` degrades through **L0** (`left + center + right`), **L1** (drop `center`), **L2** (shrink `right` to `g? help`), **L3** (truncated title and counter), **L4** (truncated title only) and **L5** (omit `winbar` on one-row borderless floats to avoid `E36`). Drop a configured border to `"none"` only when the float needs that space to retain at least one interior cell. Move chrome to `winbar` if height allows.
- The typed **`DevonWidget` mount protocol** defines `attach(ctx)`, `detach(ctx?)`, `on_resize?(ctx)`, `selection_source?()`, and `destroy()`. `DevonAttachmentContext` carries `pane`, `bufnr`, `winid?`, `generation`, `attachment?`, `role?`, and `on_dispose`. On detach, the layout runs disposal hooks before passing the same context so widgets can release one window's attachment, including when windows detach out of order. Built-in widgets and custom caller-rendered panes preserve state across hide/show, resize, orientation switches, and window rebinding.
- Resolve buffer-local actions via Layer 0 `DevonSelectionSource` without Layer 1 importing Layer 2. Reject duplicate `(mode, key)` entries. For a shared buffer prefer the active window’s subscription, then an explicit buffer subscription. Unmatched views retain native input, mappings, counts and registers. Rebinding or detaching in any order must preserve newer user mappings and restore only mappings and `winbar` values Devon still owns.
- `devon.preview.follow(source, target_pane, render_fn, opts?)` observes a table or tree selection in a dedicated detail pane. Read the committed selection immediately and on remount. Invalidate pending requests as soon as the model changes. Return one of `lines`, `doc` or a loaded `bufnr` from `render_fn(id, ctx, done)`, wrapped in a `DevonPreviewSpec`, or call `done(spec)` later. Only the first completion counts. `debounce_ms` defaults to 0. Use `scroll_keys = false` to disable the source window’s `<C-d>` and `<C-u>`. The controller exposes `:scroll(delta)` and `:destroy()`. Preserve the borrowed file and its other readers.

<a name="widgets"></a>

## 7. Data Views and Interactive Controls

### REQ-WID-01 — Shared Render Core, Async Guards, States, and Events

- Back multi-line views (`table`, `tree`, the `help` sheet, `confirm` body, and custom caller panes) with the shared Layer 0 `render` core producing typed `DevonSpan` / `DevonLine` / `DevonDoc` snapshots and independent text, span, and identity diffs. A no-op render MUST issue **0** buffer text writes. A single-row or highlight-only update MUST leave unrelated lines, extmarks, and named marks intact. Coalesce high-frequency widget updates to at most one render per event-loop tick (plus optional `batch(fn)`).
- Keep handle-returning constructors synchronous on the main loop (with immediate validation errors), and route asynchronous data delivery through explicit request tokens (`guard:next()` / `is_current(token)`) and `vim.in_fast_event()` scheduling.
- `table`, `tree`, and `log` implement `:set_state("ready" | "loading" | "empty" | "error", msg?: string | DevonFragment[])` as a non-destructive state overlay rendering real text with semantic highlights bound to no item ID.
- `table` and `tree` coalesce and deduplicate `on_cursor(id | nil, ctx)` with a `winid`, preserve each window’s cursor ID and relative scroll offset via `winsaveview()`, and expose `:get(id)` and `:on("cursor", fn) -> unsubscribe`. Multi-select (`toggle_mark`, `marked_ids`, 1-based inclusive `ids_in_range` and live Visual `line("v")`/`line(".")` for `ctx.ids`) remains in the `v0.2.0` Candidate Pool. Level 2 selection sources add `source.snapshot(winid?, prior?)` and `source.observe(fn)` with idempotent unsubscribe. Existing actions still use `id_at` and `item_at`.

### REQ-WID-02 — Data Views (`table`, `tree`, `log`, `kv`)

- **`table` and `tree`** share the row and document engine. Reject duplicate IDs before mutating the buffer. Callers own sorting and filtering and pass ordered rows or nodes to `:render()`. `:get(id)` reads the latest accepted data, while actions resolve against committed screen rows. Preserve cursor identity and viewport offset per window, and size shared views by the narrowest visible participating window. The table column allocator uses `min_width`, `priority`, and `flex`. It drops lowest-priority columns when `sum(min_width) + separators` exceeds available width and contributes `+N cols` in `DevonDim` to the right chrome slot, subject to chrome fitting. Full data stays accessible via `:get(id)`. Cap natural widths at `width`/`max_width`, distribute leftover space by `flex`, or shrink down to `min_width` before truncating with `icons.truncate`. Pass `width` and `icons` into tree `format_node`. Cell matches and `ctx.col_id` remain in the Candidate Pool.
- `tree:update_node(id, patch)` accepts only `label`, `hl`, `columns` and opaque `data`. Replace supplied cells by declared column ID. Reject invalid patches atomically and update dependent ancestor summaries. Auxiliary columns default to right-aligned real text. When `depth * indent` exceeds 40% of usable width, use one space per level and omit guides.
- With `on_expand(id, done)`, a node marked `has_children = true` without a valid list loads once per effective expansion. Supply `done(children)` or `done(nil, err)`. Collapse cancels pending work while retaining successful data, including an empty list. To invalidate a branch, change its `load_key` in a full `:render()`. A visible expanded node reloads immediately unless explicit children take over. Reordering and telemetry updates preserve other requests.
- **`log`** sets local `undolevels = -1` on owned log buffers before the first write. It preserves undo history in caller-lent display buffers. Stitch partial lines across chunks, batch writes via `flush_ms`, strip ANSI escapes, handle `\r` overwrites, and bound **displayed `max_lines`**, **queued bytes**, and **unterminated partial-line length**. Adjust reader cursor and `topline` per window on top-trim, auto-scroll only when `follow` is active and the window sits at the tail, and drop late appends after destruction. `:pause()` freezes streaming writes for all readers of that log. Keep all three limits active. `:resume()` merges once, restores each reader and returns `{ unread = n, truncated = boolean }`. Count completed lines during the pause, including dropped lines. Repeated resume returns `{ unread = 0, truncated = false }`. Reserve mutable documents for `render`.
- **`devon.kv.format(items, opts?)`** returns a pure `DevonDoc` with one line per item. `width` includes `indent`. Reserve badge text and color before fitting the body. When the full badge cannot fit, display `S`, `?` or `E` for `[stale]`, `[unknown]` or `[est]` respectively and `>` for other badges. Zero width leaves each line empty.

### REQ-WID-03 — Interactive Controls (`prompt`, `confirm`, `select`, `composer`)

The typed `DevonHandle` and `DevonConfirmHandle` expose `cancel()`, `close()`, `is_open()`, `on(event, fn)`, and `update(patch)`. Both modal handles finish cleanup and eligible focus restoration, then dispatch their outcome and `"close"` events before calling `done(...)` once. [Modal event signatures and ordering](DESIGN.md#layer-2-widgets)

- **`prompt`** returns a `DevonHandle` synchronously for a float or embedded pane (`opts.pane`). Set `filetype = "devon_prompt"`, `b:devon_role` and `b:devon_client`. Coalesce and deduplicate `TextChangedI`, `TextChanged` and `TextChangedP` outside `on_lines` textlock (`E565`). Pre-fill `default` with `startinsert!` at end-of-line without an initial `on_change`. Map `i_<Esc>`, `n_<Esc>`, `n_q` and `i_<C-c>` explicitly.
  - Treat `<CR>` as a commit request. Preserve the buffer, focus and insert mode until queued input including same-burst bracketed paste applies. Ignore duplicate `<CR>`, honor cancellation and owner destruction, then read live lines. Join with `join_newlines` (default `" "`) without trimming, invalidate pending `on_change`, close, restore eligible focus and call `done(val | nil)` once.
  - Each floating or embedded prompt has a private temporary draft. Devon rejects competing window bindings before accepting them. Cleaning up one client must preserve other clients’ existing editable drafts and editing rights.
  - With a completion menu open, `<CR>` accepts or dismisses completion and leaves submission for a separate keystroke. Embedding requires a visible managed display pane. Suspend its widget, actions and close keys, and submit only after restoring the pane. If ownership changed, preserve the successor and cancel.
- **`confirm`** requires a title. Preselect Cancel on open and on changes to the wording or preview. Preserve level 1 updates to `title`, `message`, `confirm_label` and `cancel_label`. At level 2, pass `preview` as a `DevonReviewPreview` including `review = { id = "A", name = "Route A", version = "v1" }`. A borrowed file also requires its original `changedtick`. Enable approval only after the name, current preview and choices are visible together and `arm_delay_ms` has elapsed.
  - On drift call `handle:mark_stale(reason?)`. The optional `on_regenerate(handle, token)` supplies a refresh token. Only a current `handle:update({ preview = spec, enabled = true }, token)` may restore approval after validation. `handle:update({ enabled = false, reason = message })` revokes the pending refresh. A positive decision freezes a `DevonReview` for `handle:approved()`, available inside `done(true)` and after closure. Revalidate that target, version and permission in the backend, even if the list now selects another item.
  - `cancel_on` and `bind` act independently. Membership follows the data accepted by `:render()`, even before display. Removing an ID invalidates every request bound to that target, even after immediate recreation. A continuous update to the same ID remains valid. A collapsed descendant cancels only with `cancel_on_hidden = true`. To keep a dialog open across external filtering, use only a backend-driven `cancel_on`. External sources must report each loss synchronously or revoke the request token at the moment of loss if they coalesce notifications.
  - `<CR>` proposes a choice. Observe both membership and token through UI cleanup, focus restoration and the last reentrant query. Revocation, loss of source or owner, changed or pending wording, or unverifiable authorization before delivery requires cancellation. Run no external code between the final decision and the first result event. This event fixes the outcome. Only continuous validity and explicit confirmation yield `confirm() → close(true) → done(true)`. Every other exit yields `cancel() → close(false) → done(false)`. Then unsubscribe external observers once each. Finish delivery and cleanup even on error and propagate the first error. Use `prompt` for phrase confirmation. The backend must revalidate at execution.
- The **`select`** candidate for `v0.2.0` is a keyboard-only console-local float (`j`/`k`/`<CR>`/`<Esc>`/`q`). Skip `disabled` items, invoke `done(item | nil, idx | nil)` once and restore eligible focus.
- **`composer` (Review/Approval Candidate Profile):** Multi-line editor usable as a float or embedded layout pane (retaining native undo), accepting optional display-only `context?: DevonFragment[]`, persisting drafts synchronously via `on_persist(text)` on pane switch or `VimLeavePre` without invoking `done`, and distinguishing `{ status = "submitted", text = text }`, `{ status = "cancelled" }`, and `{ status = "closed" }` on interactive exit.

<a name="feedback-integration"></a>

## 8. Host Integration, Progress, and Capabilities

### REQ-INT-01

- `devon.api_level` is cumulative. `devon.has(feature: string) -> boolean` and `devon.require({ api = n, features = { ... } }) -> boolean, string?` are pure. The latter explains failed checks. Level 1 retains level 0 and lists 14 stable keys in `devon.features.stable` (`render`, `buf`, `guard`, `win`, `layout`, `chrome`, `actions`, `table`, `tree`, `log`, `prompt`, `confirm`, `status`, `health`). Stable features require at least one full API level of deprecation notice before removal. The 2 experimental keys (`testing`, `testing.grid`) may evolve across minors.
- Level 2 retains the 14 stable keys and adds 10 for a total of 24. The additions are `preview.follow`, `confirm.preview`, `tree.update_node`, `tree.columns`, `tree.on_expand`, `kv`, `log.pause`, `layout.toggle_zoom`, `layout.root`, `status.native_progress`. The 2 experimental keys stay separate. Keep the [LuaCATS types](../lua/devon/types.lua) aligned with available methods. For a mixed installation, check the API first and then the exact keys. A missing follow controller permits a custom detail pane. A missing confirmation preview disables the corresponding action.

```lua
local ui = require("devon")
local ok, reason = ui.require({ api = 2, features = { "confirm.preview", "kv" } })
if not ok then
  return nil, reason
end
local doc = ui.kv.format({
  { label = "Latency", value = "85ms", badge = { text = "[est]" } },
}, { width = 28, indent = 2 })
```

- Hosts can call the idempotent `devon.setup(opts?)` to set `border`, `help_key`, `icons`, `highlights`, `zindex_base`, `notify_sink`, `progress_sink` and `on_status_change`. Omitted settings persist. Supplying `icons` or `highlights` replaces that setting. Open/render-time defaults apply in either load order. Standalone clients can override `DevonStyle` per instance without `setup()`.
- Register all 21 semantic `Devon*` highlight groups (hard cap 24 until `v1.0.0`) with `default = true` linked to standard Neovim groups, re-linking automatically in the lazy `ColorScheme` augroup and supporting all three `highlights` customization forms (link string, attribute table, `DevonThemeCtx` function).
- `:checkhealth devon` reports the running version, this revision’s minimum, target lines and fixed samples separately. Pre-release and development builds precede their matching release. Below the minimum, report an error and suggest an upgrade. For `0.11` releases also show the A commit to pin. Warn for unknown builds, non-release builds meeting the minimum and releases above the target lines. Report OK for stable releases on either target line, including `0.12.6` outside the fixed matrix and `0.13.0` inside it. Sample membership alone cannot establish a pass.
- The full report includes zero-dependency and `plugin/` isolation checks, global `'winborder'` and `'clipboard'`, `api_level`, both feature tiers, host configuration and current warnings for missing `cterm*` on explicit RGB, unknown highlight keys, `ambiwidth=double` fallbacks or `"nerd"` width issues. Repeated health and help queries must leave host settings intact.

### REQ-INT-02

- **`notify(text, level?, opts?)`** delegates keyless calls to `notify_sink` or the current `vim.notify`. A keyed call synchronously updates process-wide progress in most-recent-first order. Use distinct keys such as `alpha:build` and `beta:build`. Reusing a full key replaces the current item regardless of `source`. Closing panes, unsubscribing and `close_all()` leave progress intact. Progress ends with the process.
- Deliver host callbacks on the main loop. For each still-current publication, the optional `progress_sink(item)` and `status_items()` receive independent snapshots with the same `updated_at` (monotonic integer milliseconds at publication). Publication order breaks ties. Preserve optional `title`, `source`, `status` and `percent`. Unknown (`nil`), `0` and `100` are distinct while running. Only `done = true` or status `success`, `failed` or `cancel` ends the task.
- Forward current terminal `WARN+` items to the notification sink. Only terminal items expire after `clear_after_ms` (default `3000` ms, `0` removes after delivery). Guard delayed callbacks and expiry by key and generation. Expiry calls neither sink. Emit `User DevonStatus` on mutation and expiry. Space `on_status_change` callbacks at least `100` ms apart.
- A host can opt into one-way native progress with `setup({ progress_sink = "native" })`. A function replaces the adapter and `false` clears the sink. Health reports active native display as `progress_sink: native`. In native output only, missing, empty or reserved `"nvim"` sources become `"devon"`. Unfinished tasks default to `"running"`. A bare `done = true` withdraws the previous display without asserting success. A display cancellation never decides the business outcome. Reuse the private display ID until the task ends. Retry unconfirmed cleanup on the next relevant publication or explicit configuration before creating another display.
- **`status(opts?) -> string`** and **`status_items() -> DevonStatusItem[]`** are pure. The latter returns fresh MRU snapshots (`{}` when idle). `status()` replaces line breaks with spaces and fits the latest text and `(+N)` count to `max_width` display cells (default `48`) without appending `percent`. It returns `""` when idle or width is nonpositive. Return the raw string in a statusline expression. When composing a format string, use `escape_statusline = true` to escape `%` to `%%` once after fitting. Both forms display `50%` literally. The host owns the statusline.

<a name="verification"></a>

## 9. Verification and Quality Gates

### REQ-VER-01

Run all four tiers for every [stage B sample](#core-boundaries) (`0.12.0`, `0.12.7` and `0.13.0`). Use a clean, network-isolated environment for local tests. Test ordinary attached input and resizing (`plain`) on each release and separately attach `ui2` (`vim._core.ui2`) with `cmdheight = 0`.

| Verification tier | Required evidence |
| --- | --- |
| Offline headless | Run all 9 existing suites with added regressions. Check Lua syntax, pure loading, capability queries, formatters and status reads, one lazy highlight and ColorScheme initialization, late `setup()`, two independent views of one buffer, out-of-order `detach(ctx)`, `WinResized` and `VimResized`, prompt textlock safety, Cancel-default confirmation and event order, log limits, statusline `%` and `:checkhealth devon`. |
| Experimental grid snapshots | Report the five original screen groups separately from added `devon.testing.grid()` checks for wide and combining characters, widgets, chrome and restoration. For a `3×3 → 1×1 → 3×3` available area the same cell stays visible, with the original border only at the endpoints. Separate screen failures from helper and resource cleanup failures. |
| Local PTY and SSH | Report all 22 original local PTY cases, 5 compatibility cases and 12 level 2 cases separately. Cover keyboard-only use with `mouse = ""`, same-burst bracketed paste and `<CR>`, completion, `i_<C-c>` and `<Esc>`, collapse and restore, macro recording, reverse search, follow where available, and `yank()` without implicit clipboard queries. Record real SSH sessions, terminal settings and bytes in both directions separately. |
| Host and standalone integration | Run the [unchanged level 1 fixture](../tests/fixture_level1_console.lua) and the [level 2 fixture](../tests/fixture_level2_console.lua) separately in standalone mode and with simulated `azalea.nvim` setup before and after client load. Require 3/3 for each fixture per version. Verify help, theme changes, input during streaming, cleanup retries, both exit orders and independent progress expiry. Require the current complete health report including trailing diagnostics within 2 seconds. Report real clients and host integration separately. |

Test **six layout bands** at `40×12`, `60×20`, `80×24`, `70×55`, `120×40` and both ultrawide sizes (`220×65`, `320×80`). Include 16-color `notermguicolors`, `ambiwidth=double`, `"unicode"` fallback and `"nerd"` alignment. An unchanged 500-row render writes no text. Single-row and highlight-only updates preserve unrelated lines, marks, extmarks and views.

In experimental `testing.with_size()`, a controlled `80×24 → 90×26 → 80×24` round trip emits zero resize events when silent and two complete events otherwise. Restore dimensions after errors and rejected sizes. Restore an automatically clamped `cmdheight` on the original surviving page unless an observed write or a different final value shows intent. A same-value write with events suppressed is indistinguishable from no write. Track Devon’s own resources to catch leaks, repeated work, idle restarts and late delivery.

### REQ-VER-02

For each tier report the revision, environment, exact versions and commands, case counts, results and reasons for gaps. Preserve failures, controls and same-condition reruns. Keep task tracking outside the clean acceptance checkout. Require passing CI on both the pull request and the post-merge push, recording each actual checkout separately. The clean local matrix and post-merge CI must pass on the same final `main` commit. Repeat local qualification if the revision changes. Keep [historical Base UI and stage A results](ROADMAP.md#v010-exit-criteria) separate from B evidence.

<a name="future-acceptance"></a>

## 10. Milestones and Acceptance Criteria

### REQ-NEXT-01 — `v0.2.0` release candidate

The [level 2 candidate](ROADMAP.md#v020) targets `azalea.nvim` and `hoopa-ring.nvim`. Verify all [35 scenarios](../specs/004-v02-preview-telemetry/quickstart.md#cases) against the same candidate through public entry points. Report local, pull request, post-merge and external results separately.

| Capability and trigger | Observable result |
| --- | --- |
| `preview.follow` on first subscription, selection change or pane remount | Read the current selection immediately. Invalidate stale work when the model changes, even before the screen commits. On commit check content, request and attachment generations. Same-ID updates, A → B → A, failed redraws, collapse, deletion and recreation cannot deliver stale content. Show the latest valid selection without another cursor move. Remote scrolling and focus redirection preserve borrowed buffers and target the current view. |
| `confirm.preview` when inputs drift | Reject stale or misdirected replies. Keep Cancel selected until the current display is readable and the delay has elapsed. Check that a list change to B still submits only the approved A to the backend, once. |
| `tree:update_node` and lazy `has_children` expansion | Track `on_expand(id, done)` per node. Late responses cannot reopen collapsed branches or populate replacements. Beyond 40% of usable width, narrow indentation to 1 cell and omit guides. Right-aligned real-text columns remain searchable and copyable, with selection stable across all six layout bands. |
| Native progress when a host explicitly enables the one-way `0.12+` adapter from `progress_sink` to `nvim_echo` | Define display defaults for missing `source` and `status`. Compare omitted and explicit defaults, including `done = true`, without rewriting snapshots. Distinguish unknown, zero and running at 100%, and a cancellation request from a cancelled task. Reuse the native message ID during a task and allocate a new one on restart. Disabled output, display failure or an invalid ID must preserve MRU reads and retention. Avoid duplicate progress on the default statusline and duplicate terminal warnings. |
| `layout:toggle_zoom(name?)` or nested three-pane `root` changes | Reuse single-pane mode without a default zoom key. On restore or portrait reflow use the latest tabpage space and recover focus, selection by ID and viewport. |
| `log:pause()` during input and `log:resume()` | Bound displayed lines, queued bytes and partial lines while paused. Report truncation and unread data on resume. |
| `kv.format` with narrow budgets and both ambiguous-width settings | Return valid UTF-8 without side effects. Keep badge text legible alongside its highlight. |

### REQ-NEXT-02 — Candidates and stable release

| Milestone and entry condition | Observable result |
| --- | --- |
| [Candidate Pool](ROADMAP.md#v020-deliverables) after a named consumer commits in an issue | Verify promoted features offline and in a PTY. Tabs retain pane identity. Multi-select coexists with native multiple cursors and targets stable IDs after sorting and filtering. Sticky headers and sections cannot become data selections. Column lookup and match spans follow actual cell widths and UTF-8 boundaries. Local `select` leaves global UI unchanged. |
| [Review and approval workbench](ROADMAP.md#candidate-profile) after a named consumer commits in an issue | After diff refresh, `decor` and `layout:set_root()` preserve shared code, independent views, folds, diagnostics and user mappings. In both float and pane modes, saving a draft never submits it. Empty submission, cancellation and closure yield distinct outcomes. After saving a session and a full restart, user files return without temporary panes becoming files. |
| [`v1.0.0` contract freeze](ROADMAP.md#v100-exit-criteria) on the then-supported matrix | Replay historical level-1 and level-2 clients, verify additive compatibility and a full API level of deprecation notice, and enforce the 20-module and 24-token caps. Publish reproducible Linux latency baselines, macOS calibration, real SSH byte counts and results for a pinned `azalea.nvim` and at least two independent external clients, each tested standalone and with that host. |
