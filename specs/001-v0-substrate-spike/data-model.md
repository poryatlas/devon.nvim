# Data Model & Internal State Machines: v0.0.x Substrate Spike

**Feature**: `001-v0-substrate-spike` | **Date**: 2026-12-07 | **Spec**: [spec.md](spec.md)

## 1. Module State Ownership (Process-Wide vs. Instance-Scoped)

| Scope | Owner Module | Stored State | Teardown / Reset |
| --- | --- | --- | --- |
| Process-wide singleton | `init.lua` | `api_level = 0`, `features = { stable = ..., experimental = ... }`, merged `setup_opts`, active client/instance registry (`instances[id] = { client, destroy }`) | `close_all(opts?)` tears down matching client (or all owned scratch instances) |
| Process-wide lazy singleton | `theme.lua` | `initialized: boolean`, `provenance: table<string, "devon_default" \| "host_override" \| "user_preexisting">`, `diagnostics: table[]`, `augroup_id?: integer` | Created lazily on first highlight-applying op or `setup()`; re-linked on `ColorScheme` |
| Per-`(bufnr, ns)` cache | `render.lua` | `prev_lines: string[]`, `prev_spans: DevonSpan[][]`, `changedtick: integer`, `id_to_row: table<string, integer>`, `row_to_id: table<integer, string>`, `row_meta: table<integer, table>` | Cleared on `render.clear(bufnr, ns)` or `BufWipeout` |
| Per-buffer ownership record | `buf.lua` | `mode: DevonAttachmentMode`, `owner_renderer?: integer`, `decor_ns: table<integer, boolean>`, `role?: string`, `client?: string` | Cleaned on `buf.release()` or `BufWipeout`; `owned_*` deleted on destroy, `lent_*`/`borrowed_*` preserved |
| Per-instance guard | `guard.lua` | `scopes: table<string, integer>` (monotonic counters), `pending_flush: boolean`, `cancelled: boolean`, `listeners: fun()[]` | Cancelled on `destroy()` |
| Per-window handle | `win.lua` | `mode ("float" \| "split")`, `winid?`, `bufnr`, `attachment`, `role`, `style`, `chrome_state`, `origin = { tabpage, winid }`, `expected_close: boolean`, `closed: boolean` | Destroyed via `win:destroy()` or external `WinClosed` |
| Per-layout console | `layout.lua` | `mode`, `orientation_req`, `orientation_actual`, `hysteresis`, `panes: table<string, DevonPane>`, `pane_order: string[]`, `focused_pane: string`, `relayout_gen: integer`, `expected_winids: table<integer, boolean>`, `resize_augroup?`, `listeners` | All panes, widgets, and resize augroup torn down on `layout:destroy()` |

## 2. Highlight Provenance State Transitions (`theme.lua`)

```text
uninitialized
  ├─(first hl op; hl empty)──────────► devon_default (default=true link)
  ├─(first hl op; hl non-empty)──────► user_preexisting (never overwritten)
  └─(setup({ highlights }))──────────► host_override (for non-preexisting tokens)

devon_default
  └─(late setup({ highlights }))─────► host_override (updates group immediately)

host_override
  └─(ColorScheme)────────────────────► re-apply host override (pcall if fn; fallback -> devon_default + diagnostic)
```

## 3. Buffer Ownership Matrix (`buf.lua`)

| `DevonAttachmentMode` | `buf.destroy` deletes buffer? | `modifiable` during life | Text writes allowed? | Baseline UI `win_opts` / `winfixbuf` / focus `winhighlight`? |
| --- | --- | --- | --- | --- |
| `owned_display` | Yes (`nvim_buf_delete`) | `false` (unlocked only during Devon write) | Single Devon renderer | Yes |
| `owned_editable` | Yes (`nvim_buf_delete`) | `true` while open; `false` on close/destroy | User + Devon | Yes |
| `lent_display` | **No** | Managed around Devon write; undo preserved | Single Devon renderer | Yes (unless `win_opts = "inherit"`) |
| `borrowed_readonly` (`role = "code"`) | **No** | **Never touched** | **Never** (decoration extmarks only) | **Never** |

## 4. Layout Orientation & Hysteresis State (`layout.lua`)

- Inputs: container `(avail_cols, avail_lines)`, panes' `size.min` widths/heights, border & chrome overhead, configured `breakpoints?`, `hysteresis` (default `4`).
- Under `orientation = "auto"`:
  - `min_horiz_cols`: sum of visible panes' `min_width` + border/separator columns (default 2-pane: `96`).
  - `min_vert_lines`: sum of visible panes' `min_height` + chrome/border rows (default 2-pane: `20`), and minimum single-pane width `60` threshold for 2-pane defaults.
  - Entering a denser mode (`horizontal -> vertical -> single`) triggers immediately when space drops below the threshold; returning to a wider mode (`single -> vertical -> horizontal`) requires `avail >= threshold + hysteresis` to avoid drag-resize thrashing.
- On orientation change:
  1. Increment `relayout_gen`; mark transitioning `winid`s in `expected_winids`.
  2. Preserve existing `winid`s where topology matches (`nvim_win_set_config` / resize); hide non-focused panes in `single` mode (`winid = nil`).
  3. Notify mounted `DevonWidget` via `on_resize(ctx)` or `detach()`/`attach(new_ctx)` and fire `on_pane_rebind(name, winid)` + `layout:on("orientation", fn)`.

## 5. Chrome Degradation Ladder (`chrome.lua`)

Pure function `chrome.fit(slots, width, opts) -> ChromeFitResult`:
- **L0**: `left` + `center` + `right` (full hints + overflow counter)
- **L1**: drop `center` (`left` + `right`)
- **L2**: collapse `right` hints to compact help hint (`g? help`) + counter
- **L3**: truncated `left` title + counter only
- **L4**: truncated `left` title only
- **L5**: omit `winbar` completely on 1-row borderless floats (`height <= 1`) to avoid `E36`
- **Fit Rescue**: when a visible float fails interior fit (`< 1` row or col) with its configured border yet succeeds with `border = "none"`, degrade `border` to `"none"` and route `title`/`footer` to `winbar` (subject to L0–L5).
