---
description: "Dependency-ordered task list for v0.0.x Pre-Release Substrate Spike (api_level = 0)"
---

# Tasks: v0.0.x Pre-Release Substrate Spike (`api_level = 0`)

**Input**: Design documents from `specs/001-v0-substrate-spike/`
**Prerequisites**: [plan.md](plan.md), [spec.md](spec.md), [research.md](research.md), [data-model.md](data-model.md), [contracts/](contracts/layer0-core.md)

**Tests**: Offline headless contract tests are REQUIRED for every user story (`US1`–`US4`) so `tests/run.sh` and [.github/workflows/ci.yml](../../.github/workflows/ci.yml) verify all `v0.0.x` exit criteria on Neovim `0.11.0`, `0.12.0`, and `0.12.6`.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Maps task to user story (`US1`–`US4`)

---

## Phase 1: Setup (Shared Toolchain & Contracts)

**Purpose**: Establish formatting, LuaCATS public types, and offline POSIX test runner before module implementation.

- [x] T001 Create StyLua configuration (2-space indent, Unix LF) in `stylua.toml`
- [ ] T002 [P] Codify all 230 LuaCATS public types (`DevonStyle`, `DevonSize`, `DevonIconsSpec`, `DevonDoc`, `DevonWidget`, `DevonLayout`, `DevonPane`, etc.) in `lua/devon/types.lua`
- [ ] T003 [P] Create offline deterministic POSIX test runner (`NVIM_BIN`, `--headless -u NONE -i NONE --noplugin`) in `tests/run.sh` (chmod `+x`, `sh -n` verified)

---

## Phase 2: Foundational (Pure Entrypoint & Shared Utilities)

**Purpose**: Core entrypoint and zero-side-effect foundations that block all user stories.

**CRITICAL**: Zero `Devon*` highlight groups, zero autocmds, and zero global mutations on `require("devon")`.

- [ ] T004 Implement pure entrypoint (`api_level = 0`, `features.stable`/`experimental`, pure `has()`, `require()`, idempotent `setup()`, `close_all(opts?)`, `yank()`, lazy metatable façades) in `lua/devon/init.lua`
- [ ] T005 [P] Implement strictly pure text normalization, `strdisplaywidth` wrapper, `text.compile` (0-based UTF-8 byte spans), and `text.fit` (with `icons.truncate` and 0/1-cell guards) in `lua/devon/text.lua`
- [ ] T006 [P] Implement request/cancel tokens (`guard.new()`, `guard.token()`), per-tick coalescing (`guard.coalesce`), and `vim.in_fast_event()` scheduling in `lua/devon/guard.lua`

**Checkpoint**: `require("devon")`, `has()`, `text.compile()`, and `text.fit()` execute with zero side effects.

---

## Phase 3: User Story 1 — Pure Entrypoint, Lazy Theming & Late Host Setup (Priority: P1)

**Goal**: Deliver 21 canonical lazy `Devon*` highlights, all 3 `setup({ highlights })` forms, late-`setup()` default tracking, single `ColorScheme` augroup, and 14-slot `"ascii"`/`"unicode"`/`"nerd"` icons with `ambiwidth=double` handling.

**Independent Test**: Run `tests/test_entrypoint_theme.lua` under `nvim --headless -u NONE -i NONE --noplugin` verifying zero side effects before first hl op, single lazy `ColorScheme` init with all 21 tokens, late `setup()` precedence across link/table/fn forms, and `ambiwidth=double` icon alignment/fallback.

### Tests for User Story 1

- [ ] T007 [P] [US1] Add offline headless contract tests for pure loading, lazy 21-token registration, late `setup()` precedence (all 3 forms + throwing fn recovery), per-instance remapping, and `ambiwidth=double` `"unicode"`/`"nerd"` icon resolution in `tests/test_entrypoint_theme.lua`

### Implementation for User Story 1

- [ ] T008 [P] [US1] Implement `lua/devon/theme.lua` per [contracts/layer0-core.md](contracts/layer0-core.md) (21 canonical tokens, provenance tracking, single `DevonTheme` `ColorScheme` augroup, 3 `highlights` forms, per-instance token-name remap, 14-slot `"ascii"`/`"unicode"`/`"nerd"` icon presets via `nr2char` + runtime `strdisplaywidth()` + `diagnostics()`)
- [ ] T009 [P] [US1] Implement `lua/devon/style.lua` per [contracts/layer0-core.md](contracts/layer0-core.md) (`DevonStyle`, clamped `DevonSize` role defaults, read-only `vim.o.winborder` fallback chain, asymmetric `border_edges`, dynamic `cmdheight`/`laststatus`/`showtabline` deduction, `role = "code"` / `win_opts = "inherit"`, local `zindex < 100`)
- [ ] T010 [US1] Wire `setup()` in `lua/devon/init.lua` to merge host options and call `theme.apply_setup()` only when `setup()` is invoked (preserving pure `require("devon")`)

**Checkpoint**: CI `smoke_require.lua` and `tests/test_entrypoint_theme.lua` pass cleanly.

---

## Phase 4: User Story 2 — Incremental Document Patcher, 3-Way Ownership & Guards (Priority: P1)

**Goal**: Deliver shared Layer 0 `render.apply()` (0-write no-op, mark-preserving diffs, O(columns) responsive column allocator, `DevonSelectionSource`) and `buf.lua` (3-way ownership + `yank()`).

**Independent Test**: Run `tests/test_render_buf_guard.lua` verifying 0 buffer writes on 500-row no-op render, intact marks/extmarks on 1-row edits, column dropping (`+N cols`), 3-way ownership teardown (`role = "code"` untouched), `yank()` without clipboard reads, and `guard` token superseding.

### Tests for User Story 2

- [ ] T011 [P] [US2] Add offline headless contract tests for 500-row 0-write no-op render, 1-row `nvim_buf_set_text` mark/extmark preservation, duplicate ID rejection, O(columns) responsive allocator, 3-way buffer ownership, `yank()`, and `guard` tokens in `tests/test_render_buf_guard.lua`

### Implementation for User Story 2

- [ ] T012 [P] [US2] Implement `lua/devon/buf.lua` per [contracts/layer0-core.md](contracts/layer0-core.md) (`create_scratch`, 3-way `attach`/`detach`/`destroy`, `b:devon_role`/`b:devon_client`, single text renderer vs. multi-namespace decoration isolation, `yank()`)
- [ ] T013 [US2] Implement `lua/devon/render.lua` per [contracts/layer0-core.md](contracts/layer0-core.md) (`render.apply` calling `theme.ensure_highlights()`, duplicate ID validation, horizontal leading-only `padding`, changedtick/line/span incremental diff, `nvim_buf_set_text` mark preservation, `DevonSelectionSource`, pure O(columns) `allocate_columns`, `render.clear`)

**Checkpoint**: Entire Layer 0 substrate (`theme`, `style`, `text`, `render`, `buf`, `guard`) passes offline tests with 0 writes on no-op renders.

---

## Phase 5: User Story 3 — Unified Window Engine, Chrome Ladder, Actions & 2-Pane Layout (Priority: P2)

**Goal**: Deliver Layer 1 `win` (`popup`/`split`), `chrome` (L0–L5 ladder, fit rescue, focus cue, `%l/%L`), `actions` (`help`), and 2-pane responsive `layout` (`DevonPane` + `DevonWidget` mount).

**Independent Test**: Run `tests/test_win_chrome_actions_layout.lua` exercising hide/show `winid` preservation, `120×40`/`70×55`/`60×20`/`40×12` orientation & fit rescue, active-pane focus cues (skipped on `role = "code"`), shared-buffer actions + `g?` help, `E444` sole-tab guard, and `close_all({ client = ... })`.

### Tests for User Story 3

- [ ] T014 [P] [US3] Add offline headless contract tests for `win` (`popup`/`split` `winid` stability, `winfixbuf` swap, modal focus stack), `chrome` (L0–L5 ladder, fit rescue, `%` escaping, focus cue skipping `role = "code"`), `actions` (duplicate rejection, active-win dispatch, safe restore, `g?` help), and 2-pane `layout` (orientation + hysteresis, custom `DevonWidget`, `E444` guard, reserved `root` error) in `tests/test_win_chrome_actions_layout.lua`

### Implementation for User Story 3

- [ ] T015 [P] [US3] Implement `lua/devon/chrome.lua` per [contracts/layer1-windows.md](contracts/layer1-windows.md) (pure `chrome.fit` L0–L5 ladder, native bordered float `title`/`footer` vs. borderless/split `winbar` routing with `%` escaping, coalesced `WinEnter` focus cue skipping `role = "code"`, overflow-only `%l/%L`/`%P`, ownership-checked `restore`)
- [ ] T016 [P] [US3] Implement `lua/devon/actions.lua` per [contracts/layer1-windows.md](contracts/layer1-windows.md) (decoupled via Layer 0 `DevonSelectionSource`, duplicate `(mode, key)` validation, `nowait = false`, active-window dispatch, ownership-checked restore, `DevonKey`/`DevonMuted`/`DevonDim` hints, multi-column `g?` help float)
- [ ] T017 [US3] Implement `lua/devon/win.lua` per [contracts/layer1-windows.md](contracts/layer1-windows.md) (unified `float`/`split` engine, `open`/`hide`/`show`/`update`/`focus`/`is_open`/`bufnr`/`winid`/`set_chrome`/`set_buf`/`scroll`/`destroy`, `pcall`-safe `winfixbuf` swaps, `(tabpage, winid)` modal focus unwind, `init` client registry registration)
- [ ] T018 [US3] Implement `lua/devon/layout.lua` per [contracts/layer1-windows.md](contracts/layer1-windows.md) (2-pane `float`/`split`, `orientation` + `hysteresis = 4` + `on("orientation")`, single `VimResized`/`WinResized`/`WinEnter`/`WinClosed` watcher using `buffer`, expected-winid close separation, sole-tab `E444` guard, `DevonPane` + `DevonWidget` mount/rebind, reserved `root` error)
- [ ] T019 [US3] Wire lazy `popup`, `split`, `help`, `win`, `chrome`, `actions`, `layout` façades and `close_all(opts?)` in `lua/devon/init.lua`

**Checkpoint**: All Layer 1 components and custom `DevonWidget` 2-pane layouts pass offline tests with zero Layer 1 -> Layer 2 imports.

---

## Phase 6: User Story 4 — Experimental Headless Grid Harness & `preview` Non-Blocker Proof (Priority: P2)

**Goal**: Deliver `experimental` `devon.testing` (`testing.grid()`, extmark assertions, fast-event helper) and prove `DevonPane` buffer-swap + remote `scroll()` unblocks `preview.follow` cleanly for `v0.2.0`.

**Independent Test**: Run `tests/test_testing_grid_preview.lua` verifying deterministic `testing.grid()` capture of float borders, titles, and chrome truncation plus `pane:set_buf(borrowed_buf, { attachment = "borrowed_readonly" })` + `pane:scroll()` with zero borrowed-buffer mutation.

### Tests for User Story 4

- [ ] T020 [P] [US4] Add offline headless tests for `testing.grid()` screen snapshots (bordered float, 2-pane horizontal/vertical/single, `40×12` fit rescue) and `preview` non-blocker prototype (`pane:set_buf` borrowed read-only file buffer + `pane:scroll` + swap back) in `tests/test_testing_grid_preview.lua`

### Implementation for User Story 4

- [ ] T021 [US4] Implement `lua/devon/testing.lua` (`experimental`) per [contracts/layer3-entrypoint-and-testing.md](contracts/layer3-entrypoint-and-testing.md) (`grid()`, `buffer_lines()`, `extmarks()`, `count_hl_groups()`, `count_autocmds()`, `with_size()`, `run_fast_event()`)

**Checkpoint**: `tests/run.sh` runs all 4 test suites cleanly and proves `testing.grid()` determinism + `preview` readiness.

---

## Phase 7: Polish, Static Verification & Spike Sign-Off

**Purpose**: Full CI parity checks, formatting, static layering audit, and `v0.0.x` exit verification.

- [ ] T022 Verify zero Layer 1 -> Layer 2 imports, zero `buf =` in `nvim_create_autocmd` calls, zero `plugin/` files, and StyLua formatting (`stylua --check .`)
- [ ] T023 Run `sh -n tests/run.sh .githooks/pre-commit .githooks/commit-msg .githooks/pre-push` and full CI `smoke_require.lua` + `tests/run.sh` across Neovim `0.11.0`, `0.12.0`, and `0.12.6` (with `unshare -rn`)
- [ ] T024 Validate custom detail pane fixture on an unpinned `azalea.nvim` integration branch (confirming standalone vs. host load-order parity before freezing `api_level = 1` in `v0.1.0`)

---

## Dependencies & Execution Order

- **Phase 1 (Setup)** -> **Phase 2 (Foundational)** -> **Phase 3 (US1)** & **Phase 4 (US2)** (can run in parallel after Phase 2) -> **Phase 5 (US3)** (depends on Layer 0 from US1 + US2) -> **Phase 6 (US4)** (can implement `testing.lua` in parallel with US3; tests depend on US3 `layout`) -> **Phase 7 (Polish)**.
- Parallel tasks within phases:
  - Phase 1: `T002` (`types.lua`) || `T003` (`tests/run.sh`)
  - Phase 2: `T005` (`text.lua`) || `T006` (`guard.lua`) alongside `T004` (`init.lua`)
  - Phase 3: `T008` (`theme.lua`) || `T009` (`style.lua`) || `T007` (tests)
  - Phase 4: `T012` (`buf.lua`) || `T011` (tests) before `T013` (`render.lua`)
  - Phase 5: `T015` (`chrome.lua`) || `T016` (`actions.lua`) || `T014` (tests) -> `T017` (`win.lua`) -> `T018` (`layout.lua`) -> `T019` (`init.lua` wiring)
