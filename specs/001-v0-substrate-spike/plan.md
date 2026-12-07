# Implementation Plan: v0.0.x Pre-Release Substrate Spike (`api_level = 0`)

**Branch**: `feat/v0-substrate-spike` | **Date**: 2026-12-07 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from [spec.md](spec.md), anchored to [PRD.md](../../docs/PRD.md), [DESIGN.md](../../docs/DESIGN.md), [ROADMAP.md](../../docs/ROADMAP.md#v00x), and [constitution.md](../../.specify/memory/constitution.md).

## Summary

Prototype and validate Devon.nvim's shared Layer 0 + Layer 1 substrate, LuaCATS types, pure entrypoint (`api_level = 0`), and experimental headless testing harness (`testing.grid()`) before building Layer 2 widgets or cutting any immutable `v0.1.0` tag. Delivering this spike proves zero-side-effect loading, lazy 21-token theming + late `setup()` precedence, deterministic 0-write no-op incremental rendering, 3-way buffer ownership, 2-pane responsive layouts with `DevonWidget` mounting, and zero structural blockers for `v0.2.0` `preview.follow`.

## Technical Context

**Language/Version**: Native Neovim Lua (LuaJIT 5.1) targeting **Neovim >= 0.11.0** (`0.11.0`, `0.12.0`, `0.12.6`)

**Primary Dependencies**: Zero third-party runtime dependencies (built-in Neovim Lua & Vim APIs only)

**Storage**: In-memory per-process singleton registries and per-buffer/per-instance tables (zero disk/network I/O)

**Testing**: Offline deterministic headless runner (`tests/run.sh`) via `nvim --headless -u NONE -i NONE --noplugin` under `unshare -rn`, StyLua (`stylua.toml`), and POSIX `sh -n`

**Target Platform**: Linux & macOS Neovim terminals over local TTY and keyboard-only SSH (`mouse = ""`, 16-color & truecolor, `ambiwidth=single` & `ambiwidth=double`)

**Project Type**: Native Neovim Lua UI kernel library (`require("devon")`, no top-level `plugin/`)

**Performance Goals**: 0 buffer text writes on no-op 500-row `render.apply()`, O(columns) responsive column allocation, <= 1 coalesced render per event-loop tick, zero idle timers/redraws

**Constraints**: `<= 20` public modules at `v1.0.0` (13 runtime modules + `types.lua` in `v0.0.x`), 21 canonical `Devon*` tokens (cap 24), `zindex < 100`, `buffer` (never `buf`) in buffer-local autocmds, zero global option/UI hijacking

**Scale/Scope**: `v0.0.x` substrate spike (`init`, `types`, `testing`, Layer 0 `theme`/`style`/`text`/`render`/`buf`/`guard`, Layer 1 `win`/`chrome`/`actions`/`layout`, plus `stylua.toml` and `tests/run.sh`)

## Constitution Check

*GATE: Evaluated before Phase 0 research and re-checked after Phase 1 design.*

| Principle | Compliance Status | Verification Mechanism |
| --- | --- | --- |
| **I. Zero-Dependency Native Kernel & Size Budget** | PASS | Zero external deps; no `plugin/`; 12 core + 1 experimental module in `v0.0.x` (well under `<= 20`); 21 `Devon*` tokens; pure `require()`/`has()`/`text.compile`/`text.fit`; `buffer` autocmds only. |
| **II. Global UI, Terminal & SSH Isolation** | PASS | Read-only `vim.o.winborder` chain; explicit `border` on every float; `zindex < 100`; no `vim.ui.*`/`vim.notify` overrides; `nowait = false`; `g?` help; `yank()` never queries clipboard; zero network/subprocesses/polling timers. |
| **III. Real-Text Incremental Rendering & 3-Way Ownership** | PASS | Layer 0 `render.apply` writes real buffer lines with UTF-8 byte spans, 0 writes on no-op 500-row render, `nvim_buf_set_text` preserving marks; `buf.lua` separates owned/lent/borrowed (`role = "code"` untouched). |
| **IV. Multi-Resolution Craft & Visual Stop Lines** | PASS | `DevonStyle` + clamped `DevonSize` + `"ascii"`/`"unicode"`/`"nerd"` + 3 `highlights` forms + `orientation` hysteresis + L0–L5 `chrome.fit` + fit rescue; rejects all 6 anti-patterns. |
| **V. Paste-Safe, Textlock-Safe & Request-Guarded** | PASS | Synchronous constructors; `guard:next()` / `is_current()` + `DevonCancelToken` + `vim.in_fast_event()` scheduling (Layer 2 `prompt`/`confirm`/`log` build on `guard` in `v0.1.0`). |
| **VI. Pull-Driven Evolution & Strict Layering** | PASS | Strict DAG: `L3 -> L0`, `L1 -> L0`, zero `L1 -> L2` imports; `testing` explicitly marked `experimental`; `root` key reserved cleanly without premature schema freeze. |

## Project Structure

### Documentation (this feature)

```text
specs/001-v0-substrate-spike/
├── spec.md                                   # Feature specification (US1–US4, FR-001–FR-012, SC-001–SC-005)
├── checklists/
│   └── requirements.md                       # Specification quality checklist
├── research.md                               # Phase 0 technical decisions (D1–D6)
├── data-model.md                             # Internal state machines & ownership matrices
├── contracts/
│   ├── layer0-core.md                        # Layer 0 module contracts
│   ├── layer1-windows.md                     # Layer 1 module contracts
│   └── layer3-entrypoint-and-testing.md      # Entrypoint & experimental testing contracts
├── plan.md                                   # This implementation plan
├── quickstart.md                             # Offline setup & verification guide
└── tasks.md                                  # Dependency-ordered implementation tasks
```

### Source Code (repository root)

```text
devon.nvim/
├── stylua.toml                               # StyLua formatting config (2 spaces, LF)
├── lua/devon/
│   ├── init.lua                              # L3: pure entrypoint, api_level=0, setup, close_all, lazy façades
│   ├── types.lua                             # Complete LuaCATS public type annotations
│   ├── testing.lua                           # L3 (experimental): headless snapshots, grid(), fast-event helper
│   ├── theme.lua                             # L0: 21 Devon* tokens, 3 hl forms, ascii/unicode/nerd icons, ColorScheme
│   ├── style.lua                             # L0: DevonStyle, DevonSize clamps, read-only winborder, zindex<100
│   ├── text.lua                              # L0: strictly pure normalize, compile, fit
│   ├── render.lua                            # L0: incremental DevonDoc patcher, column allocator, DevonSelectionSource
│   ├── buf.lua                               # L0: 3-way buffer ownership, namespace isolation, yank()
│   ├── guard.lua                             # L0: request tokens, cancel tokens, tick coalescing, fast-event scheduling
│   ├── win.lua                               # L1: unified window engine (devon.popup / devon.split), winfixbuf, focus stack
│   ├── chrome.lua                            # L1: single title/footer/winbar owner, L0–L5 ladder, fit rescue, focus cue
│   ├── actions.lua                           # L1: decoupled keymaps, active-window dispatch, safe restore, g? help
│   └── layout.lua                            # L1: 2-pane float/split layout, orientation+hysteresis, DevonPane/DevonWidget
└── tests/
    ├── run.sh                                # Offline POSIX test runner for Neovim 0.11.0 / 0.12.0 / 0.12.6
    ├── test_entrypoint_theme.lua             # US1 tests: pure loading, lazy 21 tokens, late setup(), ambiwidth icons
    ├── test_render_buf_guard.lua             # US2 tests: 0-write 500-row diff, mark preservation, 3-way buf, guard/yank
    ├── test_win_chrome_actions_layout.lua    # US3 tests: winid stability, L0–L5 chrome, fit rescue, actions, 2-pane layout
    └── test_testing_grid_preview.lua         # US4 tests: experimental testing.grid() + preview non-blocker (set_buf/scroll)
```

**Structure Decision**: Flat `lua/devon/*.lua` module layout matching [DESIGN.md §5](../../docs/DESIGN.md#module-layout), with `devon.popup`, `devon.split`, and `devon.help` exposed lazily from `init.lua` over `win.lua` and `actions.lua` so the repository stays well within the `<= 20` public module budget and ships zero `plugin/` files.

## Complexity Tracking

No Constitution violations require justification. All `v0.0.x` modules stay strictly within Layer 0, Layer 1, and Layer 3 boundaries with zero external dependencies.
