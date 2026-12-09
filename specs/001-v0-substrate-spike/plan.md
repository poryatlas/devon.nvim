# Implementation Plan: v0.0.x Pre-Release Substrate Spike (`api_level = 0`)

**Branch**: `feat/v0-substrate-spike` | **Date**: 2026-12-07 | **Spec**: [spec.md](spec.md)

**Input**: Clarified feature specification from [spec.md](spec.md) (including `Session 2026-12-07` Clarifications Q1–Q5), anchored to [PRD.md](../../docs/PRD.md), [DESIGN.md](../../docs/DESIGN.md), [ROADMAP.md](../../docs/ROADMAP.md#v00x), and [constitution.md](../../.specify/memory/constitution.md) (`v1.0.2`).

## Summary

Prototype and validate Devon.nvim's shared Layer 0 + Layer 1 substrate, LuaCATS types, pure entrypoint (`api_level = 0`), and experimental headless testing harness (`testing.grid()`) before building Layer 2 widgets or cutting any immutable `v0.1.0` tag. Phase 0 empirical probes across pinned **`NVIM v0.11.0`**, **`NVIM v0.12.0`**, and **`NVIM v0.12.6`** under `unshare -rn` locked exact mechanics for two-redraw headless grid capture, `nvim_get_hl(..., { create = false })` provenance tracking, UTF-8-safe byte-range diffing, split temporary hide via structural float parking, `WinClosed` re-entrancy, `:only` sole-window hand-back, and `maparg`/`mapset` Lua callback restoration.

## Technical Context

**Language/Version**: Native Neovim Lua (LuaJIT 5.1) targeting **Neovim >= 0.11.0** (`0.11.0`, `0.12.0`, `0.12.6`)

**Primary Dependencies**: Zero third-party runtime dependencies (built-in Neovim Lua & Vim APIs only)

**Storage**: In-memory per-process singleton registries (downward lifecycle registry in Layer 0 `guard.lua`) and per-buffer/per-instance tables (zero disk/network I/O)

**Testing**: Offline deterministic headless runner (`tests/run.sh`) via `nvim --headless -u NONE -i NONE --noplugin` under `unshare -rn`, StyLua (`stylua.toml`), and per-file POSIX `sh -n`

**Target Platform**: Linux & macOS Neovim terminals over local TTY and keyboard-only SSH (`mouse = ""`, 16-color & truecolor, `ambiwidth=single` & `ambiwidth=double`)

**Project Type**: Native Neovim Lua UI kernel library (`require("devon")`, no top-level `plugin/`)

**Performance Goals**: 0 buffer text writes (`b:changedtick` unchanged) on no-op 500-row `render.apply()`, O(columns) responsive column allocation over pre-measured widths, <= 1 coalesced render per event-loop tick, zero idle timers/redraws

**Constraints**: `<= 20` public modules at `v1.0.0` (11 core runtime files + 1 experimental runtime file + 1 type-only file in `v0.0.x`), 21 canonical `Devon*` tokens (cap 24), `zindex < 100`, `buffer` (never `buf`) in buffer-local autocmds, strict downward layering (`L3 -> L0`, `L1 -> L0`), zero global option/UI hijacking

**Scale/Scope**: `v0.0.x` substrate spike (`init`, `types`, `testing`, Layer 0 `theme`/`style`/`text`/`render`/`buf`/`guard`, Layer 1 `win`/`chrome`/`actions`/`layout`, plus `stylua.toml` and `tests/run.sh`)

## Constitution Check

*GATE: Evaluated before Phase 0 research and re-checked after Phase 1 design against Constitution `v1.0.2` and Clarifications Q1–Q5.*

| Gate / Principle | Pre-Design | Post-Design | Verification Mechanism & Current Evidence Status |
| --- | --- | --- | --- |
| **I. Zero-Dependency Native Kernel & Size Budget** | PASS | PASS | Zero external deps; no `plugin/`; 11 core + 1 experimental + 1 type-only `.lua` files (`<< 20` cap); 21 `Devon*` tokens; pure `require()`/`has()`/`text.compile`/`text.fit`; `nvim_get_hl(..., { create = false })`; buffer-local autocmds use `buffer` only (global window/layout watchers omit `buffer`). *Evidence*: Native `0.11.0`/`0.12.0`/`0.12.6` probes passed; Devon runtime suite awaits implementation. |
| **II. Global UI, Terminal & SSH Isolation** | PASS | PASS | Read-only `vim.o.winborder` chain; explicit `border` on every float; `zindex < 100`; no `vim.ui.*`/`vim.notify` overrides; `nowait = false` default; `g?` help; `yank()` never queries clipboard; zero network/subprocesses/polling timers. *Evidence*: Contract-locked; runtime/PTY checks await implementation. |
| **III. Real-Text Incremental Rendering & 3-Way Ownership** | PASS | PASS | Layer 0 `render.apply` validates full doc (positional `DevonSpan` `[1]`/`[2]`) + ownership & `text_writer == ns` authorization before theme init or short-circuit; rejects `borrowed_readonly` and unauthorized/decoration-only namespaces even on identical docs; unlocks `modifiable` only on text write for authorized `owned_*`/`lent_display` writers and never toggles on unregistered buffers; minimal UTF-8 byte-range `nvim_buf_set_text` preserves marks/extmarks. *Evidence*: Native `set_text`/`changedtick` probes passed across 3 releases; Devon tests await implementation. |
| **IV. Multi-Resolution Craft, Window Stability & Stop Lines** | PASS | PASS | `DevonStyle` + clamped `DevonSize` + `"ascii"`/`"unicode"`/`"nerd"` (with `getcellwidths()` advisory) + 3 `highlights` forms + `orientation` hysteresis + L0–L5 `chrome.fit` + fit rescue + `winid`-preserving split hide + sole-tab `E444` guard + `:only` hand-back + `maparg`/`mapset` ownership-checked restore; rejects all 6 anti-patterns. *Evidence*: Native 7-resolution grid, `hide`, `WinClosed`, `WinResized`, `winfixbuf`, and `mapset` probes passed across 3 releases. |
| **V. Paste-Safe, Textlock-Safe & Request-Guarded** | PASS | PASS | Synchronous constructors; `guard:next()`/`is_current()` + `DevonCancelToken` + `guard.coalesce` (`batch`) + `vim.in_fast_event()` scheduling (validated via one-shot `vim.uv.new_async`). Layer 2 `prompt`/`confirm`/`log` build on `guard` in `v0.1.0`. *Evidence*: Fast-event probe passed across 3 releases. |
| **VI. Pull-Driven Evolution & Strict Layering** | PASS | PASS | Strict downward DAG: private lifecycle registry placed in Layer 0 `guard.lua` (`L3 -> L0`, `L1 -> L0`, zero `L1 -> L3` or `L1 -> L2` imports); `testing` marked `experimental`; `root` key reserved cleanly. *Evidence*: Architecture verified; static import audit runs in `T032`. |
| **Clarified Q1 — Reversible `layout:close()` / `q` vs. `destroy()`** | — | PASS | `close()`/`q` physically closes windows (`winid = nil`, `is_open() = false`), locks `owned_editable`, retains buffers/widgets/`guard` registration for reopen; `destroy()` and `close_all()` dispose open or closed layouts. *Test*: `tests/test_win_chrome_actions_layout.lua` (Scenario A). |
| **Clarified Q2 — Atomic External Single-Pane Close & `:only`** | — | PASS | Unexpected `WinClosed` (`tonumber(ev.match)`) marks layout closed immediately, finishes sibling cleanup via `vim.schedule`, handles `:only` sole-ordinary hand-back in place, fires `on_close()` once. *Test*: `tests/test_win_chrome_actions_layout.lua` (Scenario A). |
| **Clarified Q3 — Repeated & Empty `setup()` Semantics** | — | PASS | Top-level merge; atomic replacement of `highlights`/`icons`; `setup()`/`setup({})` eagerly initializes 21 tokens + 1 `ColorScheme` autocmd; `setup({ highlights = {} })` withdraws still-owned overrides via `default = true, force = true`. *Test*: `tests/test_entrypoint_theme.lua` (Scenario C). |
| **Clarified Q4 — Ownership-Tiered `render.apply()`** | — | PASS | `borrowed_readonly` and unauthorized/decoration-only namespaces (`ns ~= text_writer`) refused before theme init/mutation even on identical docs; authorized `owned_*`/`lent_display` writers unlock/restore `modifiable` only on text write inside `pcall`; unregistered buffer requires `modifiable == true` without toggling. *Test*: `tests/test_render_buf_guard.lua` (Scenario D) + CI `smoke_require.lua`. |
| **Clarified Q5 — Silent `fits = false` Preflight & Rollback** | — | PASS | Preflight both `popup_opts` and `split_opts` before creating windows/highlights/watchers; `win:open() -> winid \| nil` (live `winid` when open or already open; `nil` on `fits == false`) and `layout:open() -> boolean` (`true` when open or already open; `false` on `fits == false`), with `is_open() == false` and zero resource/notification deltas on decline; rollback pane 1 if pane 2 fails. *Test*: `tests/test_win_chrome_actions_layout.lua` (Scenario B). |

## Project Structure

### Documentation (this feature)

```text
specs/001-v0-substrate-spike/
├── spec.md                                   # Clarified feature specification (US1–US4, Q1–Q5, FR-001–FR-012, SC-001–SC-005)
├── checklists/
│   └── requirements.md                       # Specification quality checklist (10/10 passing)
├── research.md                               # Phase 0 empirical decisions (D1–D7 across NVIM 0.11.0 / 0.12.0 / 0.12.6)
├── data-model.md                             # State machines, ownership matrices, and 0-based vs. 1-based indexing rules
├── contracts/
│   ├── layer0-core.md                        # Layer 0 module contracts (incl. guard lifecycle registry)
│   ├── layer1-windows.md                     # Layer 1 module contracts (reversible close, external close, fits=false, swaps)
│   └── layer3-entrypoint-and-testing.md      # Entrypoint & experimental two-redraw testing contracts
├── plan.md                                   # This implementation plan
├── quickstart.md                             # Offline validation & scenario guide
└── tasks.md                                  # Dependency-ordered tasks (39 tasks across 7 phases; MVP ends at T013)
```

### Source Code (repository root)

```text
devon.nvim/
├── stylua.toml                               # StyLua formatting config (2 spaces, LF)
├── lua/devon/                                # 11 core runtime + 1 experimental + 1 type-only (0 plugin/ files)
│   ├── init.lua                              # L3 (core): pure entrypoint, api_level=0, setup, close_all -> guard, lazy façades
│   ├── types.lua                             # Type-only: complete LuaCATS public annotations (44 alias/class declarations; DevonHandle type-only in v0.0.x)
│   ├── testing.lua                           # L3 (experimental): two-redraw grid(), extmarks, with_size, uv.new_async fast-event
│   ├── theme.lua                             # L0 (core): 21 Devon* tokens, create=false provenance, 3 hl forms, ascii/unicode/nerd
│   ├── style.lua                             # L0 (core): DevonStyle, DevonSize clamps, read-only winborder, popup/split fits, zindex<100
│   ├── text.lua                              # L0 (core): strictly pure normalize, display_width, compile, fit
│   ├── render.lua                            # L0 (core): ownership-tiered render.apply, UTF-8 byte diff, O(columns) allocator, selection
│   ├── buf.lua                               # L0 (core): 3-way buffer ownership, namespace isolation, yank()
│   ├── guard.lua                             # L0 (core): request/cancel tokens, coalesce/batch, fast-event schedule, lifecycle registry
│   ├── win.lua                               # L1 (core): unified float/split engine, hide/close/destroy, winfixbuf swap, focus stack
│   ├── chrome.lua                            # L1 (core): single title/footer/winbar owner, L0–L5 ladder, fit rescue, focus cue
│   ├── actions.lua                           # L1 (core): single dispatcher per (buf,mode,lhs), active-win dispatch, mapset restore, g? help
│   └── layout.lua                            # L1 (core): 2-pane float/split, preflight fits, reversible/external close, DevonPane/DevonWidget
└── tests/
    ├── run.sh                                # Offline POSIX test runner for Neovim 0.11.0 / 0.12.0 / 0.12.6
    ├── test_entrypoint_theme.lua             # US1 tests: pure loading, lazy 21 tokens, repeated/empty setup(), ambiwidth icons
    ├── test_render_buf_guard.lua             # US2 tests: ownership-tiered render.apply, 0-write diff, mark preservation, buf/guard/yank
    ├── test_win_chrome_actions_layout.lua    # US3 tests: preflight fits=false, reversible/external close, :only hand-back, chrome, actions
    └── test_testing_grid_preview.lua         # US4 tests: two-redraw testing.grid() across 7 resolutions + preview non-blocker (set_buf/scroll)
```

**Structure Decision**: Flat `lua/devon/*.lua` layout matching [DESIGN.md §5](../../docs/DESIGN.md#module-layout), containing **11 core runtime modules**, **1 experimental runtime module** (`testing.lua`), and **1 type-only file** (`types.lua`) with zero `plugin/` files. Placing the private lifecycle registry in Layer 0 `guard.lua` guarantees a strictly acyclic downward dependency DAG (`L3 -> L0`, `L1 -> L0`, zero `L1 -> L2` or `L1 -> L3` imports).

## Complexity Tracking

No Constitution violations require justification. All `v0.0.x` modules stay strictly within Layer 0, Layer 1, and Layer 3 boundaries with zero external dependencies.
