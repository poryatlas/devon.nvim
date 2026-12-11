# Implementation Plan: v0.1.0 Frozen Core Substrate, Visual Polish, and Multi-Resolution Base UI (`api_level = 1`)

**Branch**: `feat/v0.1-base-ui` (`002-v01-base-ui`) | **Date**: 2026-12-10 | **Spec**: [spec.md](spec.md)

**Input**: Clarified feature specification from [spec.md](spec.md) (including `Session 2026-12-10` Clarifications Q1–Q5), anchored to [PRD.md](../../docs/PRD.md), [DESIGN.md](../../docs/DESIGN.md), [ROADMAP.md](../../docs/ROADMAP.md#v010), [constitution.md](../../.specify/memory/constitution.md) (`v1.0.2`), and the completed substrate spike [001-v0-substrate-spike](../001-v0-substrate-spike/plan.md).

## Summary

Freeze Devon.nvim's Layer 0 and Layer 1 core substrate at `api_level = 1`, ship the five committed Layer 2 core widgets (`table`, `tree`, strip-only bounded `log`, paste-safe float/embedded `prompt`, Cancel-default `confirm`), ship Layer 3 host APIs (`init`, `status`, `health`) plus `:help devon` (`doc/devon.txt`), and qualify all four verification tiers (offline headless across `0.11.0`/`0.12.0`/`0.12.6` + 6-point multi-resolution matrix, dedicated `0.12` `ui2` + `cmdheight = 0` attached-UI row, experimental `testing.grid()` snapshots, real local Python `pty` same-burst paste/completion/`yank()` fixtures, and a preserved dual standalone/simulated-`azalea.nvim` level-1 console fixture).

The 18 core modules keep cross-layer dependencies downward. Layer 0 shares a private row engine in `render.lua`. Layer 1 provides temporary pane takeover (`pane:_takeover`) and binding-scoped right chrome in `layout.lua`, and restores eligible modal focus after external closure in `win.lua`. Widget behavior stays in Layer 2 and host integration stays in Layer 3.

## Technical Context

**Language/Version**: Native Neovim Lua (LuaJIT 5.1) targeting **Neovim >= 0.11.0** (`0.11.0`, `0.12.0`, `0.12.6`), plus Python 3 standard-library `pty` test driver (`tests/run_pty.py`) and POSIX shell runner (`tests/run.sh`)

**Primary Dependencies**: Zero third-party runtime dependencies (built-in Neovim Lua & Vim APIs only; Python `pty`/`termios`/`select` used strictly in test fixtures)

**Storage**: In-memory per-process singleton registries (`theme`, Layer 0 `guard` lifecycle registry, Layer 3 `status` MRU progress store) and per-buffer/per-widget state tables (zero disk or network I/O)

**Testing**: Offline deterministic headless runner (`tests/run.sh`) under network isolation (`unshare -rn` / `sudo-netns`) across `0.11.0`/`0.12.0`/`0.12.6`, dedicated attached-UI `0.12` `ui2` + `cmdheight = 0` RPC driver (`tests/test_ui2_driver.lua`), experimental `testing.grid()` snapshots, real local PTY harness (`tests/run_pty.py`), preserved dual standalone/host level-1 console fixture (`tests/fixture_level1_console.lua`), StyLua (`stylua.toml`), and POSIX `sh -n`

**Target Platform**: Linux & macOS Neovim terminals over local TTY and keyboard-only SSH (`mouse = ""`, 16-color `notermguicolors` & truecolor, `ambiwidth = "single"` & `"double"`, `40×12` to `320×80`)

**Project Type**: Native Neovim Lua UI kernel library (`require("devon")`, no top-level `plugin/`)

**Performance Goals**: `0` buffer text writes (`b:changedtick` unchanged) on no-op 500-row `table`/`tree` render and on multi-window focus switches; 1-row cell isolation preserving unrelated extmarks/named marks; O(columns) responsive column allocation; `<= 1` coalesced widget render per event-loop tick; `<= 1` throttled `on_status_change` per `100` ms; zero idle timers or background polling

**Constraints**: Exactly **18** committed core public modules in `v0.1.0` (`<= 20` cap at `v1.0.0`, alongside type-only `types.lua` and `experimental` `testing.lua`); **14** `features.stable` + **2** `features.experimental` capability keys; **21** canonical `Devon*` tokens (`<= 24` cap); **14** icon slots (`<= 20` cap); `zindex < 100`; `buffer` (never `buf`, never mixed with `pattern`) in buffer-local autocmds; strict downward layering (`L3 -> L0`, `L2 -> L1 -> L0`, zero `L1 -> L2`, zero `L0 -> L1/L2`); zero global UI/option hijacking; `doc/tags` untracked

**Scale/Scope**: Complete `v0.1.0` (`api_level = 1`) milestone delivering 7 new committed core modules (`table`, `tree`, `log`, `prompt`, `confirm`, `status`, `health`), 5 surgical Layer 0/1 substrate hooks (`theme`, `render`, `layout`, `win`, `types`), `init.lua` promotion to `api_level = 1`, `doc/devon.txt`, and 4-tier offline/UI2/PTY/host qualification gates (strictly deferring all `v0.2.0` Committed, Candidate Pool, and Candidate Profile features)

## Constitution Check

*GATE: Evaluated before Phase 0 research and re-checked after Phase 1 design against [constitution.md](../../.specify/memory/constitution.md) (`v1.0.2`) and Clarifications Q1–Q5.*

| Gate / Principle | Pre-Design | Post-Design | Verification Mechanism & Current Evidence Status |
| --- | --- | --- | --- |
| **I. Zero-Dependency Native Kernel & Size Budget** | PASS | PASS | Zero third-party deps; zero `plugin/`; **18** committed core modules (`<= 20` cap) achieved by placing the private row engine inside Layer 0 `render.lua`; **21** `Devon*` tokens (`<= 24`); **14** icon slots (`<= 20`); pure `require("devon")`, `has()`, `text.compile`, `text.fit`, `status()`, and `status_items()`; `buffer` only in buffer-local autocmds. *Evidence*: Static budget & layering verified in design; runtime CI awaits implementation. |
| **II. Global UI, Terminal & SSH Isolation** | PASS | PASS | Read-only `vim.o.winborder` chain; explicit `border` on every float; `zindex < 100` (`layout=50 < prompt=60 < confirm=70 < help=80`); zero `vim.ui.*`/`vim.notify` overrides; dynamic `vim.notify` fallback in `status.lua`; `nowait = false` default; no `<leader>` or `?` shadowing; `yank()` never queries clipboard; only event-driven one-shot timers (`log` `flush_ms`, `prompt` `debounce_ms`, `status` expiry/throttle), all cancelled on destroy. *Evidence*: Contracts locked; PTY & headless gates await implementation. |
| **III. Real-Text Incremental Rendering & 3-Way Ownership** | PASS | PASS | Primary content uses real buffer lines via `render.apply`. Screen selection publishes on committed paint and clears on failure. Each input version and attachment gets at most one automatic recovery with writer checks at scheduling and delivery. Tables and trees preserve stable IDs and per-window `winsaveview()` with atomic mount preflight (`_can_attach`). Owned logs set `undolevels = -1`, and lent logs use the patcher's writer-grant-guarded undo boundary. Prompts use `owned_editable`, lock on settlement, and register with `guard` for `close_all()`. Headless render-cost and ownership evidence awaits implementation. [Row engine contract](contracts/substrate-freeze.md#row-engine) |
| **IV. Multi-Resolution Craft, Window Stability & Stop Lines** | PASS | PASS | Clamped `DevonSize` across 6-point matrix (`40×12` + constrained fit rescue through `320×80` clamped `max = 180`), `notermguicolors`, and `ambiwidth=double` (`"unicode"` fallback + `"nerd"` advisory checked live on every `:checkhealth devon`); binding-scoped right-chrome composition preserves `actions.hints` alongside `+N cols` ahead of L0–L5 `chrome.fit`; external-close modal focus restoration completes after native close unwinds and before `done()` (protecting chained prompts while preventing background focus theft); all 6 anti-patterns rejected (zero animations, `winblend`, backdrops, scrollbar floats, vertical filler rows, or `%{%v:lua...%}`). *Evidence*: Contracts locked; matrix/grid/UI2 tests await implementation. |
| **V. Paste-Safe, Textlock-Safe & Request-Guarded** | PASS | PASS | Constructors run synchronously on the main loop. Prompt uses `SafeState` and `vim.schedule` for commit, with completion pass-through, live text joining, outside-textlock change delivery, and explicit `i_<C-c>`. Confirm preselects Cancel, settles once, and rejects reserved keys. Log parses and bounds ingress in pure Lua before scheduling one drain, even before its buffer is allocated. Status commits keyed MRU state and a fresh snapshot synchronously in pure Lua. From fast events, `vim.schedule` defers keyless `notify_sink` / `vim.notify`, keyed `WARN+` forwarding, `progress_sink(item)`, throttled `on_status_change`, `User DevonStatus`, and timer arming and cleanup. Timer callbacks enter the main loop through `vim.schedule_wrap` or `guard.schedule`. Store-wide generations guard keyed delivery and expiry. Both status getters remain pure. PTY and headless evidence awaits implementation. |
| **VI. Pull-Driven Evolution & Strict Layering** | PASS | PASS | Strictly acyclic DAG (`L3 -> L0`, `L2 -> L1 -> L0`, zero `L0 -> L1/L2`, zero `L1 -> L2`): row engine lives in `L0 render.lua` with zero upward imports, embedded takeover is a generic Layer 1 `pane:_takeover` lease, `testing`/`testing.grid` stay `experimental`, `has("confirm.preview") == false`, and all `v0.2.0`/Candidate items stay excluded. *Evidence*: Module DAG verified in [data-model.md](data-model.md). |
| **Clarified Q1 — `confirm` `bind` Membership** | — | PASS | `:render()` publishes membership synchronously via `_membership` and `_on_model_change`. A collapsed tree node stays present and cancels only with `cancel_on_hidden = true`. Either `cancel_on` or `bind` can cancel independently. Externally filtered tables pass `cancel_on` alone for backend-deletion semantics. |
| **Clarified Q2 — Embedded `prompt` Pane Takeover** | — | PASS | Generic Layer 1 `pane:_takeover(make_binding, on_lost) -> lease` suspends the widget, actions, and `close_keys` on a visible managed display pane. Reject borrowed, code, hidden, or closed panes at preflight. Rollback and release verify the live binding and any original widget's exclusive writer eligibility before restoration. Loss preserves the successor and leaves the original widget suspended. Cleanup clears the lease and temporary resources. Release returns `true` on restoration or `false` on loss. Loss overrides an accepted prompt commit and yields a single cancellation sequence. [Pane takeover contract](contracts/substrate-freeze.md#pane-attachment-and-takeover) · [Modal events](contracts/layer2-widgets.md#modal-handle-events) |
| **Clarified Q3 — Multi-Window Shared-Buffer Width** | — | PASS | Table and tree use the minimum text width across visible participating windows, with zero text writes on focus change. If every view is hidden or closed, model updates remain synchronous and painting resumes when a visible participant attaches or shows. |
| **Clarified Q4 — `log` `max_queue_bytes` Overflow** | — | PASS | Each retained complete line costs `#line + 1` bytes. Clamp oversized payloads to `max_queue_bytes - 1` at a UTF-8 boundary and evict the oldest lines to stay within the cap. |
| **Clarified Q5 — `progress_sink(item)` Signature** | — | PASS | One-way `progress_sink(item)` receives a fresh normalized `DevonStatusItem` clone on main-loop delivery of a still-current keyed update. Silent expiry leaves the sink idle. |

## Project Structure

### Documentation (this feature)

```text
specs/002-v01-base-ui/
├── spec.md                                   # Clarified v0.1.0 specification (US1–US5, Q1–Q5, FR-001–FR-014, SC-001–SC-006)
├── checklists/
│   └── requirements.md                       # Specification quality checklist (18/18 passing)
├── research.md                               # Phase 0 technical decisions (D1–D7)
├── data-model.md                             # 18-module layering DAG & state machines (RowEngine, Log, Prompt/Lease, Confirm, Status)
├── contracts/
│   ├── substrate-freeze.md                   # Frozen api_level=1 L0/L1 guarantees & 5 minimal surgical hooks
│   ├── layer2-widgets.md                     # Layer 2 contracts: table, tree, log, prompt, confirm
│   ├── layer3-host-and-docs.md               # Layer 3 contracts: init, status, health, doc/devon.txt
│   └── qualification-matrix.md               # 4-tier offline/UI2/grid/PTY/host qualification contracts
├── plan.md                                   # This implementation plan
├── quickstart.md                             # End-to-end validation & verification runbook
└── tasks.md                                  # Phase 2 output (/speckit-tasks — not created by /speckit-plan)
```

### Source Code (repository root)

```text
devon.nvim/
├── .github/workflows/ci.yml                  # Extended CI: 0.11.0/0.12.0/0.12.6 offline + 0.12 ui2/cmdheight=0 + PTY
├── doc/
│   └── devon.txt                             # NEW: Neovim :help devon (API ref + 4 recipes; doc/tags strictly untracked)
├── lua/devon/                                # 18 committed core modules (<= 20 cap) + types.lua + experimental testing.lua (0 plugin/ files)
│   ├── init.lua                              # UPDATED (L3 core): api_level=1, 14 stable + 2 experimental features, setup_opts propagation, lazy façades
│   ├── status.lua                            # NEW (L3 core): keyless/keyed notify, MRU store, (key,gen) expiry, progress_sink(item), pure status()/status_items()
│   ├── health.lua                            # NEW (L3 core): :checkhealth devon (version, isolation, api_level, theme/cterm/ambiwidth diagnostics)
│   ├── types.lua                             # UPDATED (type-only): level-1 widget/setup/sink/handle/context LuaCATS + deferred mark_stale?
│   ├── testing.lua                           # EXISTING (L3 experimental): headless snapshots, grid(), extmarks, with_size, fast-event helper
│   ├── theme.lua                             # UPDATED (L0 core): frozen 21 tokens/3 forms/14 icons + read-only inspect_icons() for live :checkhealth
│   ├── style.lua                             # FROZEN (L0 core): DevonStyle, DevonSize clamps, read-only winborder, zindex<100
│   ├── text.lua                              # FROZEN (L0 core): strictly pure normalize, display_width, compile, fit
│   ├── render.lua                            # UPDATED (L0 core): frozen render.apply/allocate_columns + private _new_row_engine & committed hook
│   ├── buf.lua                               # FROZEN (L0 core): 3-way buffer ownership, with_undo_preserved, yank()
│   ├── guard.lua                             # FROZEN (L0 core): request/cancel tokens, coalesce/batch, fast-event schedule, lifecycle registry
│   ├── win.lua                               # UPDATED (L1 core): frozen unified window engine + external-close modal focus-restore eligibility
│   ├── layout.lua                            # UPDATED (L1 core): frozen 2-pane layout + pane:_takeover lease, detach(ctx), right-chrome contribution
│   ├── chrome.lua                            # FROZEN (L1 core): single title/footer/winbar owner, L0–L5 ladder, fit rescue, focus cue
│   ├── actions.lua                           # FROZEN (L1 core): decoupled actions, active-win dispatch, mapset restore, g? help
│   ├── table.lua                             # NEW (L2 core): stable-ID responsive table façade over render._new_row_engine
│   ├── tree.lua                              # NEW (L2 core): stable-ID collapsible tree façade over render._new_row_engine
│   ├── log.lua                               # NEW (L2 core): strip-only 3-cap streaming log with owned undolevels=-1 & dual-window reader protection
│   ├── prompt.lua                            # NEW (L2 core): paste-safe, textlock-safe float & embedded opts.pane prompt
│   └── confirm.lua                           # NEW (L2 core): Cancel-default confirm (DevonConfirmHandle, cancel_on, bind, v0.2.0 key rejection)
└── tests/
    ├── run.sh                                # UPDATED: offline runner executing v0.0.x regression + v0.1.0 Layer 2/3/matrix suites
    ├── test_entrypoint_theme.lua             # UPDATED: api_level=1 & 14 stable features (preserving require({api=0}) & all v0.0.x behavioral tests)
    ├── test_render_buf_guard.lua             # EXISTING: Layer 0 regression suite (+ private committed/row-engine coverage)
    ├── test_win_chrome_actions_layout.lua    # UPDATED: Layer 1 regression + pane:_takeover, detach(ctx), right-chrome composition, modal focus
    ├── test_testing_grid_preview.lua         # UPDATED: Tier 2 experimental grid snapshots + api_level=1 experimental tier assertion
    ├── test_table_tree.lua                   # NEW: US1 500-row 0-write, 1-cell isolation, +N cols, live selection, 2-win narrowest width, overlays
    ├── test_log.lua                          # NEW: US2 ANSI/\r strip, 3 caps (Q4 oldest eviction), owned undolevels=-1, 2-win reader vs. follow, fast-event
    ├── test_prompt_confirm.lua               # NEW: US3 float/embedded prompt (Q2 takeover), textlock/cancel/chaining, Cancel-default confirm (Q1 bind)
    ├── test_status_health.lua                # NEW: US4 keyless/keyed notify, (key,gen) expiry, Q5 progress_sink(item), pure getters, :checkhealth devon
    ├── test_matrix_host.lua                  # NEW: US5 6-point resolution matrix + notermguicolors + ambiwidth=double + dual standalone/host runner
    ├── fixture_level1_console.lua            # NEW: Preserved level-1 console fixture run identically standalone and under simulated azalea.nvim host
    ├── test_ui2_driver.lua                   # NEW: Tier 1b offline Neovim 0.12 ui2 (attached local stdio RPC UI) + cmdheight=0 qualification driver
    ├── fixture_pty.lua                       # NEW: Neovim TUI scenarios driven by the PTY harness
    └── run_pty.py                            # NEW: Tier 3 real local Python PTY harness (same-burst paste+<CR>, pumvisible <CR>, i_<C-c>, yank())
```

**Structure Decision**: Retain the flat `lua/devon/*.lua` layout specified in [DESIGN.md §5](../../docs/DESIGN.md#module-layout), reaching exactly **18 committed core runtime modules** in `v0.1.0` (11 promoted from `v0.0.x` + 7 new modules: `table`, `tree`, `log`, `prompt`, `confirm`, `status`, `health`), plus `types.lua` (type-only) and `testing.lua` (`experimental`), leaving budget headroom for `preview.lua` (`v0.2.0` Committed -> 19 total) and staying strictly within the `<= 20` public module cap at `v1.0.0`. Housing the private shared row engine inside Layer 0 `render.lua` eliminates duplicate table/tree machinery without adding a 19th public module or introducing any upward dependency.

## Complexity Tracking

No Constitution violations require justification. All 18 committed core modules, 5 minimal Layer 0/1 hooks, and 4 verification tiers comply strictly with Principles I–VI, Clarifications Q1–Q5, and all documented stop lines.
