---
description: "Actionable, dependency-ordered task list for v0.0.x Pre-Release Substrate Spike (api_level = 0)"
---

# Tasks: v0.0.x Pre-Release Substrate Spike (`api_level = 0`)

**Input**: Design documents from `specs/001-v0-substrate-spike/`
**Prerequisites**: [plan.md](plan.md) (required), [spec.md](spec.md) (required), [research.md](research.md), [data-model.md](data-model.md), [contracts/](contracts/layer0-core.md), [quickstart.md](quickstart.md)

**Tests**: Offline headless contract tests are REQUIRED by [spec.md](spec.md) (`FR-001`, `SC-001`–`SC-005`) and [.github/workflows/ci.yml](../../.github/workflows/ci.yml) across pinned Neovim `0.11.0`, `0.12.0`, and `0.12.6`. Test-authoring tasks may run in parallel against published contracts while implementation proceeds; each story checkpoint passes once its implementation and `init.lua` wiring land.

**Organization**: Tasks are grouped by user story (`US1`–`US4`) so each story is independently implementable and testable. The production `render.apply()` path lands in `US1` so the MVP checkpoint satisfies both `tests/test_entrypoint_theme.lua` and CI's standalone `smoke_require.lua` fixture; `US2` adds `allocate_columns`, `yank`, and exhaustive ownership/diff tests.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies on incomplete tasks)
- **[Story]**: Maps user-story phase tasks to `US1`–`US4` (omitted in Setup, Foundational, and Polish phases)
- **Constrained-field citations**: Implementing tasks cite [data-model.md](data-model.md) by exact section/row immediately preceding qualified `Entity.field` names (describing internal state/nested keys without introducing extra public LuaCATS classes).

## Path Conventions

- Repository root: `stylua.toml`, `lua/devon/*.lua` (11 core runtime + 1 experimental + 1 type-only; zero `plugin/` files), and `tests/`
- Feature docs: `specs/001-v0-substrate-spike/`

---

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Verify formatting config, transcribe public LuaCATS declarations, and create the single offline POSIX test runner.

- [X] T001 Verify the existing 2-space, Unix-LF StyLua v2.1.0 settings in `stylua.toml`
- [X] T002 [P] Transcribe all 44 public LuaCATS `@alias`/`@class` declarations from [docs/DESIGN.md](../../docs/DESIGN.md#types) §6 (aligned with [docs/DESIGN.zh-CN.md](../../docs/DESIGN.zh-CN.md#types) §6, including `DevonWin`, `DevonActionsHandle`, `DevonLayout.open -> boolean`, `DevonPane.set_buf -> boolean`, and type-only `DevonHandle` whose Layer 2 producers land in `v0.1.0`) into type-only `lua/devon/types.lua`; include the type-only Candidate Pool interface hooks documented in `data-model.md` §6, `DevonSelectionSource` (`DevonSelectionSource.col_at`, `DevonSelectionSource.ids_in_range`, `DevonSelectionSource.marked_ids`)
- [X] T003 [P] Create executable POSIX `tests/run.sh` honoring `NVIM_BIN`, prepending repository runtimepath, executing each suite in a fresh `--headless -u NONE -i NONE --noplugin -l` process, propagating failures, supporting an explicit suite path argument for early story checkpoints, and defaulting to all four planned suites for final qualification

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Deliver shared pure text utilities, 3-way buffer ownership metadata, and Layer 0 guards/lifecycle registry needed by every user story while keeping module loading completely inert.

**CRITICAL**: No user story work begins until Phase 2 completes.

- [X] T004 [P] Implement pure normalization, runtime `strdisplaywidth` wrapper, fragment compilation with ordered highlight arrays, and truncation-icon cell-budget fitting (covering controls, tabs, CJK, and budgets `0` and `1`) in `lua/devon/text.lua`; implement the fields defined in `data-model.md` §6, `DevonSpan` (`DevonSpan[1]` inclusive `start_byte`, `DevonSpan[2]` exclusive `end_byte`, `DevonSpan.hl` `DevonHl`, `DevonSpan.priority`)
- [X] T005 [P] Implement named scratch buffer creation (`owned = true`, `text_writer = nil` so mounted widgets can claim/release the exclusive writer cleanly across rebinds), ownership metadata and pure `record()`, `buf.attach(bufnr, mode, { ns = ns, role?, client? })` (requiring an existing `owned == true` scratch record of matching `mode` for `owned_display`/`owned_editable` and atomically rejecting unregistered or non-owned caller buffers untouched; requiring `owned == false` for `lent_display`/`borrowed_readonly`; requiring positive integer `opts.ns` for `owned_*`/`lent_display`; rejecting any second writer attachment whether same or different `ns`; rejecting conflicting mode transitions while live writer/borrow tokens exist; and allowing concurrent `borrowed_readonly` tokens with `text_writer = nil`), `buf.attach_decor(bufnr, ns)` multi-namespace `decor_ns` token registration preserving `owned`/`mode`/`text_writer`/`writer_token`/`borrow_tokens`, token-scoped idempotent `buf.detach(bufnr, token)` (resetting `mode = nil`, `role = nil`, `client = nil` into `Decoration-only` when `owned == false`, `writer_token == nil`, and `borrow_tokens` empties while `decor_ns` remains non-empty; retaining the record while `owned == true` or any `writer_token`/`borrow_tokens`/`decor_ns` remains; deleting the record once non-owned and all tokens detach), owned-only `destroy()` (deleting buffer and record), editable locking, caller undo preservation, and invalid-buffer cleanup in `lua/devon/buf.lua`; implement the fields defined in `data-model.md` §1, `BufferOwnership`, and §3 (`BufferOwnership.owned`, `BufferOwnership.mode`, `BufferOwnership.text_writer`, `BufferOwnership.writer_token`, `BufferOwnership.borrow_tokens`, `BufferOwnership.decor_ns`, `BufferOwnership.role`, `BufferOwnership.client`)
- [X] T006 [P] Implement scoped monotonic request guards, cancellation tokens with unsubscribe, `vim.in_fast_event()` main-loop scheduling, and tick coalescing (`trigger`/`cancel`/`flush`/`batch`) in `lua/devon/guard.lua`; implement the fields defined in `data-model.md` §1, `Guard` & `CancelToken` (`Guard.scopes`, `CancelToken.cancelled`, `CancelToken.listeners`)
- [X] T007 Add the private downward process-wide `register_instance`, `unregister_instance`, and `close_all` lifecycle registry in `lua/devon/guard.lua`, retaining registrations across hide and reversible close, disposing matching clients or default Devon-owned scratch instances safely during destructive iteration; implement the fields defined in `data-model.md` §1, `LifecycleRegistry` / `LifecycleEntry` (`LifecycleRegistry.instances`, `LifecycleEntry.id`, `LifecycleEntry.client`, `LifecycleEntry.owned_scratch`, `LifecycleEntry.destroy`)

**Checkpoint**: Foundation ready — pure text, 3-way buffer ownership, guards, and downward lifecycle registry are available with zero side effects on load.

---

## Phase 3: User Story 1 — Pure Entrypoint, Lazy Theming & Late Host Setup (Priority: P1) 🎯 MVP

**Goal**: Deliver zero-side-effect `require("devon")` / `has()` / `text.*`, lazy 21-token `Devon*` theming with `create = false` provenance tracking, repeated/empty `setup()` semantics (Q3 / Scenario C), 14-slot `"ascii"`/`"unicode"`/`"nerd"` icons, pure `style` geometry (`popup_opts.fits` & `split_opts.fits`), and production `render.apply()` first-render path.

**Independent Test**: Run `NVIM_BIN=nvim sh tests/run.sh tests/test_entrypoint_theme.lua` and the CI `smoke_require.lua` fixture in fresh headless Neovim processes; verify zero highlights/autocmds/global mutations before first real render or `setup()`, exactly 21 tokens + 1 `ColorScheme` autocmd after first render or empty `setup()`, Scenario C repeated/late host setup & withdrawal, and `ambiwidth=double` icon alignment/advisories.

### Tests for User Story 1

- [X] T008 [P] [US1] Write offline headless contract suite in `tests/test_entrypoint_theme.lua` covering pure loading (`api_level == 0`, unconditional `type(devon.text.fit) == "function"`, capabilities, formatters) with global option and UI snapshots re-asserted AFTER `text.compile()`/`text.fit()`, first real render and repeat idempotence, fresh-process empty/late host `setup()`, Scenario C (explicit empty vs. cleared user tokens, intervening user edits, all 3 host `highlights` forms, throwing callback fallback, omitted vs. replaced keys, `setup({ highlights = {} })` withdrawal, per-instance remaps, missing `cterm*`/unknown keys), all 3 icon presets + `getcellwidths()`, denied renders before initialization (0 hl/autocmd delta), and pure `style` geometry (retaining configured border at `40×12` vs. constrained-rectangle fit rescue)

### Implementation for User Story 1

- [X] T009 [P] [US1] Implement the ordered 21-token `Devon*` catalog, namespace-0 pre-write snapshotting via bulk + `nvim_get_hl(0, { name = token, link = true, create = false })`, single lazy `DevonTheme` `ColorScheme` augroup, all 3 host `highlights` forms (`pcall` callback with fallback), explicit-empty and diverged-live protection, `{ link = canonical, default = true, force = true }` override withdrawal, per-instance token-name remapping, and diagnostics in `lua/devon/theme.lua`; implement the fields defined in `data-model.md` §1, `Theme` / `ThemeToken`, and §2 (`Theme.initialized`, `Theme.tokens`, `Theme.host_highlights`, `Theme.diagnostics`, `Theme.augroup_id`, `ThemeToken.provenance`, `ThemeToken.canonical_default`, `ThemeToken.last_written`)
- [X] T010 [P] [US1] Implement pure `resolve_border`, `border_edges`, `resolve_size`, `resolve_zindex`, `popup_opts`, and `split_opts` (excluding float-only keys from splits, enforcing read-only `vim.o.winborder` chain, asymmetric edges, dynamic editor reservations, role defaults, `role = "code"`/`win_opts = "inherit"`, local `zindex < 100`, fit rescue only when bordered interior collapses to `0` while borderless interior is `>= 1×1` so ordinary `40×12` floats keep configured borders, and preflight `fits` flags) in `lua/devon/style.lua`; implement the fields defined in `data-model.md` §5, Style Sizing (`StylePopupResult.config`, `StylePopupResult.fits`, `StylePopupResult.degraded_border`, `StylePopupResult.border`, `StylePopupResult.inner_width`, `StylePopupResult.inner_height`, `StylePopupResult.zindex`, `StylePopupResult.role`, `StylePopupResult.padding`, `StylePopupResult.win_opts`, `StyleSplitResult.position`, `StyleSplitResult.width`, `StyleSplitResult.height`, `StyleSplitResult.fits`, `StyleSplitResult.inner_width`, `StyleSplitResult.inner_height`, `StyleSplitResult.role`, `StyleSplitResult.padding`, `StyleSplitResult.win_opts`)
- [X] T011 [US1] Implement icon setup replacement, per-instance overlay resolution, runtime `strdisplaywidth` measurement across all 14 slots, per-slot expected-width `"unicode"` fallback under `ambiwidth=double`, uniform width-group padding, opt-in Nerd Font v3 `"nerd"` via `vim.fn.nr2char()`, and `#vim.fn.getcellwidths() == 0` advisory diagnostics in `lua/devon/theme.lua`; implement the fields defined in `data-model.md` §1, `Theme` / `ThemeToken` (`Theme.host_icons`, `Theme.diagnostics`)
- [X] T012 [US1] Implement production `render.apply()` and `render.clear()` in `lua/devon/render.lua` (canonicalizing buffer `0`, validating whole `DevonDoc` + `DevonSpan` UTF-8 byte boundaries + ownership & `rec.text_writer == ns` authorization BEFORE any mutation, lazy theme init, or no-op return; rejecting `borrowed_readonly`, unclaimed owned scratch buffers, decoration-only records where `mode == nil` and `decor_ns` is non-empty, unauthorized/decoration-only namespaces on `owned_*`/`lent_display` buffers, and unregistered locked targets even on identical docs; unlocking `modifiable` only on actual text writes inside `pcall` for the authorized `text_writer`; handling empty docs, leading-only `padding` offsetting `span[1]`/`span[2]`, ordered stacked `hl_group` spans and optional `priority`, stale `changedtick`, 0-write no-ops, minimal UTF-8 `nvim_buf_set_text`, bottom-up whole-line splices, cache invalidation on error, buffer-local `BufWipeout`, and post-success committed 1-based selection publication `id_at`/`item_at` without implementing Candidate Pool `col_at`/`ids_in_range`/`marked_ids` producers); implement the fields defined in `data-model.md` §1, `RenderCache` (`RenderCache.prev_lines`, `RenderCache.prev_spans`, `RenderCache.changedtick`, `RenderCache.id_to_row`, `RenderCache.row_to_id`, `RenderCache.row_meta`), §3 (`BufferOwnership.mode`, `BufferOwnership.text_writer`), and §6 (`DevonSpan[1]`, `DevonSpan[2]`, `DevonSpan.hl`, `DevonSpan.priority`, `DevonSelectionSource.id_at`, `DevonSelectionSource.item_at`)
- [X] T013 [US1] Implement pure `api_level = 0` entrypoint, side-effect-free `has()`/`require()` with descriptive mismatches, lazy Layer 0 module lookup, `close_all(opts?)` delegation to Layer 0 `guard.close_all()`, and `setup(opts?)` (merging supplied scalar/sink keys, forwarding explicit `highlights`/`icons` presence for atomic replacement, and eagerly initializing theme even on empty `setup()`) in `lua/devon/init.lua`, then run `tests/test_entrypoint_theme.lua` and CI `smoke_require.lua`; implement the fields defined in `data-model.md` §1, `Entrypoint` (`Entrypoint.api_level`, `Entrypoint.features`, `Entrypoint.features.stable`, `Entrypoint.features.experimental`, `Entrypoint.setup_opts`)

**Checkpoint**: MVP (`US1`) complete — pure loading, lazy 21-token theming, repeated/empty `setup()`, icons, style preflight, production `render.apply()`, and CI smoke check pass independently.

---

## Phase 4: User Story 2 — Incremental Document Patcher, 3-Way Buffer Ownership & Async Guards (Priority: P1)

**Goal**: Deliver O(columns) responsive column allocation (`render.allocate_columns`), raw register copying (`buf.yank` / `devon.yank`), and exhaustive offline contract verification for 500-row 0-write diffing, mark preservation, ownership-tiered `modifiable` recovery (Q4 / render half of Scenario D), and async guards.

**Independent Test**: Run `NVIM_BIN=nvim sh tests/run.sh tests/test_render_buf_guard.lua`; verify unchanged `b:changedtick` on 500-row no-op renders, preserved foreign extmarks/named marks on 1-row UTF-8 edits, denied identical docs on `borrowed_readonly`, exact `modifiable` restoration after injected write failure, responsive column drops (`+N cols`), raw `yank()`, and genuine fast-event `guard.schedule` delivery.

### Tests for User Story 2

- [X] T014 [P] [US2] Write offline headless contract suite in `tests/test_render_buf_guard.lua` covering Scenario D ownership rows (including denied identical docs on `borrowed_readonly`, three-call retention sequence `buf.attach(b, "borrowed_readonly") -> buf.attach_decor(b, decor_ns) -> buf.detach(b, decor_token)` asserting `render.apply` STILL errors on a modifiable borrowed buffer with 0 mutations and 0 theme init, both non-owned reverse-detach transitions — detaching the last `borrowed_readonly` token OR the `lent_display` writer BEFORE the final `decor_ns` token — asserting intermediate `buf.record(b).mode == nil` and `render.apply` refusal before theme init followed by restored unregistered writable behavior after final `decor_ns` detach, rejected `buf.attach(caller_buf, "owned_display", { ns = ns })` on an unregistered caller buffer preserving `caller_buf` untouched, decoration-only sequence `buf.attach_decor(unreg_buf, decor_ns)` asserting `render.apply` errors before theme init and reverts to unregistered writable rules after final `decor_token` detaches, owned-scratch writer claim/release/re-claim across `buf.create_scratch` -> `buf.attach` -> `buf.detach` -> `buf.attach` -> `buf.destroy`, dual-namespace `buf.attach(bufnr, "lent_display", { ns = writer_ns })` + `buf.attach_decor(bufnr, decor_ns)` with missing-`ns` error, same- and different-`ns` duplicate-writer rejection, conflicting-mode error, token-scoped idempotent `buf.detach`, and `render.apply` rejecting `decor_ns` before theme init or mutation, unregistered writable/locked buffers, no-op/extmark-only lock instrumentation, injected write failure restoration), 500-row unchanged `b:changedtick`, same-row foreign extmarks & named marks preservation, structural splices, caller-built `DevonSpan` `{ [1] = start_byte, [2] = end_byte, hl = DevonHl, priority? = integer }` with multibyte UTF-8 text + leading padding, stale ticks, empty docs, committed 1-based `DevonSelectionSource` (`id_at`/`item_at`), `allocate_columns` drops (`+N cols`), 3-way `buf` attachment/undo/namespace isolation, `yank()` without clipboard reads, separate `guard:next()`/`guard:cancel()` invalidation (`is_current(t1) == false`) vs. independent `DevonCancelToken:cancel()`/`is_cancelled()`/`on_cancel` tests, coalescing, client-filtered `close_all()`, and a self-contained one-shot `vim.uv.new_async` fast-event test (no `US4` dependency)

### Implementation for User Story 2

- [X] T015 [P] [US2] Implement pure O(columns) `allocate_columns(columns, raw_widths, avail_width, opts?)` over pre-measured display widths (respecting `width`/`max_width`, `min_width`, `priority`, and `flex`, returning `{ visible, hidden_count, widths }`) in `lua/devon/render.lua`
- [X] T016 [P] [US2] Implement `buf.yank(text, opts?)` in `lua/devon/buf.lua` writing raw text to `"` by default and `opts.register` only when explicitly requested, never mutating `vim.o.clipboard` or querying `+`/`*`
- [X] T017 [US2] Wire public `yank` lazily to `buf.yank` and verify Layer 0 `experimental` feature flags in `lua/devon/init.lua`, then run `tests/test_render_buf_guard.lua` via `tests/run.sh`

**Checkpoint**: `US1` and `US2` pass independently — complete Layer 0 substrate verified with 0-write no-op renders and strict 3-way buffer ownership.

---

## Phase 5: User Story 3 — Unified Window Engine, Chrome Ladder, Shared Actions & 2-Pane Layout (Priority: P2)

**Goal**: Deliver Layer 1 `chrome`, `win` (`popup`/`split`), `actions` (`help`), and 2-pane responsive `layout` (`DevonPane` + `DevonWidget`) honoring reversible `close()`/`q` (Q1), atomic external `WinClosed` + `:only` hand-back (Q2), silent `fits = false` preflight + rollback (Q5), split hide parking, `winfixbuf` `BufEnter` revalidation, and `maparg`/`mapset` safe restoration (Scenarios A, B, and actions half of D).

**Independent Test**: Run `NVIM_BIN=nvim sh tests/run.sh tests/test_win_chrome_actions_layout.lua`; verify 2-pane `float`/`split` console lifecycle, `q`/reopen with retained buffers & widgets, external `:close`/`<C-w>c`/`:only`/`:tabclose`, `fits = false` silent decline & pane-2 rollback, L0–L5 chrome + fit rescue, `winid`-preserving split hide, and both shared-buffer `actions` detach orders.

### Tests for User Story 3

- [X] T018 [P] [US3] Write window, geometry, and chrome contract tests in `tests/test_win_chrome_actions_layout.lua` covering `float`/`split` idempotent `open()`, constrained/injected-rectangle boundaries (`1×1` borderless fit rescue opens cleanly vs. `0`-axis `fits = false` silent `nil` decline with 0 resource & notification deltas, while ordinary `40×12` floats keep configured border), L0–L5 chrome levels, native `title`/`footer` highlight arrays, escaped `winbar`, overflow counters (including coalesced `CursorMoved` bordered-float footer counter `12/80` updating on cursor move and clearing when content fits), `role = "code"`/`inherit` isolation (including an `owned_display` buffer displayed with `win_opts = "inherit"` suppressing baseline `win_opts`/`winfixbuf` while keeping focus `winhighlight` separate from `role = "code"`), split parking/restoration preserving `winid` (including closing `parked_split.anchor_win` while hidden with another ordinary window still present and asserting `win:show() == true` restores beside the surviving window with `winid` preserved) plus safe `false` no-op on a tabpage's sole ordinary split (verified in both single-tab and two-tab topologies), modal focus ownership, and successful/failed/user-pinned/`BufEnter`-redirected `set_buf` swaps
- [X] T019 [P] [US3] Implement pure `chrome.fit` (L0–L5 degradation ladder), `chrome.apply` (native bordered float `title`/`title_pos`/`footer` chunks with ordered highlight arrays and coalesced buffer-local `CursorMoved` overflow position counter `12/80` clearing when content fits vs. borderless/split `%`-escaped `winbar` using last remapped group, 1-row omission, overflow-only `%l/%L`/`%P`), coalesced `WinEnter` `chrome.set_focus` (skipping `role = "code"`), and ownership-checked `chrome.restore` in `lua/devon/chrome.lua`; implement the fields defined in `data-model.md` §5, Chrome Degradation Ladder (`ChromeFitResult.level`, `ChromeFitResult.left`, `ChromeFitResult.center`, `ChromeFitResult.right`, `ChromeFitResult.omit_winbar`)
- [X] T020 [US3] Extend `tests/test_win_chrome_actions_layout.lua` with Scenario A (both `float` and `split` modes: caller-rendered custom `DevonWidget` claiming its writer grant via `buf.attach`/`ctx.on_dispose` -> `buf.detach`, rendering a sentinel line via `render.apply()`, and verifying the sentinel text after initial `open()` and after reversible `close()`/`q` + reopen; external `:close`/`<C-w>c`, separate reopen AND destroy races before deferred sibling cleanup drains with retiring siblings still closing safely and exact `on_close()` delta assertions, live `:only` sole-ordinary hand-back in both single-tab and two-tab topologies verifying the affected tabpage stays open with window count `== 1`, buffer hand-back, released `winfixbuf`, and `on_close` count, `:tabclose`, expected relayout closes, immediate public closed state, client-scoped `close_all()` from closed state, per-window views, `DevonWidget` identity & callback counts, 3-tier orientation precedence including caller-supplied partial/full `breakpoints` overrides, explicit-sum 2-pane thresholds, built-in `96`/`60`/`20` aggregate defaults + `hysteresis = 4` across all `DevonPaneSpec.size` shapes `number`/`{ min }`/`{ cells }`/`{}`/`{ max }`/`{ ratio }`/`"auto"`/`nil`, `40×12` float vs. split `single` expectations, global `VimResized`/`WinResized` `v:event.windows` triggered from outside pane buffers, ordinary-window `E444` counts with floats present, reserved `root` error), Scenario B (all-pane preflight + `1×1` vs. `0`-axis constrained rectangle + injected pane-2 rollback), and Scenario D shared-buffer actions (both explicit `opts.winid` and two-argument buffer-default `actions.attach(bufnr, specs)` dispatch across two windows, explicit-over-default precedence, duplicate default rejection, atomic rejection of conflicting `nowait` values across shared subscribers leaving the existing mapping intact, both detach orders, local Lua callback + string RHS `mapset` restoration, inherited/absent global exposure, later replacement preservation, committed core `DevonActionCtx` fields only, and `actions.attach(...):open_help()` returning a live `DevonWin`)

### Implementation for User Story 3

- [X] T021 [US3] Implement synchronous `float`/`split` window handles, downward `guard.register_instance`, preflight `fits = false` silent `nil` decline (before theme/watchers), idempotent `open()`, `winid`-preserving `update()` and temporary `hide() -> boolean`/`show() -> boolean` (parking non-last splits in hidden borderless non-focusable structural floats; returning `false` as a safe no-op whenever a split is the sole ordinary window in its tabpage with no ordinary sibling to anchor parking; falling back in `show()` to a surviving ordinary window in the same tabpage if `parked_split.anchor_win` became invalid while hidden, preserving `winid` and returning `true`, or returning `false` if none remains), reversible physical `close()` + editable locking, and Devon-initiated sole-tab ordinary-window `E444` replacement in `lua/devon/win.lua`; implement the fields defined in `data-model.md` §1, `WindowHandle` (`WindowHandle.mode`, `WindowHandle.state`, `WindowHandle.winid`, `WindowHandle.parked_split`, `WindowHandle.parked_split.anchor_win`, `WindowHandle.parked_split.direction`, `WindowHandle.parked_split.size`, `WindowHandle.bufnr`, `WindowHandle.attachment`, `WindowHandle.role`, `WindowHandle.style`, `WindowHandle.registry_id`)
- [X] T022 [US3] Complete `set_buf` (with `pcall`-safe `winfixbuf`, borrowed-code UI release, user-pinned window refusal, and post-`BufEnter` `winid`/actual-`bufnr`/ownership revalidation), `focus`, `set_chrome`, `scroll`, handle accessors, and ownership-checked `(tabpage, winid)` modal focus unwinding on close/destroy in `lua/devon/win.lua`; implement the fields defined in `data-model.md` §1, `WindowHandle` (`WindowHandle.chrome_owner`, `WindowHandle.origin`, `WindowHandle.origin.tabpage`, `WindowHandle.origin.winid`)
- [X] T023 [US3] Implement atomic duplicate `(mode, key)` and conflicting `nowait` validation against existing slots before modifying any keymaps, single dispatcher closure per `(bufnr, mode, lhs)` recording `ActionSlot.nowait` with per-window `subscribers[winid]` and omitted-`opts.winid` buffer-default fallback `subscribers[0]` (explicit `subscribers[cur_win]` taking precedence over `subscribers[0]`, duplicate default slot rejected, dispatch passing live `ctx.winid = nvim_get_current_win()`), `nvim_buf_call` `maparg(..., false, true)` snapshotting, active-window committed 1-based `DevonSelectionSource` (`id_at`, `item_at`) dispatch into core `DevonActionCtx` (`id`, `item`, `count`, `pane`, `bufnr`, `winid`, `widget`, `layout`) — deferring Candidate Pool `ctx.ids` / `ctx.col_id` runtime population until promoted by a named consumer issue — returned `DevonActionsHandle` exposing both `:detach()` and bound `:open_help() -> DevonWin`, last-subscriber `live.buffer == 1 and live.callback == dispatcher` verification with `mapset` local restoration or global re-exposure, `nowait = false` default, configurable `g?` (code default opt-out), styled `hints()`, and clamped multi-column module `actions.open_help()` float in `lua/devon/actions.lua`; implement the fields defined in `data-model.md` §1, `Actions` / `ActionSlot` / `DevonActionEntry` (`Actions.slots`, `ActionSlot.dispatcher`, `ActionSlot.nowait`, `ActionSlot.saved`, `ActionSlot.subscribers`, `DevonActionEntry.winid`, `DevonActionEntry.source`, `DevonActionEntry.pane`, `DevonActionEntry.widget`, `DevonActionEntry.layout`, `DevonActionEntry.specs`) and teardown verification (`live.callback`)
- [X] T024 [US3] Implement `layout.new()` (rejecting reserved `root`, downward `guard.register_instance`), pane lookup/focus/switch/cycle, `orientation` events, 3-tier fit-driven orientation thresholds (`Layout.breakpoints` per-axis overrides > summed explicit per-pane minimums from `number`/`{ min }`/`{ cells }` + border/chrome overhead > built-in 2-pane aggregate defaults `96`/`60`/`20` whenever either pane lacks `min` and `cells`, including `{}`, `{ max }`, `{ ratio }`, `"auto"`, and `nil`) + uniform asymmetric `hysteresis = 4`, all-visible-pane preflight (`false` silent decline on `fits = false`, `true` on open/already-open, pane-1 rollback on pane-2 failure, propagating genuine config errors), and single coalesced global layout augroup (`VimResized`, `WinResized` inspecting every copied `vim.v.event.windows` ID, `WinEnter`, `WinClosed` — registered WITHOUT `buffer = bufnr` so external window resizes/closes are captured and filtered by member `winid`s, while any buffer-local autocmds use `buffer = bufnr`) in `lua/devon/layout.lua`; implement the fields defined in `data-model.md` §1, `Layout`, and §4, Orientation (`Layout.state`, `Layout.mode`, `Layout.orientation_req`, `Layout.orientation_actual`, `Layout.breakpoints`, `Layout.breakpoints.horizontal`, `Layout.breakpoints.horizontal.cols`, `Layout.breakpoints.horizontal.lines`, `Layout.breakpoints.vertical`, `Layout.breakpoints.vertical.cols`, `Layout.breakpoints.vertical.lines`, `Layout.hysteresis`, `Layout.panes`, `Layout.pane_order`, `Layout.focused_pane`, `Layout.relayout_gen`, `Layout.resize_augroup`, `Layout.listeners`, `Layout.registry_id`, `DevonPaneSpec.size`, `DevonPaneSpec.size.min`, `DevonPaneSpec.size.cells`, `DevonPaneSpec.size.ratio`, `DevonPaneSpec.size.max`)
- [X] T025 [US3] Implement `DevonPane` API (creating owned scratch buffers via `buf.create_scratch()` with `text_writer = nil` so mounted caller-rendered `DevonWidget:attach(ctx)` can claim/release its exclusive writer grant cleanly via `buf.attach`/`ctx.on_dispose` -> `buf.detach`), per-window `winsaveview()`/`winrestview()` preservation, `DevonWidget` mount/rebind (`on_dispose` + `detach` before `attach` on binding changes; `on_resize` on same-binding resize), `on_pane_rebind`, `DevonSelectionSource` bridge, and checked `set_buf`/`set_chrome`/`scroll` delegation in `lua/devon/layout.lua`; implement the fields defined in `data-model.md` §4, Pane identity (`DevonPaneState.bufnr`, `DevonPaneState.attachment`, `DevonPaneState.widget`, `DevonPaneState.attachment_gen`, `DevonPaneState.winid`, `DevonPaneState.is_visible`)
- [X] T026 [US3] Complete reversible `close()`/`q`, unexpected `WinClosed` (`tonumber(ev.match)` vs. `expected_winids`, immediate logical closure, private `retiring_winids`, generation-safe `vim.schedule` sibling cleanup that closes only stale retiring windows without harming windows created by an intervening `open()` or erroring after an intervening `destroy()`, once-only `on_close()`, external `:only` sole-ordinary-window in-place hand-back within the affected tabpage even when other tabpages exist), and permanent `destroy()` (from open OR closed state, running `widget:destroy()` once, deleting owned buffers/augroup, unregistering from `guard`) in `lua/devon/layout.lua`; implement the fields defined in `data-model.md` §1, `Layout`, and §4, lifecycle state machine (`Layout.state`, `Layout.expected_winids`, `Layout.retiring_winids`, `Layout.relayout_gen`, `Layout.registry_id`)
- [X] T027 [US3] Wire lazy `win`, `popup`, `split`, `chrome`, `actions`, `help`, and `layout` façades in `lua/devon/init.lua`, verify client-scoped and default `close_all(opts?)` through the public API, and run `tests/test_win_chrome_actions_layout.lua` via `tests/run.sh`

**Checkpoint**: `US1`–`US3` pass independently — full Layer 0 + Layer 1 2-pane console substrate operational with zero Layer 1 -> Layer 2 or Layer 1 -> Layer 3 imports.

---

## Phase 6: User Story 4 — Experimental Headless Grid Harness & `preview` Non-Blocker Proof (Priority: P2)

**Goal**: Deliver `experimental` `devon.testing` (two-redraw `testing.grid()`, extmark snapshots, `with_size()`, one-shot `vim.uv.new_async` `run_fast_event()`) and prove `DevonPane` + `DevonWidget` supports `owned -> borrowed -> owned` buffer swaps and remote scrolling for `v0.2.0` `preview.follow`.

**Independent Test**: Run `NVIM_BIN=nvim sh tests/run.sh tests/test_testing_grid_preview.lua`; verify repeatable `testing.grid()` screen captures across all 7 resolutions (`40×12`–`320×80`), wide/combining cell fidelity, genuine fast-event delivery, and clean `owned -> borrowed_readonly -> owned` `pane:set_buf()` + `pane:scroll()` preview proof.

### Tests for User Story 4

- [X] T028 [P] [US4] Write offline headless tests in `tests/test_testing_grid_preview.lua` asserting repeatable `testing.grid()` borders/titles/chrome/content cells across all 7 sizes (`40×12`, `60×20`, `80×24`, `70×55`, `120×40`, `220×65`, `320×80`), wide/combining text and spaces, `with_size` exception cleanup, sorted `extmarks` last-group semantics, genuine `run_fast_event` delivery, and an `owned -> borrowed_readonly -> owned` preview `DevonWidget` proof (`pane:set_buf` + `pane:scroll` preserving borrowed buffer text/options/folds/undo and restoring Devon chrome)

### Implementation for User Story 4

- [X] T029 [P] [US4] Implement `grid` (draining scheduled work, issuing two full `redraw!` passes, sampling 1-based `screenstring` keeping spaces/combining chars and empty continuation `""` as zero bytes), `buffer_lines`, sorted `extmarks` (noting last-group query semantics), zero-creation `count_hl_groups`, `count_autocmds`, and `pcall`-restoring `with_size` in `lua/devon/testing.lua`
- [X] T030 [US4] Implement `run_fast_event(fn)` in `lua/devon/testing.lua` using a one-shot `vim.uv.new_async` handle closed cleanly on success and error, verifying `vim.in_fast_event() == true` inside callback and `false` after `guard.schedule`
- [X] T031 [US4] Expose lazy `testing` in `lua/devon/init.lua`, finalize exact `features` membership per [contracts/layer3-entrypoint-and-testing.md](contracts/layer3-entrypoint-and-testing.md) (`stable = {}` and `experimental = { render = true, buf = true, guard = true, win = true, layout = true, chrome = true, actions = true, testing = true, ["testing.grid"] = true }`), and run all four suites through default `tests/run.sh`; implement the fields defined in `data-model.md` §1, `Entrypoint` (`Entrypoint.features.stable`, `Entrypoint.features.experimental`)

**Checkpoint**: All four user stories (`US1`–`US4`) pass offline via `tests/run.sh`.

---

## Phase 7: Polish, Static Audits & Spike Qualification

**Purpose**: Run static governance/layering audits and collect tiered verification evidence independently (using isolated processes and scratch directories when running concurrently).

- [X] T032 [P] Audit `lua/devon/init.lua` and the 12 other planned Lua files for module budget (11 core + 1 experimental + 1 type-only), 44 LuaCATS declarations (`DevonWin`, `DevonActionsHandle`, plus type-only `DevonHandle` in `v0.0.x`), 21 `Devon*` tokens, strict downward imports (zero `L1 -> L2` and zero `L1 -> L3`), portable buffer-local autocmds (`buffer`, never `buf`, never mixed with `pattern`) vs. global layout/window watchers (no `buffer` filter), zero `plugin/` files, zero global UI hijacking/network/subprocesses/polling timers, and all 6 DESIGN anti-patterns; run `stylua --check .` (v2.1.0) plus tracked-path, UTF-8/LF/newline, Markdown link/anchor, bilingual parity, and `git diff --check` gates from `.github/workflows/ci.yml`
- [X] T033 [P] Run `sh -n` and executable-mode (`test -x`) checks individually in a one-file-per-invocation loop across `tests/run.sh`, `.githooks/pre-commit`, `.githooks/commit-msg`, and `.githooks/pre-push`
- [X] T034 [P] Run the CI `smoke_require.lua` fixture from `.github/workflows/ci.yml` and `tests/run.sh` under `unshare -rn` on pinned Neovim `0.11.0`, `0.12.0`, and `0.12.6`, exercising the 6 resolution classes, `notermguicolors`, and `ambiwidth=double` (`"unicode"` & `"nerd"`), recording exact commands, versions, and results
- [X] T035 [P] Qualify experimental `devon.testing.grid()` captures separately via `tests/test_testing_grid_preview.lua` on `0.11.0`, `0.12.0`, and `0.12.6` at all 7 concrete sizes (`40×12`, `60×20`, `80×24`, `70×55`, `120×40`, `220×65`, `320×80`)
- [X] T036 [P] Exercise or record availability of the distinct `0.12` attached local stdio UI row (`require("vim._core.ui2").enable({})` + `cmdheight = 0` per `specs/001-v0-substrate-spike/research.md` D1) on `0.12.0` and `0.12.6`, recording UI attachment and exact Neovim versions
- [X] T037 [P] Record separate keyboard-only PTY/SSH results (`mouse = ""`) per `specs/001-v0-substrate-spike/quickstart.md`, covering clipboard-free `yank()` and applicable terminal input behavior (explicitly noting Layer 2 `prompt` paste/`<CR>` arrives in `v0.1.0`)
- [X] T038 [P] Exercise the standalone no-`setup()` custom `DevonWidget` console and the unpinned `azalea.nvim` host bridge (both standalone-before-host and host-before-client load orders) per `specs/001-v0-substrate-spike/quickstart.md`, reporting standalone and host results separately with exact revisions or unavailable reasons
- [X] T039 Summarize `SC-001`–`SC-005` against `specs/001-v0-substrate-spike/spec.md` across all four reporting tiers in `specs/001-v0-substrate-spike/quickstart.md` (`pass` / `fail` / `unavailable` with exact command, Neovim version, and reason, keeping Phase 0 native probes distinct from Devon implementation runs)

---

## Dependencies & Execution Order

### Phase Dependencies

- **Phase 1 (Setup)** (`T001`–`T003`): No dependencies — starts immediately.
- **Phase 2 (Foundational)** (`T004`–`T007`): Depends on Phase 1 — BLOCKS all user stories.
- **Phase 3 (`US1` MVP)** (`T008`–`T013`): Depends on Phase 2 (`T004`, `T005`, `T007`). Delivers production `render.apply()` so `tests/test_entrypoint_theme.lua` and CI `smoke_require.lua` pass before `US2`–`US4`.
- **Phase 4 (`US2`)** (`T014`–`T017`): Depends on Phase 3 (`T012`, `T013`).
- **Phase 5 (`US3`)** (`T018`–`T027`): Depends on Phase 4 (`T017`, plus Layer 0 `theme`, `style`, `text`, `render`, `buf`, `guard`).
- **Phase 6 (`US4`)** (`T028`–`T031`): Implementation `T029`–`T030` only needs Layer 0 (`guard`), while executing `T028` and `T031` requires completed `US3` (`T027`).
- **Phase 7 (Qualification)** (`T032`–`T039`): Depends on `T031`; `T032`–`T038` run concurrently in isolated processes/scratch dirs, followed by `T039`.

### Same-File Serialization Rules

- `lua/devon/guard.lua`: `T006` → `T007`
- `lua/devon/theme.lua`: `T009` → `T011`
- `lua/devon/render.lua`: `T012` → `T015`
- `lua/devon/init.lua`: `T013` → `T017` → `T027` → `T031`
- `lua/devon/win.lua`: `T021` → `T022`
- `lua/devon/layout.lua`: `T024` → `T025` → `T026`
- `lua/devon/testing.lua`: `T029` → `T030`
- `tests/test_win_chrome_actions_layout.lua`: `T018` → `T020`
- `tests/run.sh`: Single owner (`T003`) for the entire feature

### Parallel Execution Examples

```text
# Phase 1 & 2 parallel slices:
T002 (lua/devon/types.lua) || T003 (tests/run.sh)
T004 (lua/devon/text.lua)  || T005 (lua/devon/buf.lua) || T006 (lua/devon/guard.lua) -> T007

# User Story 1 (MVP) parallel slice:
T008 (tests/test_entrypoint_theme.lua) || T009 (lua/devon/theme.lua) || T010 (lua/devon/style.lua)
  -> T011 (theme icons) & T012 (lua/devon/render.lua) -> T013 (lua/devon/init.lua + MVP checkpoint)

# User Story 2 parallel slice:
T014 (tests/test_render_buf_guard.lua) || T015 (render.allocate_columns) || T016 (buf.yank) -> T017

# User Story 3 parallel slice:
T018 (tests/test_win_chrome_actions_layout.lua part 1) || T019 (lua/devon/chrome.lua)
  -> T020 (test part 2) || (T021 -> T022 win.lua -> T023 actions.lua -> T024 -> T025 -> T026 layout.lua) -> T027

# User Story 4 parallel slice:
T028 (tests/test_testing_grid_preview.lua) || T029 (lua/devon/testing.lua) -> T030 -> T031
```

---

## Implementation Strategy

### MVP First (User Story 1 Only — `T001`–`T013`)

1. Complete Phase 1 (`T001`–`T003`) and Phase 2 (`T004`–`T007`).
2. Complete Phase 3 (`T008`–`T013`).
3. **STOP and VALIDATE**: Run `tests/test_entrypoint_theme.lua` and CI `smoke_require.lua` to confirm zero-side-effect loading, 21 lazy `Devon*` tokens, Scenario C `setup()` semantics, and production `render.apply()`.

### Incremental Delivery

1. `T001`–`T013` → Verified MVP (`US1`: pure entrypoint, lazy theme, icons, style, first-render patcher).
2. `T014`–`T017` → Verified full Layer 0 (`US2`: O(columns) allocator, raw `yank`, exhaustive diff/ownership/guard suite).
3. `T018`–`T027` → Verified Layer 1 2-pane console (`US3`: `win`, `chrome`, `actions`, responsive `layout` with reversible/external close & `fits = false` preflight).
4. `T028`–`T031` → Verified experimental `testing.grid()` + `preview.follow` non-blocker proof (`US4`).
5. `T032`–`T039` → Full static audit and 4-tier qualification sign-off before opening `v0.1.0` (`api_level = 1`) widget implementation.

---

## Phase 8: Convergence

- [X] T040 Observe native live buffer switches (`BufWinEnter` / `BufEnter`) on open `DevonWin` handles in `lua/devon/win.lua` (and synchronize owning `DevonPane` bindings in `lua/devon/layout.lua`) so running `:buffer B` inside an open borrowed `role = "code"` split releases the old borrow/editable binding and acquires `borrowed_readonly` protection on the newly displayed buffer immediately, with standalone and layout regressions in `tests/test_win_chrome_actions_layout.lua` per `US2/AC3`, `FR-006`, `FR-007` (partial)
- [X] T041 Fix `restore_mapping()` in `lua/devon/actions.lua` so replacing only the simplified alias (`<Tab>`, `<NL>`, `<CR>`) of a control-key action (`<C-I>`, `<C-J>`, `<C-M>`) still restores or removes the primary control-key mapping on final `detach()` without leaving a zero-subscriber dead dispatcher and while preserving the replacement on the simplified alias, with regressions for all three alias pairs in `tests/test_win_chrome_actions_layout.lua` per `US3/AC3`, `FR-009` (partial)
- [X] T042 Fix `:only` sole-ordinary-window hand-back in `lua/devon/layout.lua` so `close_layout()` passes `tabpage`, `host_buf`, and `handle.applied_options.winfixbuf`-verified `devon_owned_pin`, deferred `retire()` detects intervening `OptionSet` (`winfixbuf`) user re-pinning before clearing pins/swapping buffers, and retirement releases recorded `handle.applied_options` cleanly instead of leaking applied UI options or blindly clobbering `winfixwidth`/`winfixheight`, with regressions in `tests/test_win_chrome_actions_layout.lua` per `FR-010`, `plan: Clarified Q2` (partial)
- [X] T043 Fix modal split focus unwinding in `close_native()` (`lua/devon/win.lua`) so a `WinEnter` callback redirecting focus to a different window displaying the same buffer as Neovim's native split-close fallback is detected and never overridden back to `origin`, with a modal-split same-buffer regression in `tests/test_win_chrome_actions_layout.lua` per `FR-007`, `spec: Edge Cases (modal close)` (partial)
