# Contract: Four-Tier Qualification Matrix (`v0.1.0` Exit Criteria)

**Feature**: `002-v01-base-ui` | **Target**: `api_level = 1` | **Reporting**: Report all 4 verification tiers separately with exact commands, Neovim versions, and pass/fail/unavailable status.

## Tier 1a — Offline Headless Contract Suite (`0.11.0`, `0.12.0`, `0.12.6`)

Executed under network isolation (`unshare -rn` / `sudo-netns`) via `NVIM_BIN=<bin> sh tests/run.sh`:

1. **Zero-side-effect & budget gate** (`smoke_require.lua` + `test_entrypoint_theme.lua`):
   - `require("devon")`, `has(unknown)`, `require({ api = 0 })`, `require({ api = 1, features = ... })`, `text.compile`, `text.fit`, `status()`, and `status_items()` create **0** highlights, **0** autocmds, **0** timers, and **0** global option mutations.
   - Exactly **18** committed core Lua modules (`<= 20` cap), **21** canonical `Devon*` tokens, **14** icon slots, **14** `features.stable` + **2** `features.experimental` keys, **0** files under `plugin/`, **0** Layer 1 -> Layer 2 or Layer 0 -> Layer 1/2 imports, and `buffer` (never `buf`) in all buffer-local autocmds.
2. **Layer 2 data-view & render-cost gates** (`tests/test_table_tree.lua`):
   - Both a 500-row `table` no-op `:render()` AND a 500-node `tree` no-op `:render()` execute **0** buffer text writes (`b:changedtick` unchanged); `:update_cell()` modifies only the target row leaving unrelated lines, external extmarks, and named marks intact; a highlight-only update (identical text, changed `hl`) executes **0** text writes while preserving unrelated extmarks and named marks; an overlapping-span fixture verifies `row base -> cell -> semantic override` highlight precedence.
   - Duplicate ID rejection (both `table` and nested/collapsed `tree` subtrees) errors before any mutation.
   - Responsive column dropping at `60×20` emits `+N cols` in right chrome composed with `actions.hints` (never clobbering hints), while `:get(id)` returns full un-truncated row data.
   - `:get(id)` and `_membership(id)` reflect accepted `:render()` data immediately. Check pane actions and both live selection queries before the coalesced paint (old order and payload) and after it commits (new order and payload without a rebind). In separate cases, force two consecutive non-commits or two exceptions after a partial write for the same input version and attachment. After each failure, both row maps and `row_meta` are empty and both selection queries return `nil`. Check that thrown errors propagate unchanged and draining later ticks yields exactly two attempts. Verify that a missing writer prevents scheduling and that a grant revoked after scheduling prevents delivery. A genuine model change and, separately, a new attachment can each commit fresh rows and restore selection. [Row engine recovery contract](substrate-freeze.md#row-engine)
   - Render before first mount and while every participant is hidden. Verify accepted data and binding notifications update synchronously and paint waits for the first visible attach/show with recomputed width.
   - Two windows displaying 1 `table`/`tree` buffer at `60` cols and `120` cols use the narrowest width (`60`) per Q3, perform **0** text writes on focus switch, restore wider columns when the narrow window closes/widens, and preserve independent `winsaveview()` cursor/scroll offsets across re-renders and out-of-order `detach()`. Verify `update_cell()` preserves an active overlay. Commit each paint in `ready -> loading -> error -> ready` and assert both windows recover their original ready row IDs and relative scroll offsets from the views saved when leaving `"ready"`.
   - Coalesce a two-window reorder with a participating-window focus change. Verify both views are restored and there is exactly one `on_cursor` delivery for the active window (`ctx.winid == active_winid`) and zero for the inactive window.
3. **Layer 2 bounded streaming `log` gate** (`tests/test_log.lua`):
   - Owned log sets `undolevels = -1` before first write; `lent_display` preserves caller undo blocks; `borrowed_readonly` refused atomically.
   - Split UTF-8, split ANSI CSI/OSC sequences, and intra-line `\r` overwrites normalize into clean real buffer lines. Check that `:clear()` resets the parser after an unterminated OSC sequence and a pending `\r` so a subsequent plain line renders intact.
   - Enforce independent `max_partial_bytes` (UTF-8-safe clamp), `max_queue_bytes` (`#line + 1` per complete line, oldest-line eviction, UTF-8-safe clamp to `max_queue_bytes - 1` payload bytes), and `max_lines` (top-trim). Include `max_queue_bytes = 1`, which retains one empty line at total cost `1` byte, even during fast-event bursts before the main-loop drain.
   - 2-window reader protection: Window A scrolled up stays pinned to same logical line across top-trim while Window B at tail follows when `follow = true` (stops when `set_follow(false)`).
   - The first pre-mount `:append()` from a real fast event parses and queues before main-loop buffer allocation or adoption. `:set_state()` preserves bounded lines. `:destroy()` cancels the one-shot timer and late appends drop silently.
4. **Layer 2 `prompt` & `confirm` headless gates** (`tests/test_prompt_confirm.lua`):
   - Float and embedded `prompt` cover buffer ownership, default seeding, prefix isolation, and coalesced textlock-safe changes. Exercise occupied-pane suspension and successful release, `n_q` isolation, and refused swap with the original write-eligible binding intact (rollback and temp-buffer cleanup). Exercise a same-buffer downgrade to `borrowed_readonly` and `BufEnter` redirects during takeover and release. On loss, verify successor preservation, original widget suspension, and lease and temporary resource cleanup. Cover preflight rejection, `close_all()` inside caller-lent layouts, external `WinClosed` focus restoration before completion, cancel-from-`on_change`, and chaining.
   - Accept an embedded `<CR>` commit, then force a `BufEnter` redirect during release or give a competing widget the exclusive grant on the same display buffer. In each case, assert one `"cancel"()` → `"close"(nil)` → `done(nil)`, with zero `"submit"` events after the loop drains. Verify the successor binding, grant, actions, and view are preserved, the original widget stays detached and reachable for destruction, and the temporary resources and lease are cleared before terminal delivery.
   - Also run the Layer 1 `T007` cases in `tests/test_win_chrome_actions_layout.lua`. On failed initial swap and on release, claim a foreign writer grant with the pane still showing `orig_bufnr` in the original display mode. Assert takeover loss or `release() == false`, one `on_lost()`, preservation of the successor binding, grant, actions, and view, and lease and temporary resource cleanup. The original widget stays detached and its actions and saved view remain unapplied. A compatible context retaining the same widget's exact token and a pane with no original widget each restore successfully. [Pane takeover contract](substrate-freeze.md#pane-attachment-and-takeover)
   - Cancel-default `confirm` covers all non-confirm exits, collapsed vs. removed `bind` items, and independent `bind` / `cancel_on` cancellation. A filtered table using only `cancel_on` keeps the dialog open on filtering and cancels once when the token fires. Verify background closure, presentation-only `update()` resetting to Cancel, key-presence rejection of reserved options, and `has("confirm.preview") == false`.
   - For both handles, verify the frozen event names and payloads, unknown-event errors, idempotent unsubscribe during emission, and synchronous outcome then `"close"` delivery in registration order after teardown and eligible focus restoration. Assert throwing listeners leave subsequent listeners and the single `done(...)` call in order, with the first error re-raised after `done(...)` runs.
5. **Layer 3 `status`, `health` & 6-point multi-resolution matrix** (`tests/test_status_health.lua`, `tests/test_matrix_host.lua`):
   - Exercise keyless and keyed `notify()` from real fast events using sinks that call main-loop-only APIs. Verify immediate ordered MRU snapshots, main-loop delivery of sinks, `User DevonStatus`, and throttled `on_status_change`, 0.12 fields, `WARN+` forwarding, fresh `progress_sink(item)` snapshots, and no sink delivery on expiry. Verify non-reused generations across remove/recreate, including host re-entry, for deferred delivery and both immediate and delayed expiry.
   - Verify pure `status()` and `status_items()`, widths below, equal to, and above the ` (+N)` suffix width, empty output for nonpositive widths, newline stripping, and one-time statusline escaping.
   - `:checkhealth devon` reports version, zero-deps, absent `plugin/`, global option isolation, `api_level = 1`, feature tiers, live `ambiwidth`/`setcellwidths()` icon diagnostics on every run (catching post-setup option changes), and every injected warning/advisory (`missing_cterm`, `unknown_token`, `highlight_callback`, `unicode_width_fallback`, `nerd_width_advisory`) without side effects.
   - **6-point multi-resolution & terminal-capability matrix**:
     - `40×12`: ordinary single-pane clamped positive interior with configured border retained (0 crash) + constrained-rectangle fixture where bordered interior collapses to `0` verifying fit rescue (`border -> "none"` + L4/L5 chrome)
     - `60×20`: single-pane + responsive column drop `+N cols`
     - `80×24`: classic SSH baseline
     - `70×55`: portrait tmux split selecting `vertical` orientation
     - `120×40`: standard `horizontal` 2-pane
     - `220×65` & `320×80`: 4K ultrawide clamped float (`max = 180` centered)
     - `notermguicolors` (16-color legibility & dual-encoded badges)
     - `ambiwidth = "double"` with `"unicode"` (automatic ASCII fallback + `:checkhealth`) and `"nerd"` (uniform runtime width groups + `:checkhealth` advisory without `setcellwidths()`).
   - For `SC-004`, seed the custom detail widget's sentinel once in the Tier 4 fixture. Drive `horizontal -> vertical -> single -> horizontal` and, while in single mode, switch away from the detail pane and back. Assert it actually hides (`pane:is_visible() == false`, `pane:winid() == nil`) and reappears with the same sentinel. Check sentinel survival across each orientation change and a separate reversible `layout:close()` / `layout:open()` cycle.

## Tier 1b — Dedicated Neovim `0.12` `ui2` + `cmdheight = 0` Check Row

Executed inside `.github/workflows/ci.yml` (`run_offline`) on `0.12.0` and `0.12.6` via `tests/test_ui2_driver.lua`:
- Launches child `nvim --embed -u NONE -i NONE --noplugin` over stdin/stdout using Neovim's built-in `vim.mpack` RPC framing.
- Calls `nvim_ui_attach(120, 40, { rgb = true, ext_linegrid = true })`, drains `redraw` notifications continuously, verifies `#nvim_list_uis() >= 1`, activates `require("vim._core.ui2").enable({})`, sets `vim.o.cmdheight = 0`, exercises cmdline activation to confirm `ui2`'s cmdline surface is live, and drives 2-pane layout, `prompt` `<CR>`, nested `confirm`/`help`, and `120×40 -> 40×12 -> 120×40` resize via RPC — asserting `zindex < 100`, dynamic `cmdheight = 0` geometry, fit rescue, focus restoration, and exact callback counts within a monotonic deadline.

## Tier 2 — Experimental Grid Snapshots (`devon.testing.grid()`)

- Exercises `testing.grid()` across the 6-point resolution matrix and `table`/`tree`/`confirm` visual snapshots in `tests/test_testing_grid_preview.lua` (reported separately from stable contract suites while `devon.testing` remains `experimental`).

<a name="tier-3-pty"></a>

## Tier 3 — Real Local PTY Interactive Fixtures (`tests/run_pty.py`)

Executed across `0.11.0`, `0.12.0`, and `0.12.6` using Python's standard-library `pty` against the live Neovim TUI (`TERM=xterm-256color`, `TIOCSWINSZ`, `mouse = ""`, concurrent output drain, monotonic deadline, guaranteed child reap, and test-only readiness/result side channel):
1. **Same-burst bracketed paste + `<CR>`**. Use one `os.write` for `b"\x1b[200~" + payload + b"\x1b[201~\r"` in both floating and embedded prompts. Cover UTF-8 and duplicate `<CR>`, assert one `done(val)`, zero late `on_change`, restored pane widget/buffer/view, and zero `E565`. Run these multiline fixtures in each surface:
   - With `join_newlines = "\n"`, paste `a\n\nb` and expect exactly `"a\n\nb"`. With leading and trailing spaces, `" a\n\nb "` must commit as `" a\n\nb "`.
   - Omit `join_newlines` to exercise the default `" "`. Paste `a\n\nb` and expect `"a  b"`. With leading and trailing spaces, `" a\n\nb "` must commit as `" a  b "`.
2. **Completion-menu `<CR>`**: opens native insert completion (`complete()`), asserts `pumvisible() ~= 0`, sends `\r` (confirming prompt stays open), then sends a second `\r` to commit.
3. **Cancel & escape keys**: literal `\x03` (`i_<C-c>`), `\x1b` under `esc_behavior = "cancel"` and `"normal"`, and Normal `q` (`n_q` on embedded prompt cancels prompt without closing enclosing layout).
4. **Clipboard-isolated `yank()`**: sets `mouse = ""` and `clipboard = "unnamed,unnamedplus"`, installs counting `+`/`*` clipboard providers, invokes default `devon.yank(text)`, asserts **0** provider calls, and verifies unnamed register `"` contents with clipboard redirection disabled inside the fixture.

## Tier 4 — Preserved Dual Standalone & Simulated `azalea.nvim` Host Fixture

Executed via `tests/fixture_level1_console.lua` (exercising `layout`, `table`, `tree`, `log`, `prompt`, `confirm`, `status`, `yank`, and custom `DevonWidget` detail pane) identically across **3** modes without modifying the fixture:
1. **Standalone**: zero `devon.setup()` call, relying on per-instance `DevonStyle` and lazy default highlights.
2. **Host-before-client**: simulated `azalea.nvim` bridge calls `devon.setup(...)` (testing link-string, attribute-table with `cterm*`, and `DevonThemeCtx` function forms + `progress_sink(item)` + `on_status_change`) before loading the console fixture.
3. **Client-before-host**: console fixture loads and renders first, then simulated host bridge invokes late `devon.setup(...)`, verifying Devon defaults update to host overrides while pre-existing user highlights stay protected and render-time defaults resolve cleanly.
