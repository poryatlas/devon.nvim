# Quickstart: v0.0.x Pre-Release Substrate Spike

**Feature**: `001-v0-substrate-spike` | **Branch**: `feat/v0-substrate-spike`

This guide documents end-to-end validation scenarios for the `v0.0.x` substrate spike (`api_level = 0`). See [data-model.md](data-model.md) and [contracts/](contracts/layer0-core.md) for authoritative state transitions and module signatures.

## 1. Local Prerequisites

- Git with repository hooks enabled:
  ```sh
  git config --local core.hooksPath .githooks
  ```
- For Lua execution and formatting (host machine or GitHub Actions CI):
  - Neovim `>= 0.11.0` (CI qualification targets: `0.11.0`, `0.12.0`, `0.12.6`)
  - StyLua `v2.1.0` (`stylua --check .`)

## 2. Spec Kit Feature Context

Verify active feature prerequisites at any time:

```sh
bash .specify/scripts/bash/check-prerequisites.sh --json --require-tasks --include-tasks
```

## 3. Running Static & Offline Headless Checks (Once Lua Files Land)

Check each POSIX shell script individually (`sh -n` parses only the first filename when given multiple arguments):

```sh
stylua --check .
for f in tests/run.sh .githooks/pre-commit .githooks/commit-msg .githooks/pre-push; do
  sh -n "$f"
done

# Run offline headless contract suite (wrap with unshare -rn on Linux for network isolation)
NVIM_BIN=nvim sh tests/run.sh
```

## 4. End-to-End Validation Scenarios

### Scenario A — Standalone 2-Pane Lifecycle, Reversible Close, External Close & `close_all()`

At `120×40` (without calling `devon.setup()`), mount a custom `DevonWidget` detail pane in a 2-pane layout (`client = "spike-demo"`), and verify:

```lua
local devon = require("devon")

local function make_widget()
  local ns = vim.api.nvim_create_namespace("spike-detail")
  return {
    attach = function(_, ctx)
      local tok = devon.buf.attach(ctx.bufnr, "owned_display", { ns = ns })
      ctx.on_dispose(function()
        devon.buf.detach(ctx.bufnr, tok)
      end)
      devon.render.apply(ctx.bufnr, ns, {
        lines = { { text = "detail-gen:" .. tostring(ctx.generation), spans = {}, id = "sentinel" } },
      })
    end,
    detach = function() end,
    destroy = function() end,
  }
end

local function make_console(mode, client, on_close)
  return devon.layout.new({
    mode = mode,
    client = client,
    panes = {
      { name = "primary" },
      { name = "detail", widget = make_widget() },
    },
    on_close = on_close,
  })
end

local layout_on_close = 0
local layout = make_console("float", "spike-demo", function()
  layout_on_close = layout_on_close + 1
end)
assert(layout:open() == true)
local detail = assert(layout:pane("detail"))
local buffer = detail:bufnr()
assert(vim.api.nvim_buf_get_lines(buffer, 0, -1, false)[1] == "detail-gen:1")

-- Reversible close (also verify via mapped `q`): winid -> nil, buffer & widget preserved, on_close delta +1
layout:close()
assert(not layout:is_open() and detail:winid() == nil and vim.api.nvim_buf_is_valid(buffer))
assert(layout_on_close == 1)
assert(layout:open() == true and detail:bufnr() == buffer)
assert(vim.api.nvim_buf_get_lines(buffer, 0, -1, false)[1] == "detail-gen:2")

-- Atomic external single-pane close via `:close`: sibling closes, layout becomes closed, on_close delta +1
local sibling = assert(detail:winid())
vim.api.nvim_set_current_win(assert(layout:winid("primary")))
vim.cmd("close")
assert(not layout:is_open() and detail:winid() == nil)
assert(vim.wait(1000, function() return not vim.api.nvim_win_is_valid(sibling) end))
assert(not layout:is_open() and detail:bufnr() == buffer and layout_on_close == 2)

-- Race check 1: reopen BEFORE scheduled sibling cleanup drains (retiring sibling closes; new windows survive; on_close delta +1)
assert(layout:open() == true)
local retiring_sibling = assert(detail:winid())
vim.api.nvim_set_current_win(assert(layout:winid("primary")))
vim.cmd("close")
assert(not layout:is_open())
assert(layout:open() == true)
local fresh_detail = assert(detail:winid())
assert(vim.wait(1000, function() return not vim.api.nvim_win_is_valid(retiring_sibling) end))
assert(layout:is_open() and vim.api.nvim_win_is_valid(fresh_detail) and layout_on_close == 3)
layout:close()
assert(layout_on_close == 4)

-- Race check 2: destroy() BEFORE scheduled sibling cleanup drains (isolated fixture; retiring sibling closes, no error, on_close once)
local destroy_race_on_close = 0
local layout_destroy_race = make_console("float", "spike-destroy-race", function()
  destroy_race_on_close = destroy_race_on_close + 1
end)
assert(layout_destroy_race:open() == true)
local doomed_sibling = assert(layout_destroy_race:winid("detail"))
vim.api.nvim_set_current_win(assert(layout_destroy_race:winid("primary")))
vim.cmd("close")
layout_destroy_race:destroy()
assert(vim.wait(1000, function() return not vim.api.nvim_win_is_valid(doomed_sibling) end))
assert(destroy_race_on_close == 1)

-- External `:only` sole-ordinary-window hand-back (isolated split fixture; verify in both single-tab and two-tab topologies)
local split_only_on_close = 0
local split_layout = make_console("split", "spike-only", function()
  split_only_on_close = split_only_on_close + 1
end)
assert(split_layout:open() == true)
local surviving = assert(split_layout:winid("primary"))
local primary_buf = assert(split_layout:pane("primary"):bufnr())
vim.api.nvim_set_current_win(surviving)
vim.cmd("only")
assert(vim.wait(1000, function()
  return vim.api.nvim_win_is_valid(surviving)
    and not vim.wo[surviving].winfixbuf
    and vim.api.nvim_win_get_buf(surviving) ~= primary_buf
end))
assert(not split_layout:is_open())
assert(#vim.api.nvim_tabpage_list_wins(0) == 1)
assert(split_only_on_close == 1)
split_layout:destroy()

-- Dispose already-closed layout via client-scoped close_all()
devon.close_all({ client = "spike-demo" })
assert(not vim.api.nvim_buf_is_valid(buffer))
```

### Scenario B — Constrained-Rectangle Fit Rescue, `fits = false` Preflight & Rollback

- Under a constrained/injected available rectangle exercising both boundaries: verify a bordered float whose bordered interior collapses to `0` while borderless interior is `1×1` degrades `border` to `"none"` (`degraded_border = true`) and opens cleanly; verify a rectangle where even borderless usable interior is `0` along either axis (`fits = false`) yields `win:open() == nil`, `layout:open() == false`, `is_open() == false`, zero window/autocmd/highlight deltas, and zero notifications.
- Inject a failure while opening the second pane of a 2-pane layout and assert pane 1 rolls back cleanly with zero leaked windows or autocmds.

### Scenario C — Repeated & Empty `setup()` Precedence

- In a dedicated host fixture, verify `devon.setup()` / `devon.setup({})` eagerly registers all 21 `Devon*` tokens and 1 `ColorScheme` autocmd; verify omitted top-level keys stay intact on subsequent calls; verify `devon.setup({ highlights = {} })` withdraws still-owned host overrides back to Devon defaults while preserving pre-existing user definitions; verify a throwing `DevonThemeCtx` callback falls back cleanly and records a diagnostic.

### Scenario D — Ownership-Tiered `render.apply()` & Shared-Buffer Actions

- Verify `render.apply()` succeeds on an unregistered writable scratch buffer (matching [.github/workflows/ci.yml](../../.github/workflows/ci.yml)), errors on an unregistered `modifiable = false` buffer without toggling `modifiable` or initializing highlights, rejects decoration-only records (`buf.attach_decor(b, decor_ns)` on a previously unregistered writable buffer) before theme init or mutation and reverts to unregistered writable rules after the final `decor_ns` token detaches, rejects registered `borrowed_readonly` buffers — including after attaching and detaching a decoration (`buf.attach(b, "borrowed_readonly") -> buf.attach_decor(b, decor_ns) -> buf.detach(b, decor_token)`) on a modifiable borrowed buffer — resets `mode` to `nil` (retaining `Decoration-only` render denial until final `decor_ns` detach) when the last borrower or `lent_display` writer detaches while a decoration remains, rejects `buf.attach(caller_buf, "owned_display" | "owned_editable", ...)` on unregistered/non-owned caller buffers while leaving `caller_buf` untouched, rejects decoration-only namespaces (`buf.attach_decor(bufnr, decor_ns)` alongside `buf.attach(bufnr, "lent_display", { ns = writer_ns })`) before theme init or mutation even for an identical document, requires positive integer `opts.ns` on writer attachments, rejects duplicate text-writer registration (same or different `ns`) and conflicting mode transitions while live tokens exist, releases only the detached token's grant on `buf.detach()` (retaining `owned = true` scratch records until `buf.destroy()`, and non-owned records until all writer/borrow/decor tokens detach), and restores exact prior `modifiable` on both success and injected write error for the authorized `text_writer`.
- Verify both explicit-`winid` and two-argument buffer-default (`actions.attach(bufnr, specs)`) shared-buffer actions across 2 windows displaying one buffer, rejecting conflicting `nowait` values on an existing `(bufnr, mode, lhs)` slot atomically while keeping the prior mapping intact, detaching in both orders (`A then B` and `B then A`), restoring saved local Lua/string mappings via `mapset` and re-exposing current global mappings only when Devon's dispatcher closure is still installed.

## 5. Verification Reporting

Record exact commands, Neovim versions, and pass/fail/unavailable status separately per [CONTRIBUTING.md](../../CONTRIBUTING.md#contributing-verification):
1. Offline headless (`0.11.0`, `0.12.0`, `0.12.6`, plus `0.12` attached stdio `ui2` + `cmdheight = 0` row)
2. Experimental grid snapshots (`devon.testing.grid()`, two-redraw headless captures across `40×12`–`320×80`)
3. PTY / SSH (`mouse = ""`, bracketed paste + `<CR>`, `yank()` without clipboard queries)
4. Integration (reported separately):
   - Standalone client (`require("devon")` with zero `setup()`)
   - Unpinned `azalea.nvim` host bridge (standalone-before-host and host-before-client load orders)

### Recorded `v0.0.x` (`api_level = 0`) Spike Qualification Results (2026-12-09)

> **Phase 0 vs. Implementation distinction**: Native Neovim capability probes from Phase 0 are recorded separately in [research.md](research.md). Every entry below reports live **Devon `v0.0.x` implementation runs** on branch `feat/v0-substrate-spike` (11 core runtime Lua modules + 1 experimental `testing.lua` + 1 type-only `types.lua`, 0 `plugin/` files, 44 LuaCATS declarations, 21 canonical `Devon*` tokens).

#### Success Criteria (`SC-001`–`SC-005`, aligned with [spec.md](spec.md))

| Criterion | Status | Evidence Summary |
| --- | --- | --- |
| `SC-001` — CI smoke check (`smoke_require.lua`): pure `require("devon")` / `has()` / `text.compile()` / `text.fit()`, lazy 21 `Devon*` tokens + 1 `ColorScheme` autocmd on first `render.apply()`, idempotent on second apply | **pass** | Exact `.github/workflows/ci.yml` `smoke_require.lua` script and `tests/test_entrypoint_theme.lua` passed on `NVIM v0.11.0`, `NVIM v0.12.0`, and `NVIM v0.12.6` under `unshare -rn`. |
| `SC-002` — Late `setup({ highlights = ... })` overrides Devon default links across link, attribute-table, and `DevonThemeCtx` function forms while leaving pre-existing user highlight groups intact | **pass** | `tests/test_entrypoint_theme.lua` plus standalone-before-host and host-before-client simulated-host fixtures passed on `NVIM v0.11.0`, `NVIM v0.12.0`, and `NVIM v0.12.6` under `unshare -rn`. |
| `SC-003` — No-op 500-row `render.apply()` performs **0** buffer text writes (`b:changedtick` unchanged); 1-row text/span edit updates only the affected row and preserves unrelated extmarks and named marks | **pass** | `tests/test_render_buf_guard.lua` passed on `NVIM v0.11.0`, `NVIM v0.12.0`, and `NVIM v0.12.6` under `unshare -rn` (plus 3-way ownership, `allocate_columns`, `guard`, and clipboard-free `yank()`). |
| `SC-004` — 2-pane layout with caller-rendered custom `DevonWidget` detail pane survives reversible `close()`/`open()`, `win:hide()`/`show()` (`winid` preservation & sole-ordinary split `false`), resize across `120×40`/`70×55`/`60×20`/`40×12` + fit rescue (`border -> "none"`) + `fits = false` decline, and `pane:set_buf()` swap to borrowed `role = "code"` + `pane:scroll()` (`preview.follow` non-blocker) | **pass** | `tests/test_win_chrome_actions_layout.lua`, `tests/test_testing_grid_preview.lua` (`owned -> borrowed_readonly -> owned` `preview` proof), standalone Scenario A, `0.12` attached stdio `ui2` + `cmdheight = 0`, and local PTY resize/`q`/`g?` passed across `NVIM v0.11.0`, `NVIM v0.12.0`, and `NVIM v0.12.6`. |
| `SC-005` — Experimental `devon.testing.grid()` produces deterministic, non-empty screen-cell snapshots offline across `0.11.0`/`0.12.0`/`0.12.6`, and `stylua --check .` + `sh -n tests/run.sh` pass with zero warnings | **pass** | `tests/test_testing_grid_preview.lua` passed 21/21 (7 sizes × 3 builds), `stylua --check .` (StyLua `2.1.0`) exited `0`, per-file `sh -n` + `test -x` on `tests/run.sh` and `.githooks/*` exited `0`, and `git diff --check` + hook/Markdown gates exited `0`. |

#### Tier 1 — Offline Headless (`0.11.0`, `0.12.0`, `0.12.6`) & `0.12` Attached Stdio `ui2`

- **Commands (static + offline headless)**:
  ```sh
  stylua --check .
  git diff --check
  .githooks/pre-commit --check-tracked-paths
  .githooks/pre-commit --check-tracked-secrets
  for f in tests/run.sh .githooks/pre-commit .githooks/commit-msg .githooks/pre-push; do
    sh -n "$f" && test -x "$f"
  done

  # Repeat for v in 0.11.0 0.12.0 0.12.6 (with NVIM_BIN="/path/to/nvim-$v/bin/nvim"):
  # 1) Lua syntax across all lua/**/*.lua and tests/**/*.lua
  unshare -rn -- "$NVIM_BIN" --headless -u NONE -i NONE --noplugin -c '
    for _, path in ipairs(vim.fn.glob("lua/**/*.lua", false, true)) do assert(loadfile(path)) end
    for _, path in ipairs(vim.fn.glob("tests/**/*.lua", false, true)) do assert(loadfile(path)) end
  ' -c 'qa!'
  # 2) Exact CI smoke check (extract smoke_require.lua from .github/workflows/ci.yml)
  unshare -rn -- "$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l /path/to/ci_smoke_require.lua
  # 3) Full default 4-suite offline contract runner
  NVIM_BIN="$NVIM_BIN" unshare -rn -- sh tests/run.sh
  # 4) Terminal-capability matrix (notermguicolors + ambiwidth=double) across all 4 suites
  for s in tests/test_entrypoint_theme.lua tests/test_render_buf_guard.lua \
           tests/test_win_chrome_actions_layout.lua tests/test_testing_grid_preview.lua; do
    unshare -rn -- "$NVIM_BIN" --headless -u NONE -i NONE --noplugin \
      --cmd 'set notermguicolors' --cmd 'set ambiwidth=double' --cmd 'set rtp+=.' -l "$s"
  done
  ```
- **Command (`0.12` attached local stdio `nvim-tui` with `vim._core.ui2` + `cmdheight = 0`)**:
  ```sh
  # Repeat for v in 0.12.0 0.12.6 inside a 120x40 local PTY (python3 pty.openpty + TIOCSWINSZ):
  unshare -rn -- "$NVIM_BIN" -u NONE -i NONE -n --noplugin \
    --cmd 'set rtp+=.' --cmd 'set mouse=' --cmd 'set cmdheight=0' \
    --cmd 'lua require("vim._core.ui2").enable({})'
  # Inside the attached session (#vim.api.nvim_list_uis() == 1): verify require("devon") purity,
  # first render (21 Devon* tokens, 1 ColorScheme autocmd), 2-pane layout + testing.grid(),
  # physical PTY resize 120x40 -> 40x12 -> 120x40, and q close.
  ```
- **Results**:
  - `NVIM v0.11.0`: **pass** (`loadfile` 17/17, exact CI `smoke_require.lua` pass, default `sh tests/run.sh` 4/4 suites pass, `notermguicolors` + `ambiwidth=double` 56/56 matrix pass); `vim._core.ui2` row **unavailable** (`0.11.0` does not ship `vim._core.ui2`).
  - `NVIM v0.12.0`: **pass** (`loadfile` 17/17, CI `smoke_require.lua` pass, default `sh tests/run.sh` 4/4 pass, `notermguicolors` + `ambiwidth=double` 56/56 matrix pass); attached local stdio `nvim-tui` (`#nvim_list_uis() == 1`, `vim._core.ui2` active, `cmdheight = 0`) **pass**.
  - `NVIM v0.12.6`: **pass** (`loadfile` 17/17, CI `smoke_require.lua` pass, default `sh tests/run.sh` 4/4 pass, `notermguicolors` + `ambiwidth=double` 56/56 matrix pass); attached local stdio `nvim-tui` (`#nvim_list_uis() == 1`, `vim._core.ui2` active, `cmdheight = 0`) **pass**.

#### Tier 2 — Experimental Grid Snapshots (`devon.testing.grid()`)

- **Command**:
  ```sh
  for v in 0.11.0 0.12.0 0.12.6; do
    NVIM_BIN="/path/to/nvim-$v/bin/nvim" unshare -rn -- sh tests/run.sh tests/test_testing_grid_preview.lua
  done
  ```
- **Results**: **pass** across `NVIM v0.11.0`, `NVIM v0.12.0`, and `NVIM v0.12.6` at all 7 concrete sizes (`40×12`, `60×20`, `80×24`, `70×55`, `120×40`, `220×65`, `320×80` — 21/21 size × build combinations), including repeatable two-redraw captures, horizontal pane placement slices, wide/combining/space fidelity, immediate post-restore capture, `extmarks()` deterministic sorting (including `nil`-vs-`0` `end_col` and `priority` in both insertion orders), and `ui2` + `cmdheight = 0` attached grid checks on `0.12.0`/`0.12.6`.

#### Tier 3 — Keyboard-Only PTY / SSH (`mouse = ""`)

- **Command (local PTY across `0.11.0`, `0.12.0`, `0.12.6`)**:
  ```sh
  # Spawned via python3 pty.openpty() (initial 120x40, TIOCSWINSZ resize to 40x12 and back to 120x40):
  unshare -rn -- "$NVIM_BIN" -u NONE -i NONE -n --noplugin \
    --cmd 'set rtp+=.' --cmd 'set mouse=' --cmd 'set clipboard=unnamed,unnamedplus'
  # With a spy vim.g.clipboard table counting provider reads/writes, drive keyboard-only:
  # g? (help open), q (close help), <C-w>l/<C-w>h (split focus), devon.yank() (assert 0 provider calls),
  # bracketed paste + <CR>/<Esc>/<C-c>, PTY resize 120x40 -> 40x12 -> 120x40, and q (close layout).
  ```
- **Results**:
  - **Local PTY (`NVIM v0.11.0`, `NVIM v0.12.0`, `NVIM v0.12.6`)**: **pass** — verified `g?` help open, `q` close (help and 2-pane layout), `<C-w>h`/`<C-w>l` split navigation, scrolling across collapse/restore resize, separate bracketed paste + `<CR>`/`<Esc>`/`<C-c>`, and `devon.yank()` writing exact raw bytes to `"` with **0** clipboard-provider reads/writes under `clipboard = "unnamed,unnamedplus"`. (Stock Neovim same-burst bracketed paste + `<CR>` control confirms Layer 2 paste-safe `prompt` `<CR>` handling is needed and scheduled for `v0.1.0`, `api_level = 1`.)
  - **Remote SSH**: **unavailable** — no remote SSH endpoint is configured in this offline qualification environment.

#### Tier 4 — Integration (Standalone vs. Host Bridge, Reported Separately)

- **Commands**:
  ```sh
  # Repeat for v in 0.11.0 0.12.0 0.12.6 (with NVIM_BIN="/path/to/nvim-$v/bin/nvim"):
  # 1) Standalone client (zero setup() calls): execute Scenario A Lua script from Section 4 above
  unshare -rn -- "$NVIM_BIN" --headless -u NONE -i NONE --noplugin \
    --cmd 'set rtp+=.' -l /path/to/quickstart_scenario_a.lua

  # 2) Simulated host-bridge load orders (standalone-before-host and host-before-client):
  #    - client-first: define user hl -> require("devon") + render + open Scenario A -> devon.setup({ highlights = ... })
  #    - host-first:   define user hl -> devon.setup({ highlights = ... }) -> require("devon") + render + open Scenario A
  #    (also covered for all 3 highlight override forms in tests/test_entrypoint_theme.lua)
  unshare -rn -- "$NVIM_BIN" --headless -u NONE -i NONE --noplugin \
    --cmd 'set rtp+=.' -l /path/to/simulated_host_fixture.lua client-first
  unshare -rn -- "$NVIM_BIN" --headless -u NONE -i NONE --noplugin \
    --cmd 'set rtp+=.' -l /path/to/simulated_host_fixture.lua host-first
  ```
- **Results**:
  - **Standalone client (zero `setup()` calls)**: **pass** on `NVIM v0.11.0`, `NVIM v0.12.0`, and `NVIM v0.12.6` — ran exact Scenario A custom `DevonWidget` 2-pane console (`float` and `split`, `q`/reopen, external `:close`, reopen & destroy races, 1-tab & 2-tab `:only` hand-back, client-scoped `close_all({ client = "spike-demo" })`) plus `owned -> borrowed_readonly -> owned` `preview` proof.
  - **Simulated host-bridge load orders**: **pass** on `NVIM v0.11.0`, `NVIM v0.12.0`, and `NVIM v0.12.6` — both standalone-before-host and host-before-client `devon.setup(...)` orders preserved user highlights and applied host theme/icons/borders cleanly across all three highlight override forms.
  - **Real unpinned `azalea.nvim` host bridge**: **unavailable** — the local `azalea.nvim` checkout (`main` `6cf2fd6` and `feat/v0.1-foundation` `a711f25`) is a documentation/specification scaffold with no `lua/` directory or executable Lua host bridge yet.

#### Phase 8 Convergence Regressions (`T040`–`T043`)

- Re-ran all 4 tiers (`sh tests/run.sh` 4/4 suites, exact CI `smoke_require.lua`, 56/56 resolution/color/icon matrix, 7/7 experimental grid sizes, 24-cycle zero-leak teardown, local PTY, `0.12` attached `vim._core.ui2` + `cmdheight = 0`, standalone Scenario A, and both simulated host load orders) across `NVIM v0.11.0`, `NVIM v0.12.0`, and `NVIM v0.12.6` plus StyLua `2.1.0` `--check .` and `git diff --check`: **pass** (including 720/720 control-key alias cases for `T041`, 9/9 shared-host `:only` hand-back cases for `T042`, 256/256 dynamic + 1,588 fixed-topology modal-split focus cases for `T043`, and live native `:buffer` switch protection for `T040`).
