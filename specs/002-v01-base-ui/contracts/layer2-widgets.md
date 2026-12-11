# Contract: Layer 2 Core Widgets (`table`, `tree`, `log`, `prompt`, `confirm`)

**Feature**: `002-v01-base-ui` | **Target**: `api_level = 1` | **Layering**: `L2 -> L1 -> L0` (zero `L1 -> L2` imports; all constructors synchronous on main loop)

## 1. `devon.table` (`lua/devon/table.lua`)

- **Constructor**: `devon.table.new(opts: DevonTableOpts) -> DevonTable` (implements `DevonWidget`):
  - `opts.columns: DevonColumnSpec[]` (required, non-empty, unique `id`s; `min_width?`, `priority?`, `flex?`, `width?`, `max_width?`, `align?`).
  - `opts.show_header?: boolean` (default `true`; renders column header line in `DevonHeader` bound to no item ID).
  - `opts.bufnr?: integer`, `opts.attachment?: "owned_display" | "lent_display"`, `opts.client?: string`, `opts.icons?: DevonIconsSpec`, `opts.highlights?: table<string, string>`, `opts.padding?: integer`, `opts.on_cursor?: fun(id: string | nil, ctx: DevonCursorCtx)`.
- **Methods**:
  - `:mount(target: DevonPane | integer)` — delegates `DevonPane` to `target:mount(self)` (preflighting buffer/attachment compatibility via `_can_attach` before displacing any existing widget); for raw `winid`, creates/reuses widget-owned scratch buffer (or constructor `bufnr`), claims exclusive writer grant, attaches resize/cursor/close watchers (`buffer` only for buffer-local events; window/resize filtered per `winid`), and restores prior raw-window buffer/view on detach if still current.
  - `:render(rows: DevonRowSpec[])` validates unique `row.id` across all rows before mutation, transitions the dataset to `"ready"`, and publishes it synchronously for `:get(id)`, `_membership(id)`, and `confirm` `bind` listeners. Paints coalesce to `<= 1/tick` when visible, with zero text writes on an unchanged 500-row payload or highlight-only update. Compiles spans in `row base -> cell -> semantic override` precedence.
  - `:update_cell(id: string, col_id: string, cell: DevonCellSpec)` — updates one cell on an existing row in `AcceptedDataset` (errors on unknown `id`/`col_id`); if `state == "ready"`, patches only the affected row preserving unrelated lines, external extmarks, and named marks; if `state ~= "ready"`, updates cached row data WITHOUT dismissing the active state overlay.
  - `:current_id(winid?: integer) -> string | nil` — returns active row ID in `winid` (or current window), `nil` on header, empty doc, or non-ready overlay.
  - `:select_by_id(id: string, winid?: integer) -> boolean` — moves cursor in target/active participating window to row mapped to `id`, restoring valid column.
  - `:get(id: string) -> DevonRowSpec | nil` — returns full un-truncated row specification (including `data`) even when columns are dropped on narrow viewports.
  - `:on(event: "cursor", fn: fun(...)) -> fun()` — registers listener and returns idempotent unsubscribe.
  - `:batch(work: fun())` batches multiple mutations into at most one physical render. Each shared row engine stores one `coalescer = guard.coalesce(paint)` handle, invokes `coalescer.trigger()` on model mutations, and delegates `:batch(work)` to `coalescer.batch(work)`.
  - `:set_state(kind: DevonStateKind, msg?: string | DevonFragment[])` shows a non-destructive real-text semantic overlay bound to no item ID (static `icons.loading` for `"loading"`, zero timers). Capture each window's `ParticipantEntry.saved_ready_view` from the last committed ready projection only when leaving `"ready"`. Preserve it across consecutive non-ready states such as `"loading"` followed by `"error"`. Returning to `"ready"` restores cached rows and each window's original ready row ID and relative scroll offset. The same rules apply to `tree`.
  - `:selection_source() -> DevonSelectionSource` returns one live source. `id_at(row)` and `item_at(row)` track the currently painted rows and reflect a new order as soon as its paint commits, without a layout rebind. An interrupted or throwing paint clears both row maps and their metadata, so both queries return `nil` until a paint commits. The shared engine allows one automatic recovery per input version and attachment, with writer checks when scheduling and at delivery. Propagate any original error unchanged. These rules also apply to `tree`. [Row engine recovery contract](substrate-freeze.md#row-engine)
  - `:attach(ctx)`, `:detach(ctx?)`, `:on_resize(ctx)`, `:destroy()`.
  - For table and tree pane restoration, `_can_attach` verifies compatibility and can report a still-held writer token for reuse from another compatible context. Reattach through the [pane takeover contract](substrate-freeze.md#pane-attachment-and-takeover).
- **Responsive width & chrome (Q3 Option A)**:
  - Computes column allocation over the **narrowest visible participating window's** usable text width (excluding gutters and padding); focus changes trigger 0 text writes; widening/closing the narrowest window restores wider columns.
  - For both `table` and `tree`, zero visible participants (before first mount or after all views hide/close) leave `effective_width` unset. `:render()`, `:update_cell()`, `:toggle()`, `:expand()`, `:collapse()`, and `:set_state()` still validate and update `AcceptedDataset` and notify `confirm` `bind` listeners synchronously on accepted changes. Defer physical painting until a visible participant attaches or shows, then recompute `effective_width` and paint the latest dataset.
  - Both widgets restore `winsaveview()` independently for every visible participating window on committed paint. Coalesce `on_cursor(id | nil, ctx)` after paint and on `WinEnter` / `CursorMoved` for the window that is active and participating at delivery. Set `ctx.winid` to that window and deduplicate by `(active_winid, id)`.
  - Submits `{ { "+" .. hidden_count .. " cols", "DevonDim" } }` via the binding-scoped right-chrome callback when `hidden_count > 0` (and `nil` when `0`), composing cleanly with caller/action hints ahead of `chrome.fit` (visible at `60×20`, governed by L2–L5 on tighter screens).
- **Explicit `v0.1.0` exclusions**: `sticky_header`, multi-select (`toggle_mark`/`marked_ids`/`ids_in_range`/`ctx.ids`), `ctx.col_id`, and cell `match?: integer[]` remain deferred (`v0.2.0` Candidate Pool).

## 2. `devon.tree` (`lua/devon/tree.lua`)

- **Constructor**: `devon.tree.new(opts?: DevonTreeOpts) -> DevonTree` (implements `DevonWidget` over `render._new_row_engine`):
  - `opts.format_node?: fun(node: DevonTreeNode, ctx: { depth: integer, expanded: boolean, marked: boolean, width: integer, icons: table<string, string> }): string | DevonFragment[]`.
  - `opts.indent?: integer` (default width of `icons.indent_guide`), `opts.bufnr?`, `opts.attachment?`, `opts.client?`, `opts.icons?`, `opts.highlights?`, `opts.padding?`, `opts.on_cursor?`.
- **Methods**:
  - `:mount(target: DevonPane | integer)`, `:render(nodes: DevonTreeNode[])`, `:toggle(id?: string)`, `:expand(id?: string)`, `:collapse(id?: string)`, `:current_id(winid?: integer) -> string | nil`, `:select_by_id(id: string, winid?: integer) -> boolean`, `:get(id: string) -> DevonTreeNode | nil`, `:on(event, fn) -> fun()`, `:batch(fn)`, `:set_state(kind, msg?)`, `:selection_source() -> DevonSelectionSource`, `:attach(ctx)`, `:detach(ctx?)`, `:on_resize(ctx)`, `:destroy()`.
- **Tree invariants**:
  - Recursively validates unique `node.id` across ALL nodes (including collapsed subtrees) before mutating model or buffer.
  - Persists `expanded_by_id[id]` across re-renders (`node.expanded` initializes state ONLY on first appearance of `id`, defaulting to `false`).
  - Renders uniform-width twisties (`icons.expanded` / `icons.collapsed` / `icons.leaf`) and `icons.indent_guide` into real searchable buffer text; passes narrowest visible participating window's usable `width` (Q3 Option A) and resolved `icons` into `format_node`.
  - Collapsing an ancestor containing a window's cursor moves that window's cursor safely to the nearest visible ancestor, preserving per-window views independently.
  - Exposes `_membership(id) -> present, visible` (`present = items_by_id[id] ~= nil`, `visible = visible_ids[id] == true`) so `confirm` `bind` distinguishes collapsed vs. deleted nodes (Q1 Option A).
- **Explicit `v0.1.0` exclusions**: `tree:update_node`, right-aligned node `columns`, automatic indent narrowing (`depth * indent > 40%`), lazy `on_expand(id, done)` (`v0.2.0` Committed), and `section = true` / multi-select (`v0.2.0` Candidate Pool).

## 3. `devon.log` (`lua/devon/log.lua`)

- **Constructor**: `devon.log.new(opts?: DevonLogOpts) -> DevonLog` (implements `DevonWidget`):
  - `opts.bufnr?: integer`, `opts.attachment?: "owned_display" | "lent_display"` (refuses `borrowed_readonly`), `opts.max_lines?: integer` (default `2000`), `opts.max_queue_bytes?: integer` (default `262144`), `opts.max_partial_bytes?: integer` (default `16384`), `opts.follow?: boolean` (default `true`), `opts.flush_ms?: integer` (default `50`), `opts.client?: string`, `opts.icons?`, `opts.highlights?`, `opts.padding?`.
- **Methods**:
  - `:append(chunks: string | string[])` drops late appends after `:destroy()`. Its pure-Lua parser strips split ANSI CSI/OSC escapes and intra-line `\r` overwrites, stitches partial lines across chunks, and clamps partial lines at UTF-8 boundaries to `max_partial_bytes`. Each queued complete line costs `#line + 1` bytes including its delimiter. Clamp an oversized line at a UTF-8 codepoint boundary to `max_queue_bytes - 1` payload bytes. With `max_queue_bytes == 1`, the retained line is `""` and costs exactly `1` byte. Evict oldest complete lines to keep the newest within the cap (Q4).
  - Fast-event ingress performs only pure-Lua parsing and bounded queueing, including the very first append before mount. It makes zero buffer/window API calls (including `nvim_create_buf`) and coalesces at most one `vim.schedule` drain. Allocate owned scratch or adopt the pane's buffer on the main loop during the drain or the first main-loop `:bufnr()` / `:mount()`. Arm the one-shot `flush_ms` timer on the main loop.
  - `:clear()` empties the queue, sets `queued_bytes = 0` and `ring_lines = {}`, and clears displayed buffer text in `"ready"`. It resets the streaming parser to `DevonLogState.parser.partial = ""`, `DevonLogState.parser.ansi_mode = "text"`, and `DevonLogState.parser.pending_cr = false`.
  - `:set_follow(enabled: boolean)` — updates tail-follow policy for subsequent flushes.
  - `:set_state(kind: DevonStateKind, msg?: string | DevonFragment[])` — non-destructive overlay keeping incoming streamed output bounded in memory until `:set_state("ready")`.
  - `:mount(target: DevonPane | integer)`, `:bufnr() -> integer`, `:attach(ctx)`, `:detach(ctx?)`, `:on_resize(ctx)`, `:destroy()`.
  - For pane restoration, `_can_attach` verifies compatibility and can report the log's still-held writer token for reuse on the same buffer and mode. [Pane takeover contract](substrate-freeze.md#pane-attachment-and-takeover)
- **Undo & Reader Protection**:
  - Sets `vim.bo[bufnr].undolevels = -1` on `owned_display` buffers strictly before the first write; never mutates `undolevels` on borrowed buffers; relies on `render.apply`'s own writer-grant-guarded undo boundary for `lent_display` writes (never adding an unconditional outer `buf.with_undo_preserved` sync).
  - On flush top-trim of `trimmed` rows: windows with `follow == true` AND `was_at_tail` jump to `(new_count, 0)`; all other windows adjust `lnum = max(1, lnum - trimmed)` and `topline = max(1, topline - trimmed)` via `winsaveview()`/`winrestview()`.
- **Explicit `v0.1.0` exclusions**: `:pause()`/`:resume()` (`v0.2.0` Committed), terminal buffers, and mutable log rewrites.

## 4. `devon.prompt` (`lua/devon/prompt.lua`)

- **Entrypoint**: `devon.prompt(opts: DevonPromptOpts, done: fun(val: string | nil)) -> DevonHandle` (also callable as `devon.prompt.open(...)`):
  - Synchronous on main loop; validates `done` (function) and `opts` before opening.
  - Accepts `DevonStyle` (`title?`, `title_pos?`, `border?`, `padding?`, `width?`, `height?`, `icons?`, `highlights?`, `zindex_base?`), `prompt?`, `default?`, `pane?: DevonPane`, `anchor?`/`owner?`/`owner_win?`, `on_change?`, `debounce_ms?`, `esc_behavior?` (`"cancel"` default | `"normal"`), `join_newlines?` (default `" "`), `client?`.
- **Buffer & Surface Contract**:
  - Creates `owned_editable` scratch buffer (`filetype = "devon_prompt"`, `b:devon_role = "prompt"`, `b:devon_client = opts.client`), `modifiable = true` while open, locked to `modifiable = false` on close/destroy.
  - Floating default size: `{ ratio = 0.5, min = 30, max = 80 }` × `1`, `zindex = 60` (`< 100`, elevated above owner floats if needed).
  - Embedded `opts.pane` (Q2 Option A) acquires `pane:_takeover(make_binding, on_lost) -> lease` and suspends the mounted widget, pane actions, and layout `close_keys` so `n_q` cancels only the prompt. Preflight rejects `borrowed_readonly` / `role = "code"` and hidden or closed panes. `lease:release()` attempts to swap back only while it still owns the live temporary binding.
  - Layout checks the live pane and original widget's writer eligibility before restoring the widget, actions, and view on rollback or release. A competing writer on the same display buffer, a read-only downgrade, or `BufEnter` redirection follows the loss path. `lease:release()` reports `true` after verified restoration or `false` on loss, with the successor preserved and lease resources cleaned up. [Pane takeover contract](substrate-freeze.md#pane-attachment-and-takeover)
  - Lifecycle registration: registers every live `prompt` handle (both floating and embedded) in Layer 0 `guard.register_instance({ client = opts.client, owned_scratch = true, destroy = ... })` and unregisters on settlement so unscoped `close_all()` (even when embedded inside a caller-lent layout) and client-scoped `close_all({ client = ... })` cancel and clean up the prompt cleanly.
  - Renders visible prompt prefix (`opts.prompt` or resolved `icons.prompt`) via inline virtual-text extmark at `(0, 0)` with `right_gravity = false` so buffer text and callbacks stay unpolluted.
  - Seeds `default` before registering `TextChangedI`/`TextChanged`/`TextChangedP`, places cursor at EOL, enters `startinsert!` without firing initial `on_change`.
- **Paste-Safe `<CR>`, Textlock-Safe `on_change` & Exit Contract**:
  - `on_change` and the `"change"` event share coalesced, deduplicated delivery outside textlock (`E565`) with at most one disposable one-shot `debounce_ms` timer.
  - The insert `<CR>` `<expr>` map ignores duplicates. When `pumvisible() ~= 0`, it forwards `<C-y>` (selected) or `<C-e>` (unselected) and keeps the prompt open. Otherwise it enters `commit_requested`, suppresses pending change delivery, and arms one-shot `SafeState` -> `vim.schedule`. The finalizer revalidates the handle, window, buffer, and lease, reads live lines, and joins them with `join_newlines` without trimming whitespace. An embedded commit keeps the captured value pending during `finishing`. A successful release allows submission. Ownership loss during release takes precedence over the accepted commit and selects cancellation in the same finalizer, even if `on_lost()` runs synchronously from release.
  - `i_<C-c>`, `i_<Esc>` (when `esc_behavior == "cancel"`), `n_<Esc>`, `n_q`, `handle:cancel()`, `handle:close()`, cancel-from-`on_change`, owner/lease loss, external `WinClosed`, and `close_all()` settle with `nil` at most once. On external close, eligible focus restoration completes after native close unwinds.
  - Returned `DevonHandle` implements `cancel()`, `close()`, `is_open()`, `on(event, fn) -> unsubscribe`, and `update({ title?, prompt? })`. See [modal handle events](#modal-handle-events) for terminal delivery and `done(val)` order.

## 5. `devon.confirm` (`lua/devon/confirm.lua`)

- **Entrypoint**: `devon.confirm(opts: DevonConfirmOpts, done: fun(confirmed: boolean)) -> DevonConfirmHandle` (synchronous on main loop):
  - Requires `opts.title` (`DevonTitle`) and `done` (function); validates all keys before opening.
  - **Key-presence rejection of `v0.2.0` options**: errors immediately if any of `preview`, `on_regenerate`, or `arm_delay_ms` is present (`rawget(opts, k) ~= nil`, including `false`/`0`), referencing `v0.2.0` (`has("confirm.preview") == false`).
  - Centered Layer 1 float (`role = "confirm"`, `title_pos` default `"center"`, content-measured `"auto"` width clamped `[40, 80]`, `zindex = 70` < `100`).
- **Interaction & Safety Contract**:
  - Preselects `"cancel"` (independent of label text; default labels `"Cancel"` / `"Confirm"`).
  - Buffer-local keys (`nowait = false`): `<Left>`/`h` -> Cancel, `<Right>`/`l` -> Confirm, `<Tab>`/`<S-Tab>` -> toggle, `<CR>` -> submit current selection (`done(true)` ONLY if `"confirm"`, else `done(false)`), `<Esc>`/`q` -> `done(false)`.
  - `cancel_on: DevonCancelToken` and `bind = { widget, id, cancel_on_hidden? }` are independent, OR-triggered sources. Either can settle the handle with `done(false)` exactly once. `:render()` defines membership for `bind` (Q1). Missing items always cancel. Items hidden by a collapsed ancestor cancel only with `cancel_on_hidden = true`. Check `_membership(id)` immediately, on accepted model changes, and right before explicit Confirm.
  - Externally filtered tables that need backend-deletion cancellation pass `cancel_on` alone, without `bind`, and fire the token on backend deletion. Filtering the backend item out of the widget dataset leaves the dialog open.
  - Settle once and unsubscribe cancellation, model, and lifecycle hooks before closing the float. Restore eligible `(tabpage, winid)` focus, then emit the terminal handle events before `done(confirmed)`. Background closure leaves focus with the active window. Authoritative validation runs in the backend at execution time.
  - Returned `DevonConfirmHandle` exposes `cancel()`, `close()`, `is_open()`, `on(event, fn) -> unsubscribe`, and presentation-only `update({ title?, message?, confirm_label?, cancel_label? })` (rejecting `v0.2.0` keys `preview`/`enabled`/`reason` and resetting choice to `"cancel"` when wording changes; `mark_stale` omitted at runtime in `v0.1.0`).

<a name="modal-handle-events"></a>

## 6. Modal Handle Events

| Handle | Event | Listener arguments |
| --- | --- | --- |
| `DevonHandle` (prompt) | `"change"` | `val: string` |
| `DevonHandle` (prompt) | `"submit"` | `val: string` |
| `DevonHandle` (prompt) | `"cancel"` | None |
| `DevonHandle` (prompt) | `"close"` | `val: string \| nil` |
| `DevonConfirmHandle` (confirm) | `"select"` | `choice: "cancel" \| "confirm"` |
| `DevonConfirmHandle` (confirm) | `"confirm"` | None |
| `DevonConfirmHandle` (confirm) | `"cancel"` | None |
| `DevonConfirmHandle` (confirm) | `"close"` | `confirmed: boolean` |

`:on(event, fn)` raises a validation error for unknown event names. The returned `unsubscribe()` is idempotent and safe to call during emission. Confirm emits `"select"` on a choice change. Both handles settle, lock the buffer, finish teardown, and restore eligible focus before emitting terminal events synchronously in registration order for each event. The outcome event (`"submit"`, `"confirm"`, or `"cancel"`) precedes `"close"`, which is immediately followed by `done(...)` once. Embedded release loss after an accepted commit delivers `"cancel"()` → `"close"(nil)` → `done(nil)` exactly once, with zero `"submit"` events.

Invoke each terminal listener in its own `pcall`, following `CancelToken:cancel()` (`lua/devon/guard.lua:108`). Record the first listener error and continue through the remaining outcome and `"close"` listeners. Then call `done(...)` once under `pcall`. After all callbacks have run, re-raise the first listener error unchanged, or propagate the `done(...)` error unchanged if all listeners succeeded.
