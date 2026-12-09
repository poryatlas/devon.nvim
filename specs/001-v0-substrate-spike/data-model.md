# Data Model & Internal State Machines: v0.0.x Substrate Spike

**Feature**: `001-v0-substrate-spike` | **Date**: 2026-12-07 | **Spec**: [spec.md](spec.md)

## 1. Module State Ownership (Strict Downward Layering: `L3 -> L0`, `L1 -> L0`)

| Entity / Scope | Layer / Owner | Stored State | Teardown / Reset |
| --- | --- | --- | --- |
| `Entrypoint` (process-wide) | L3 `init.lua` | `api_level = 0`, `features = { stable = {}, experimental = { ... } }`, merged `setup_opts` | Delegates `close_all(opts?)` to L0 `guard.close_all(opts?)` |
| `LifecycleRegistry` / `LifecycleEntry` (process-wide) | L0 `guard.lua` | `instances[id] = { id, client?, owned_scratch: boolean, destroy: fun() }` (retains both open and reversibly closed instances until destroyed) | `guard.unregister_instance(id)` on destroy; `guard.close_all(opts?)` disposes matching open OR closed instances |
| `Theme` / `ThemeToken` (process-wide lazy) | L0 `theme.lua` | `initialized: boolean`, `tokens[name] = { provenance, canonical_default, last_written }`, `host_highlights?`, `host_icons?`, `diagnostics: table[]`, `augroup_id?: integer` | Initialized lazily on first highlight-applying op or any `setup()` call; reconciled on `ColorScheme` |
| `RenderCache` (per `(bufnr, ns)`) | L0 `render.lua` | `prev_lines: string[]`, `prev_spans: DevonSpan[][]`, `changedtick: integer`, `id_to_row: table<string, integer>` (1-based), `row_to_id: table<integer, string>` (1-based), `row_meta: table<integer, table>` | Invalidated on write error; cleared on `render.clear(bufnr, ns)` or `BufWipeout` |
| `BufferOwnership` (per buffer) | L0 `buf.lua` | `owned: boolean` (`true` ONLY for buffers created via `buf.create_scratch()`, retained across `buf.detach()` until `buf.destroy()`; `false` otherwise), `mode?: DevonAttachmentMode` (`"owned_display"` / `"owned_editable"` require an existing `owned == true` scratch record of the matching mode; calling `buf.attach` with `owned_*` on an unregistered or `owned == false` caller buffer errors without touching it), `text_writer?: integer` (exclusive positive integer `opts.ns` required via `buf.attach(bufnr, mode, { ns = ns })` for `owned_*`/`lent_display`; `nil` until claimed on newly created scratch buffers and always `nil` for `borrowed_readonly`), `writer_token?: table` (active exclusive writer grant token), `borrow_tokens: table<table, boolean>` (active `borrowed_readonly` grant tokens), `decor_ns: table<integer, table<table, boolean>>` (active multi-namespace decoration grant tokens via `buf.attach_decor(bufnr, ns)` preserving `owned`/`mode`/`text_writer`/`writer_token`/`borrow_tokens`), `role?: string`, `client?: string` | `buf.detach(bufnr, token)` releases ONLY that token's writer, borrow, or decor grant (double-detach no-ops); when `owned == false`, `writer_token == nil`, and `borrow_tokens` is empty while `decor_ns` remains non-empty, resets `mode = nil`, `role = nil`, and `client = nil` (transitioning cleanly into `Decoration-only`); deletes the record ONLY when `owned == false`, `writer_token == nil`, `borrow_tokens` is empty, and `decor_ns` is empty; `buf.destroy()` deletes ONLY `owned == true` buffers and removes their record (never deleting `lent_*` / `borrowed_*` / decor-only buffers) |
| `Guard` & `CancelToken` (per instance) | L0 `guard.lua` | `Guard = { scopes: table<string, integer> }` (monotonic per-scope request tokens); `CancelToken = { cancelled: boolean, listeners: fun()[] }` | `CancelToken:cancel()` fires listeners once on teardown/`destroy()` |
| `WindowHandle` (per window) | L1 `win.lua` | `mode ("float" \| "split")`, `state ("closed" \| "hidden" \| "open" \| "destroyed")`, `winid?`, `parked_split?` (`{ anchor_win, direction, size }`), `bufnr`, `attachment`, `role`, `style`, `chrome_owner`, `origin = { tabpage, winid }`, `registry_id` | Reversibly closed or parked via `hide()` (safe `false` no-op on sole ordinary split); permanently disposed via `destroy()` or `guard.close_all()` |
| `Layout` (per console) | L1 `layout.lua` | `state ("closed" \| "opening" \| "open" \| "closing" \| "destroyed")`, `mode`, `orientation_req`, `orientation_actual`, `breakpoints?: { horizontal?: { cols?: integer, lines?: integer }, vertical?: { cols?: integer, lines?: integer } }`, `hysteresis`, `panes: table<string, DevonPaneState>`, `pane_order: string[]`, `focused_pane: string`, `relayout_gen: integer`, `expected_winids: table<integer, boolean>`, `retiring_winids: table<integer, boolean>`, `resize_augroup?`, `listeners`, `registry_id` | Inert while `closed` (buffers, widgets, and `registry_id` retained); permanently disposed ONLY on `destroy()` or matching `close_all()` |
| `Actions` / `ActionSlot` / `DevonActionEntry` (per buffer slot) | L1 `actions.lua` | `slots[bufnr][mode][lhs] = { dispatcher: fun(), nowait: boolean, saved: table, subscribers: table<integer, DevonActionEntry> }` where `nowait` records the slot's effective native flag (conflicting `nowait` from another subscriber on the same `(bufnr, mode, lhs)` rejects `actions.attach()` atomically before modifying any keymaps), key `winid > 0` is window-scoped and key `0` is the buffer-default fallback subscriber (when `opts.winid` is omitted; explicit `subscribers[cur_win]` takes precedence over `subscribers[0]`), and `DevonActionEntry = { winid: integer, source?: DevonSelectionSource, pane?: string, widget?: DevonWidget, layout?: DevonLayout, specs: DevonActionSpec[] }` (`winid = 0` for buffer-default entries; dispatch always passes live `ctx.winid = nvim_get_current_win()`) | Last subscriber detaching checks `live.callback == dispatcher`, restores local map via `mapset` or deletes local dispatcher for inherited/absent maps |

## 2. Highlight Provenance & `setup()` State Transitions (`theme.lua`)

All lookups read namespace `0` with `nvim_get_hl(0, { name = token, link = true, create = false })` (zero highlight creation on read):

```text
uninitialized
  ├─(first hl op / setup(); live non-empty or explicit empty in bulk)──► user_preexisting (never overwritten)
  ├─(first hl op / setup() without host key; absent or cleared)────────► devon_default (default=true link)
  └─(setup({ highlights = ... }) with key; absent or cleared)──────────► host_override (records last_written)

devon_default
  └─(setup({ highlights = ... }) with key; live == last_written)───────► host_override (updates immediately)

host_override
  ├─(setup({ highlights = new_spec }) removing key; live == last_written)
  │    ──► nvim_set_hl(0, token, { link = canonical, default = true, force = true }) ──► devon_default
  ├─(user/scheme edited token; live ~= last_written)───────────────────► user_preexisting (protected)
  └─(ColorScheme)──► evaluate host spec (pcall if fn); reconcile still-owned tokens; fallback + diagnostic on error
```

## 3. Buffer Ownership & `render.apply()` Matrix (`buf.lua` + `render.lua`)

| Buffer Registration | `buf.destroy` deletes buffer? | `render.apply()` write permission | `modifiable` handling on text write | Window baseline `win_opts` & `winfixbuf` | Focus-cue `winhighlight` |
| --- | --- | --- | --- | --- | --- |
| `owned_display` | Yes (`nvim_buf_delete`) | Authorized ONLY when `ns == text_writer` (registered via `buf.attach(..., { ns = ns })`); other namespaces (including `decor_ns`) error before theme init/mutation | Unlock ONLY for text write; restore exact prior `modifiable` in `pcall` | Yes, unless `role == "code"` or `win_opts == "inherit"` | Yes, unless `role == "code"` |
| `owned_editable` | Yes (`nvim_buf_delete`) | Authorized ONLY when `ns == text_writer` (`modifiable = false` while closed, `true` while open); other namespaces error before theme init/mutation | Unlock ONLY if needed for text write; restore exact prior `modifiable` in `pcall` | Yes, unless `role == "code"` or `win_opts == "inherit"` | Yes, unless `role == "code"` |
| `lent_display` | **No** | Authorized ONLY when `ns == text_writer`; decoration-only namespaces (`decor_ns` via `buf.attach_decor`) error before theme init/mutation | Unlock ONLY for text write; restore exact prior `modifiable` in `pcall`; preserve undo | Yes, unless `role == "code"` or `win_opts == "inherit"` | Yes, unless `role == "code"` |
| `borrowed_readonly` (`role = "code"`) | **No** | **Refused (error)** before theme init/mutation — even on identical `DevonDoc` | **Never touched** | **Never** | **Never** |
| Decoration-only (`mode == nil`, `owned == false`, `decor_ns` non-empty via `buf.attach_decor`) | **No** | **Refused (error)** before theme init/mutation (no authorized `text_writer`; reverts to `Unregistered buffer` once final `decor_ns` token detaches) | **Never touched** | N/A | N/A |
| Unregistered buffer (e.g. CI `smoke_require.lua`) | N/A (caller-owned) | Allowed ONLY if `modifiable == true`; errors before theme init/mutation if `modifiable == false` | **Never toggled** | N/A | N/A |

*Window-level isolation rule*: Buffer write rights are governed solely by `BufferOwnership`; window baseline `win_opts`/`winfixbuf` are suppressed whenever the window has `role == "code"` or `win_opts == "inherit"`, and focus-cue `winhighlight` is suppressed whenever `role == "code"`, even when displaying an `owned_*` or `lent_display` buffer.

## 4. Layout Lifecycle & External Close State Machine (`layout.lua`)

```text
           preflight fits=false (returns false, 0 deltas)
          ┌──────────────────────────────────────────────┐
          ▼                                              │
       closed ──(open(); preflight ok)──► opening ──► open
          ▲                                 │ (pane 2 fail -> rollback)
          │                                 └────────────┘
          │
          ├──(close() / q)──► closing (physical close; winid=nil; buffers/widgets/registry kept; on_close once) ──► closed
          ├──(unexpected WinClosed)──► closing (mark closed immediately; defer sibling cleanup; :only hand-back if sole ordinary; on_close once) ──► closed
          │
          └──(destroy() / matching close_all() from ANY non-destroyed state)──► destroyed (widget:destroy once; owned bufs deleted; augroup & registry removed)
```

- **Pane identity & `DevonWidget` rebinding**: Each pane stores a private `DevonPaneState` record `{ bufnr, attachment, widget?, attachment_gen, winid?, is_visible }` behind the public `DevonPane` façade (`bufnr()`, `winid()`, `is_visible()`, `set_buf()`, `scroll()`, etc.). Reopening a closed layout or switching topology runs prior context `on_dispose` hooks, calls `widget:detach()`, and calls `widget:attach(new_ctx)` with the same widget object and retained buffer. Same-binding geometry changes call `widget:on_resize(ctx)` without detaching.
- **Single-window `win:hide()` vs. `layout:close()`**: `win:hide() -> boolean` preserves `winid` by hiding floats or parking non-last splits into a hidden structural float, returning `false` as a safe no-op whenever the split is the sole ordinary window in its tabpage (no ordinary sibling window in that tabpage to anchor split parking, regardless of whether other tabpages exist). On `win:show() -> boolean`, if `parked_split.anchor_win` was closed while hidden, `show()` falls back to a surviving ordinary window in the same tabpage (preferring current window if ordinary, else first ordinary window) to restore beside with saved `direction`/`size`, preserving `winid` and returning `true` (or `false` if no ordinary window remains in that tabpage). By contrast, `layout:close()` physically closes member windows (`winid = nil`) while preserving buffers and mounted widgets for `layout:open()`.
- **Orientation & hysteresis (`orientation = "auto"`)**:
  - **Threshold precedence (highest to lowest)**:
    1. **Explicit `Layout.breakpoints`**: Caller-supplied per-orientation thresholds (`horizontal.cols`, `horizontal.lines`, `vertical.cols`, `vertical.lines`) override ONLY the explicitly supplied orientation/axis; any omitted axis falls through to tiers 2–3.
    2. **Explicit per-pane `DevonPaneSpec.size` minimums**: Extracted as `number` -> that numeric value; table with `DevonPaneSpec.size.min` -> `size.min`; table with `DevonPaneSpec.size.cells` (and no `min`) -> `size.cells`. Any other valid value — `"auto"`, `nil`, or any table lacking both `min` and `cells` (including `{}`, `{ max = n }`, `{ ratio = r }`, or `{ ratio = r, max = n }`, where `DevonPaneSpec.size.ratio` and `DevonPaneSpec.size.max` govern allocation/clamping rather than minimum orientation threshold) — supplies no explicit per-pane minimum. When both visible panes declare explicit minimums on the split axis, `horizontal` requires `avail_cols >= pane1_min + pane2_min + border_chrome_cols` and `vertical` requires `avail_lines >= pane1_min + pane2_min + border_chrome_lines` (falling back to `single` otherwise).
    3. **Built-in 2-pane aggregate defaults**: Whenever neither `Layout.breakpoints` nor both panes' explicit minimums define an axis threshold, orientation evaluation uses the built-in 2-pane aggregate defaults from `DESIGN.md` (`96` cols horizontal, `60` cols single fallback, `20` lines vertical minimum).
  - *Worked 2-pane examples*: (a) pane 1 `size = { ratio = 0.4 }` + pane 2 `size = { max = 80 }` (or `size = nil`) with no `breakpoints` uses tier-3 aggregate defaults (`horizontal` at `>= 96` cols, `vertical` at `60..95` cols when `>= 20` lines, `single` otherwise); (b) pane 1 `size = { min = 40 }` + pane 2 `size = { cells = 50 }` with 2-col split/border overhead uses tier-2 `40 + 50 + 2 = 92` cols to enter `horizontal` (and `92 + hysteresis = 96` cols to return); (c) passing `breakpoints = { horizontal = { cols = 110 } }` overrides horizontal width to `110` cols (requiring `110 + hysteresis = 114` cols to return) while vertical still follows tiers 2–3.
  - Entering a denser orientation (`horizontal -> vertical -> single`) triggers immediately below the effective threshold; returning to a wider orientation requires `avail >= effective_threshold + hysteresis` (default `4` cells), applied uniformly across all three precedence tiers.

## 5. Style Sizing, Chrome Degradation Ladder & Fit Rescue (`style.lua` + `chrome.lua`)

- **`StylePopupResult`** (`style.popup_opts()`): `{ config: table, fits: boolean, degraded_border: boolean, border: string | table, inner_width: integer, inner_height: integer, zindex: integer, role: string, padding: integer, win_opts: table | "inherit" }`.
- **`StyleSplitResult`** (`style.split_opts()`): `{ position: "left" | "right" | "above" | "below", width?: integer, height?: integer, fits: boolean, inner_width: integer, inner_height: integer, role: string, padding: integer, win_opts: table | "inherit" }`.
- **`ChromeFitResult`** (`chrome.fit(slots, width, opts)`): `{ level: 0|1|2|3|4|5, left: DevonFragment[], center: DevonFragment[], right: DevonFragment[], omit_winbar: boolean }`:
  - **L0**: `left` + `center` + `right` (full hints + overflow counter)
  - **L1**: drop `center` (`left` + `right`)
  - **L2**: collapse `right` hints to compact help hint (`g? help`) + counter
  - **L3**: truncated `left` title + counter only
  - **L4**: truncated `left` title only
  - **L5**: `omit_winbar = true` on 1-row borderless floats (`height <= 1`) to avoid `E36`
- **Fit Rescue**: When a visible float fails interior fit (`inner_width < 1` or `inner_height < 1`) with its configured border yet succeeds with `border = "none"` (`>= 1×1` interior), set `degraded_border = true`, degrade `border` to `"none"`, and route `title`/`footer` to `winbar` (subject to L0–L5). Ordinary `40×12` single floats retain their configured border because their bordered interior remains positive; splits have no float border to rescue. If borderless STILL cannot fit `>= 1×1`, `fits = false` and `open()` declines silently (`nil` / `false`).

## 6. Indexing Conventions (Canonical)

- **`DevonSpan` & `nvim_buf_set_text`**: **0-based** line indices; mixed positional+named `DevonSpan` table `{ [1] = start_byte, [2] = end_byte, hl = DevonHl, priority? = integer }` where `span[1]` is 0-based inclusive `start_byte`, `span[2]` is 0-based exclusive `end_byte`, `span.hl` is `DevonHl`, and `span.priority` is optional `integer` (both `span[1]` and `span[2]` are shifted by `#leading_padding` bytes on render).
- **`DevonSelectionSource` (committed `v0.0.x` core: `id_at(row)`, `item_at(row)`)**: **1-based** line numbers matching Vim's `line()` (`item_at(row)` reads `RenderCache.row_meta[row]`). Optional Candidate Pool hooks on the LuaCATS interface (`col_at?(row, byte_col)`, `ids_in_range?(l1, l2)` 1-based inclusive, `marked_ids?()`) are strictly type-only in `lua/devon/types.lua` during `v0.0.x` (pull-gated per [ROADMAP.md](../../docs/ROADMAP.md#v020-deliverables) and Constitution Principle VI; neither `render.apply()` nor `actions.lua` implements or populates `ctx.ids` / `ctx.col_id` at runtime until promoted by a named consumer issue).
