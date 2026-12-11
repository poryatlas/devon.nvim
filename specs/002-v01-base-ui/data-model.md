# Data Model & Internal State Machines: v0.1.0 Base UI (`api_level = 1`)

**Feature**: `002-v01-base-ui` | **Date**: 2026-12-10 | **Spec**: [spec.md](spec.md)

This model extends the frozen `v0.0.x` substrate entities in [001-v0-substrate-spike/data-model.md](../001-v0-substrate-spike/data-model.md) to cover all **18 committed `v0.1.0` core public modules**, Layer 2 interactive widgets, Layer 3 status/health APIs, and clarified `Session 2026-12-10` Q1–Q5 contracts.

## 1. Complete `v0.1.0` Module Inventory & Downward Layering DAG

Strictly acyclic dependencies: **`L3 -> L0`**, **`L2 -> L1 -> L0`** (zero `L1 -> L2`, zero `L0 -> L1/L2`, zero top-level `plugin/`).

| Layer | Committed Core Modules (`18` / `<= 20` cap) | Auxiliary / Non-Core Files | Owned State |
| --- | --- | --- | --- |
| **Layer 3** | `init.lua`, `status.lua`, `health.lua` (3) | `testing.lua` (`experimental`), `types.lua` (type-only) | `Entrypoint`, MRU `StatusStore`, health diagnostics reader |
| **Layer 2** | `table.lua`, `tree.lua`, `log.lua`, `prompt.lua`, `confirm.lua` (5) | — | Row/tree adapters over `render._new_row_engine`, `DevonLogState`, `DevonPromptState`, `DevonConfirmState` |
| **Layer 1** | `win.lua`, `layout.lua`, `chrome.lua`, `actions.lua` (4) | — | `WindowHandle` (with external-close modal focus eligibility), `Layout` / `DevonPaneState` (with `PaneTakeoverLease` & right-chrome contribution), `Chrome`, `ActionSlot` |
| **Layer 0** | `theme.lua`, `style.lua`, `text.lua`, `render.lua`, `buf.lua`, `guard.lua` (6) | — | 21 `Devon*` tokens + 14 icon slots, `DevonStyle`/`DevonSize`, pure text formatters, `RenderCache` + private `RowEngine`, `BufferOwnership`, `Guard`/`CancelToken`/`LifecycleRegistry` |

### Entrypoint (`lua/devon/init.lua`)

| Field | Type / Invariant |
| --- | --- |
| `Entrypoint.api_level` | Cumulative monotonic integer, set to `1` in `v0.1.0` |
| `Entrypoint.features.stable` | Capability map with exactly **14** enabled keys at level 1: `render`, `buf`, `guard`, `win`, `layout`, `chrome`, `actions`, `table`, `tree`, `log`, `prompt`, `confirm`, `status`, `health` |
| `Entrypoint.features.experimental` | Capability map with exactly **2** enabled keys: `testing`, `testing.grid`. Experimental keys stay outside the stable tier |
| `Entrypoint.setup_opts` | Single shared `DevonSetupOpts` table, initially empty. `setup()` updates it in place, validating supplied sink/callback types and replacing supplied `highlights` or `icons`. Façades resolve defaults from the same table at open, render, or notify time |

The **18** committed public core modules in `v0.1.0` plus `preview.lua` in `v0.2.0` total **19** (`<= 20` at `v1.0.0`). The catalog has **21** canonical `Devon*` highlight tokens (`<= 24` cap) and **14** icon slots (`<= 20` cap).

## 2. Shared Row/Column Engine (`render._new_row_engine` -> `table.lua` & `tree.lua`)

### Accepted Dataset and Committed Projection

`:render()` validates all IDs atomically and publishes `AcceptedDataset` synchronously. `:get(id)` and `_membership(id)` read it immediately, and `_on_model_change` notifies `confirm` `bind` listeners even inside a batch. `:update_cell()`, `:toggle()`, `:expand()`, `:collapse()`, and `:set_state()` also validate and update the dataset and synchronously notify listeners on accepted changes, even when no participant is visible.

Each row engine stores one `coalescer = guard.coalesce(paint)` handle, invokes `coalescer.trigger()` on model mutations, and delegates `:batch(work)` to `coalescer.batch(work)`.

| Field | Type / Invariant |
| --- | --- |
| `AcceptedDataset.ordered_inputs` | Caller-ordered `DevonRowSpec[] \| DevonTreeNode[]` validated for unique IDs before any mutation |
| `AcceptedDataset.items_by_id` | `table<string, DevonRowSpec \| DevonTreeNode>`, authoritative for lookup and membership |
| `AcceptedDataset.parent_by_id` | Tree-only map from child ID to parent ID |
| `AcceptedDataset.expanded_by_id` | Tree-only expansion map persisted by stable ID |
| `DevonTreeNode.expanded` | Optional boolean, default `false`. Seeds expansion on the first appearance of an ID |
| `AcceptedDataset.visible_ids` | `table<string, boolean>` for logical visibility. Includes every accepted table row and every tree node whose ancestors are expanded |
| `AcceptedDataset.state_kind` | `"ready" \| "loading" \| "empty" \| "error"` |
| `AcceptedDataset.state_msg` | Optional `string \| DevonFragment[]` for a non-ready overlay |
| `CommittedProjection.row_to_id` | `table<integer, string>` keyed by 1-based painted row, with no entry for headers, overlays, or the empty buffer line |
| `CommittedProjection.id_to_row` | `table<string, integer>` mapping IDs to 1-based painted rows |
| `CommittedProjection.row_meta` | `table<integer, any>` holding the painted row's `item.data` when supplied, otherwise the row/node payload |
| `CommittedProjection.hidden_cols` | Integer count of columns dropped in the painted table, for the right chrome's `+N cols` |
| `CommittedProjection.live_selection` | One stable `DevonSelectionSource` per widget. Its `id_at(row)` and `item_at(row)` read the current committed row maps and metadata |
| `RowEngine.input_version` | Monotonic version of accepted paint inputs, advanced by actual changes to data, expansion, state, or effective rendering inputs such as usable width |
| `RowEngine.attachment_generation` | Monotonic generation of the effective attachment, advanced on actual binding or participation changes, including detach and reattach |
| `RowEngine.recovery_for` | Optional `(input_version, attachment_generation)` pair whose one automatic recovery attempt has already been scheduled |

Until the coalesced paint drains, screen-row queries and pane actions continue to resolve the lines currently painted. After a successful paint (`committed == true`), publish the new maps and metadata together so the same selection source reflects the new order immediately, without a layout rebind. If `committed == false` or `render._apply_internal` throws, including after partial writes, clear `row_to_id`, `id_to_row`, and `row_meta`. Both selection queries return `nil` until a paint commits.

Capture the input version, attachment generation, and writer token for the attempt. On the first failure for the current pair, if the exact writer token is still live, set `recovery_for` before scheduling one recovery through the coalescer. At delivery, require the same pair and live writer token and an eligible visible participant. A stale recovery leaves the current projection alone. If recovery fails, keep the maps empty and leave `recovery_for` consumed for that pair. Propagate each thrown paint's original error unchanged after invalidation and any eligible scheduling. Actual input or attachment changes support a fresh paint. Focus changes, unchanged resize notifications, and requeueing the same inputs leave the recovery allowance consumed.

### Multi-Window Participation, Width Resolution (Q3) & View Preservation

| Field | Type / Invariant |
| --- | --- |
| `ParticipantEntry.key` | Attachment-context identity for a pane or synthetic handle for raw `:mount(winid)` |
| `ParticipantEntry.kind` | `"pane" \| "raw"` |
| `ParticipantEntry.bufnr` | Integer widget buffer shared by all participants |
| `ParticipantEntry.winid` | Optional integer, absent for a hidden pane |
| `ParticipantEntry.set_right_chrome` | Optional binding-scoped callback `fun(fragments: DevonFragment[] \| nil)` |
| `ParticipantEntry.saved_ready_view` | Optional per-window cursor ID and view snapshot from the last committed ready projection, captured when leaving `"ready"` |
| `ParticipantEntry.prev_raw_buf` | Optional prior buffer for a raw-window mount |
| `ParticipantEntry.prev_raw_view` | Optional prior window view for a raw-window mount |
| `ParticipantEntry.cursor_autocmd` | Optional cursor/focus watcher scoped to the attachment |
| `ParticipantEntry.resize_autocmd` | Optional resize watcher scoped to the attachment |
| `ParticipantEntry.close_autocmd` | Optional close watcher scoped to the attachment |
| `ParticipantEntry.disposed` | Boolean that makes re-disposal a no-op |
| `RowEngine.effective_width` | Minimum usable display-cell width across visible participants, or `nil` when none are visible |
| `RowEngine.writer_token` | Exclusive writer grant for the widget's bound buffer and mode, shared across its compatible contexts and compared by identity with the live `buf.record` token |
| `DevonCursorCtx.winid` | Integer ID of the currently active participating window at delivery |
| `DevonCursorCtx.bufnr` | Integer widget buffer displayed in that window |
| `DevonCursorCtx.item` | Committed `item_at(row)` payload or `nil` when no item is selected |

- **Shared buffer & writer grant**. All participants for one widget instance share one bound `bufnr` and one exclusive `buf.attach(bufnr, mode, { ns = widget_ns })` writer token. The shared writer grant is released only when the last active participant detaches. Stale disposers from prior contexts are idempotent. While another compatible context keeps the grant live, `_can_attach` can return that token for [pane restoration](contracts/substrate-freeze.md#pane-attachment-and-takeover).
- **Usable width calculation (Q3 Option A)**:
  - Collect every visible participant whose `winid` is valid and whose current buffer equals the widget's `bufnr`.
  - Compute each window's live text width: `math.max(1, nvim_win_get_width(w) - textoff - 2 * effective_padding)` (clamping `effective_padding` to `0` on tiny windows so the required primary column gets at least `1` cell).
  - With zero visible participants, before first mount or after all views hide/close, leave `effective_width` unset and defer physical painting. When a visible participant attaches or shows, recompute the width and paint the latest accepted dataset, even when the width equals its previous visible value.
  - While participants are visible, `WinResized`, `VimResized`, `on_resize`, and participant closure recompute `effective_width` and schedule a coalesced render only if the width or layout changed. Focus changes perform **0** text writes.
- **Per-window `winsaveview()` restore**:
  - Before replacing a committed ready projection, save `{ view = winsaveview(), anchor_id = row_to_id[view.lnum], rel_offset = view.lnum - view.topline }` per visible participant.
  - Capture each participant's `saved_ready_view` from the last committed ready projection only on a transition from `"ready"` to a non-ready state, before rendering the ID-less overlay. Preserve that snapshot across consecutive non-ready states until a ready paint commits.
  - On a committed ready paint, use `saved_ready_view` when returning from an overlay. Independently map each visible participant's `anchor_id` into the new `id_to_row` (for `tree`, fall back to the nearest visible ancestor if collapsed, then the nearest surviving ordinal row), preserve `rel_offset`, clamp `col` to a valid UTF-8 byte boundary, and restore via `nvim_win_call`.
  - After a committed paint and on `WinEnter` / `CursorMoved`, coalesce `on_cursor(id | nil, ctx: DevonCursorCtx)` for the window that is active and participating at delivery. Deduplicate by `(active_winid, id)`. Moving focus between participating windows can emit even when the ID is unchanged.
- **Non-destructive `:set_state()` rules**:
  - `table:update_cell(id, col_id, cell)` while `state_kind ~= "ready"` updates `AcceptedDataset` in place WITHOUT clearing the active overlay.
  - `:set_state("ready")` or a full `:render(...)` transitions back to `"ready"` and restores rows and each participant's saved ready cursor ID and `rel_offset` on commit.

## 3. Multi-Bounded Strip-Only `log` (`lua/devon/log.lua`)

### Entity Fields (`DevonLogState`)

| Field | Type / Default | Invariant |
| --- | --- | --- |
| `DevonLogState.bufnr` | `integer?` | A log without a supplied buffer can allocate its scratch buffer or adopt a pane buffer only on the main loop during the scheduled drain or the first `:bufnr()` / `:mount()` |
| `DevonLogState.attachment` | `"owned_display" \| "lent_display"` | Refuses `borrowed_readonly`. Sets `undolevels = -1` on `owned_display` before the first write. Uses `render.apply`'s writer-grant-guarded undo boundary on `lent_display` |
| `DevonLogState.max_lines` | `integer` (default `2000`, `>= 1`) | Displayed buffer lines never exceed `max_lines` after flush |
| `DevonLogState.max_queue_bytes` | `integer` (default `262144`, `>= 1`) | Overflow evicts oldest complete lines to keep newest (Q4). Clamp an oversized line at a UTF-8 codepoint boundary to `max_queue_bytes - 1` payload bytes. A cap of `1` retains an empty payload costing `1` byte |
| `DevonLogState.queued_bytes` | `integer` (initially `0`) | Sum of `#line + 1` for every queued complete line, including its delimiter byte. Keep it within `0..max_queue_bytes` synchronously in pure Lua, accounting for evictions, drains, and clears |
| `DevonLogState.max_partial_bytes` | `integer` (default `16384`, `>= 1`) | Unterminated partial-line buffer clamped at UTF-8 codepoint boundary |
| `DevonLogState.flush_ms` | `integer` (default `50`, `>= 0`) | One-shot `vim.uv` timer armed on the main loop only when the queue is non-empty. `0` uses `vim.schedule`. `:destroy()` stops and closes the timer |
| `DevonLogState.follow` | `boolean` (default `true`) | Auto-scrolls only windows whose cursor sat at the tail before flush |
| `DevonLogState.parser` | Streaming parser state | Strips split ANSI CSI/OSC sequences and intra-line `\r` overwrites across chunk boundaries |
| `DevonLogState.parser.partial` | `string` | Unterminated line within `max_partial_bytes` |
| `DevonLogState.parser.ansi_mode` | `"text" \| "esc" \| "csi" \| "osc" \| "osc_esc"` | Carries escape parsing across chunks |
| `DevonLogState.parser.pending_cr` | `boolean` | Tracks a pending carriage return across chunk boundaries |
| `DevonLogState.state_kind` | `"ready" \| "loading" \| "empty" \| "error"` (default `"ready"`) | Non-ready states preserve the overlay while incoming lines accumulate within the caps. Returning to `"ready"` flushes and displays the bounded buffered lines |
| `DevonLogState.ring_lines` | `string[]` (capped at `max_lines`) | Retains bounded log lines while a non-ready `:set_state` overlay is displayed |
| `DevonLogState.destroyed` | `boolean` | Late `:append()` calls (including scheduled fast-event callbacks) drop silently |

Log pane restoration follows the same [writer-grant checks](contracts/substrate-freeze.md#pane-attachment-and-takeover) as table and tree. Its `_can_attach` reports a compatible grant only when the log still holds that live token for the target buffer and mode.

`log:clear()` empties the queue and sets `queued_bytes = 0` and `ring_lines = {}`. Reset `DevonLogState.parser.partial = ""`, `DevonLogState.parser.ansi_mode = "text"`, and `DevonLogState.parser.pending_cr = false` in every state. In `"ready"`, also clear displayed buffer text.

### Flush & Reader-Protection Transition

```text
:append(chunks) ──► (if destroyed -> drop)
   │
   ▼  pure-Lua ingress (safe inside vim.in_fast_event(), 0 Neovim API calls):
      parse chunks (strip ANSI CSI/OSC + \r overwrite; stitch partial; clamp max_partial_bytes)
      clamp oversized complete-line payloads to max_queue_bytes - 1 at UTF-8 boundaries
      enqueue complete lines at #line + 1 bytes each (Q4: evict oldest to stay within max_queue_bytes)
   │
   ▼  [vim.in_fast_event?]──► coalesce at most one vim.schedule drain
      [main loop]──────────► drain (allocate/adopt the buffer if needed and arm the one-shot flush)
   │
   ▼  on flush (main loop):
      1. If state_kind ~= "ready": merge into ring_lines (top-trimmed to max_lines); do not disturb overlay
      2. If state_kind == "ready":
         a. Snapshot winsaveview() + was_at_tail for every window in vim.fn.win_findbuf(bufnr)
         b. On owned_display: ensure undolevels = -1 before first write (lent_display uses render.apply's guarded undo boundary)
         c. Append flushed lines + top-trim oldest `trimmed` rows to enforce max_lines
         d. Per window:
            - if self.follow and was_at_tail -> move cursor to (new_count, 0)
            - else -> restore view with lnum = max(1, lnum - trimmed), topline = max(1, topline - trimmed)
```

## 4. Paste-Safe `prompt` & Embedded `PaneTakeoverLease` (`prompt.lua` + `layout.lua`)

### Prompt State Machine (`DevonPromptState`)

```text
                   open (owned_editable devon_prompt; modifiable=true; default seeded; startinsert!)
                    │  │
        [<CR> with  │  │ [TextChangedI/TextChanged/TextChangedP]
         pumvisible]│  │  ──► coalesced/debounced outside-textlock check -> dedup -> on_change(val) and "change"
          (C-y/C-e) │  │
                    │  ├──[Cancel: i_<C-c> | i_<Esc>(cancel) | n_<Esc> | n_q | cancel() | close() | on_change cancel | owner/lease lost]
                    │  │       │
        [<CR> with  │  │       ▼
         !pumvisible]  │   finishing (cancel pending timers/on_change; lock modifiable=false;
                    ▼  │              close float or lease:release(); restore eligible focus & mode)
            commit_requested   │
            (duplicate <CR>    ▼
             ignored; insert  closed ──► emit "cancel", then "close"(nil) ──► done(nil) once
             context intact;
             arm SafeState -> vim.schedule)
                    │
         [Cancel /  ├──► finishing ──► closed ──► emit "cancel", then "close"(nil) ──► done(nil) once
          lease lost]
                    │
         [SafeState + vim.schedule drained; revalidate gen/win/buf/lease]
                    ▼
               read live buffer lines -> table.concat(lines, join_newlines or " ") (no whitespace trim)
                    │
                    ▼
                finishing (suppress on_change; lock modifiable=false; close float or lease:release())
                    │
                    ├── lease lost ──► restore eligible focus & mode ──► closed
                    │                    └──► emit "cancel"(), then "close"(nil) ──► done(nil) once
                    │
                    └── float closed or lease restored ──► restore eligible focus & mode ──► closed
                                                           └──► emit "submit"(value), then "close"(value) ──► done(value) once
```

| Field | Type / Invariant |
| --- | --- |
| `DevonHandle.on` | Prompt subscription `:on(event, fn) -> unsubscribe()`. Accepts `"change"` and `"submit"` with `val: string`, `"cancel"` with no arguments, and `"close"` with `val: string \| nil`. Unknown events raise a validation error. Unsubscribe is idempotent and safe during emission |
| `DevonPromptOpts.join_newlines` | Optional string, default `" "`. Joins live lines without trimming whitespace or dropping blank lines |
| `DevonPromptOpts.client` | Optional string used for `b:devon_client` and client-scoped lifecycle registration |
| `LifecycleEntry.client` | Optional string copied from `opts.client` for the prompt's `close_all({ client = ... })` selection |
| `LifecycleEntry.owned_scratch` | Boolean. A live float or embedded prompt registers `true`, including in a caller-lent layout |
| `LifecycleEntry.destroy` | `fun()` that cancels and disposes the registered prompt once |

While `finishing` an embedded commit, the captured value remains provisional until `lease:release()` returns `true`. Loss reported during release takes precedence and selects cancellation within the same finalizer. It emits zero `"submit"` events. Explicit cancellation still completes with `nil` after any successful restoration.

After handle settlement, buffer lock, teardown, and eligible focus restoration, emit the outcome event (`"submit"` or `"cancel"`) and then `"close"` synchronously in registration order. Invoke each terminal listener in its own `pcall` as in `CancelToken:cancel()` (`lua/devon/guard.lua:108`), saving the first error and continuing delivery. Run `done(...)` once under `pcall` after all listeners. Then re-raise the first listener error unchanged, or the `done(...)` error unchanged if all listeners succeeded.

### Embedded Pane Takeover Lease (`layout.lua`, Q2 Option A)

| Field | Type / Invariant |
| --- | --- |
| `Layout.state` | Lifecycle state (`"closed" \| "opening" \| "open" \| "closing" \| "disposing" \| "destroyed"`). Only `"open"` permits takeover |
| `DevonPaneState.winid` | Optional integer. Takeover needs a live visible window |
| `DevonPaneState.attachment` | Effective `DevonAttachmentMode`. Takeover requires `"owned_display"` or `"lent_display"` and effective role other than `"code"` |
| `DevonPaneState.bufnr` | Integer for the pane's current effective buffer binding |
| `DevonPaneState.widget` | Optional mounted `DevonWidget` |
| `DevonPaneState.lease` | Optional active `PaneTakeoverLease`. Preflight requires it to be absent |
| `DevonPaneState.suspended_widget` | Optional original `DevonWidget`, retained during takeover and after live binding loss so `layout:destroy()` can dispose it once |
| `PaneTakeoverLease.lease_id` | Unique token for this takeover |
| `PaneTakeoverLease.orig_bufnr` | Original buffer number |
| `PaneTakeoverLease.orig_attachment` | Original display attachment (`"owned_display" \| "lent_display"`) |
| `PaneTakeoverLease.orig_widget` | Original mounted widget, if present |
| `PaneTakeoverLease.orig_view` | Saved `winsaveview()` snapshot |
| `PaneTakeoverLease.orig_focus` | Captured focus origin (`tabpage`, `winid`) |
| `PaneTakeoverLease.temp_bufnr` | Temporary buffer number with `"owned_editable"` attachment |
| `PaneTakeoverLease.released` | Boolean, initially `false`, set when the lease is released or invalidated |
| `PaneTakeoverLease.release_result` | Optional boolean. Pending until restoration or loss is recorded. `true` means the original binding was restored. `false` means ownership was lost |

- **`PaneTakeoverLease`** (`pane:_takeover(make_binding, on_lost) -> lease`):
  - **Preflight (atomic, before `make_binding`)**: requires `layout.state == "open"`, pane visible (`valid_win(pane.winid)`), effective `role ~= "code"`, `pane.attachment` in `{"owned_display", "lent_display"}`, and no active takeover lease on the pane.
  - **Active lease invariants**:
    - Disposes prior per-binding widget/actions cleanly while retaining `orig_widget` on `pane.suspended_widget` (so `layout:destroy()` still destroys `orig_widget` once if the layout is destroyed mid-prompt).
    - Suppresses ordinary widget attach AND the entire combined `pane.actions` + layout `close_keys` attachment while the lease is active (so `n_q` cancels only the prompt).
    - `prompt` registers its live handle (both float AND embedded) in Layer 0 `guard.register_instance({ client = opts.client, owned_scratch = true, destroy = ... })` and unregisters on settlement so unscoped `close_all()` (even inside a caller-lent layout) and client-scoped `close_all({ client = ... })` cancel and dispose it cleanly.
  - **Swap and restoration**
    - Swap in `temp_bufnr` via `Win:set_buf` and revalidate the lease, live window, and actual temporary binding after autocmds. On `lease:release()`, attempt `Win:set_buf(orig_bufnr, { attachment = orig_attachment })` only after verifying `pane.lease == lease`, a live visible window, and `nvim_win_get_buf(winid) == temp_bufnr`.
    - After a failed initial `Win:set_buf` (including `false` or an error) and after the release swap-back, verify `pane.lease == lease`, a live visible pane window, `nvim_win_get_buf(winid) == orig_bufnr`, effective `role ~= "code"`, and `pane.attachment == orig_attachment` with `orig_attachment` in `{"owned_display", "lent_display"}`. If `orig_widget` exists, also verify its ability to claim or reuse the exclusive writer grant under the [layout contract](contracts/substrate-freeze.md#pane-attachment-and-takeover). A competing token invalidates restoration even when the other checks pass.
    - With a verified original binding and successful widget reattachment, restore actions (including `close_keys`) and `orig_view` once. Clear the lease and dispose `temp_bufnr` before reporting an initial swap refusal or completing release with `true`.
    - When restoration loses ownership, preserve the successor binding, writer token, actions, and view. Retain `orig_widget` on `pane.suspended_widget` for `layout:destroy()`, leaving it detached from the pane. Clear this lease and dispose its temporary resources. Record `false` and invoke `on_lost()` once after cleanup.
  - **Loss after successful takeover**
    - Layout close, hide, or orientation switch hiding the pane outside the swap marks the lease lost and preserves `orig_bufnr`/`orig_attachment`/`orig_widget` configuration for future reopen.
    - External buffer redirect or caller replacement after takeover marks the lease lost and leaves the successor untouched. The original widget stays reachable via `pane.suspended_widget`. Both paths record `false`, clear the lease, dispose its temporary resources, and invoke `on_lost()` once.

## 5. Cancel-Default `confirm` (`confirm.lua` + `win.lua`)

### Entity Fields (`DevonConfirmState`)

| Field | Type / Invariant |
| --- | --- |
| `DevonConfirmState.choice` | `"cancel" \| "confirm"`, initially `"cancel"` and reset to `"cancel"` when `update(patch)` changes title, message, or labels |
| `DevonConfirmState.settled` | Boolean guarding single-delivery completion |
| `DevonConfirmState.win` | Centered `DevonWin` float with `role = "confirm"`, `zindex = 70`, and clamped auto width `[40, 80]` |
| `DevonConfirmState.unsubs` | `fun()[]` for `cancel_on`, `bind`, and lifecycle hooks. Unsubscribe those hooks on settlement before terminal handle events |
| `DevonConfirmHandle.on` | Confirm subscription `:on(event, fn) -> unsubscribe()`. Accepts `"select"` with `choice: "cancel" \| "confirm"`, `"confirm"` and `"cancel"` with no arguments, and `"close"` with `confirmed: boolean`. Unknown events raise a validation error. Unsubscribe is idempotent and safe during emission |
| `DevonConfirmOpts.bind.widget` | Required when `bind` is present. Widget exposing `_membership` and `_on_model_change`, as provided by `table` and `tree` |
| `DevonConfirmOpts.bind.id` | Required stable string ID of the bound item |
| `DevonConfirmOpts.bind.cancel_on_hidden` | Optional boolean, default `false`. Enables cancellation for present but logically hidden items. A missing item always cancels |
| `WindowHandle.origin` | Optional focus origin captured on open and cleared on close. Snapshot it before an external close clears it |
| `WindowHandle.origin.tabpage` | Integer originating tabpage ID, revalidated before focus restoration |
| `WindowHandle.origin.winid` | Integer originating window ID, revalidated in that tabpage before focus restoration |

- **Binding evaluation (Q1 Option A)**:
  - `local present, visible = widget:_membership(id)`
  - If `not present` -> `finish(false)` unconditionally.
  - If `present and not visible` and `bind.cancel_on_hidden == true` -> `finish(false)`.
  - Re-checked immediately upon subscription, on every `_on_model_change` event (including while renders are batched), and right before explicit Confirm executes `finish(true)`.
  - `cancel_on` and `bind` are independent cancellation sources. Either settles the handle with `done(false)` once. Externally filtered tables use only a backend-driven `cancel_on` token when cancellation should track backend deletion.
- **External close focus preservation (`win.lua`)**:
  - Inside `win.lua`'s external `WinClosed` handler, capture `should_restore = (api.nvim_get_current_win() == winid)` and `origin = self.origin` BEFORE `finish_close(self)` clears `self.origin`; finish eligible focus restoration AFTER native close unwinds (verifying no intervening handler redirected focus and both `(origin.tabpage, origin.winid)` remain valid) and **BEFORE** invoking `on_close()` / `done()` — guaranteeing a chained modal/prompt opened inside `done()` keeps focus while background closure never steals focus.
- **Handle events**. Emit `"select"` when the choice changes. After handle settlement, buffer lock, teardown, and eligible focus restoration, synchronously emit `"confirm"` or `"cancel"`, then `"close"(confirmed)`, in registration order immediately before `done(confirmed)`. Apply the shared [per-listener `pcall` and deferred error rules](contracts/layer2-widgets.md#modal-handle-events).

## 6. MRU Progress Store & Pure Status Projections (`status.lua`)

### Entity Fields (`StatusStore`)

| Field | Type / Invariant |
| --- | --- |
| `StatusStore.order` | `string[]` of MRU-ordered keys, most recently updated at index `1` |
| `StatusStore.entries` | Table of current entries keyed by status key |
| `StatusStore.entries[key].item` | Normalized `DevonStatusItem` owned by the store |
| `StatusStore.entries[key].generation` | Integer assigned from `StatusStore.next_generation` on every keyed update |
| `StatusStore.entries[key].expiry_timer` | Optional one-shot `uv_timer_t`, managed on the main loop for that entry's generation |
| `StatusStore.next_generation` | Store-wide monotonic `integer`, initially `0`, incremented for each keyed update. Removal and expiry preserve the counter, so a recreated key receives a strictly greater generation |
| `StatusStore.throttle` | Store-level trailing one-shot throttle for `on_status_change`, closed when idle |
| `StatusStore.throttle.last_emit_ms` | Integer monotonic time of the last emission in milliseconds |
| `StatusStore.throttle.timer` | Optional one-shot `uv_timer_t`, managed on the main loop |
| `StatusStore.throttle.pending` | Boolean indicating an undelivered store change |

- Keyless `notify` leaves the store untouched. Keyed `notify` normalizes and commits the item, assigns its generation, moves it to MRU head, and captures a fresh snapshot synchronously in pure Lua, preserving call order even in a fast event.
- All host delivery runs on the main loop. If `vim.in_fast_event()`, enqueue it with `vim.schedule`, including keyless `notify_sink` / dynamic `vim.notify`, keyed `WARN+` terminal forwarding, `progress_sink(item)`, throttled `on_status_change`, `User DevonStatus`, and timer arming and cleanup. Expiry and throttle timer callbacks enter the main loop through `vim.schedule_wrap` or `guard.schedule`.
- Check the captured `(key, generation)` at keyed delivery, after re-entrant host calls before continuing keyed work, and at immediate or delayed expiry. Close superseded timer handles on the main loop without touching a replacement entry's timer. When the generation is still current, forward terminal `WARN+` items, and deliver the fresh snapshot to `progress_sink` inside `pcall` (Q5).
- Terminal expiry removes only the matching generation, including `clear_after_ms == 0` after sink delivery. A removed or recreated key invalidates all older scheduled callbacks. Store change notifications carry no stale item: on mutation or expiry emit `User DevonStatus` and throttle `on_status_change` to `<= 1` per `100` ms. Expiry invokes neither sink.
- `status(opts?)` and `status_items()` read `order` / `entries` without mutations, autocmds, timers, or redraws. The [status formatting contract](contracts/layer3-host-and-docs.md#status-api) defines the display-cell budget before statusline escaping.
