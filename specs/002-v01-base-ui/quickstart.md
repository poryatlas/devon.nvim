# Quickstart Validation Guide: v0.1.0 Base UI (`api_level = 1`)

**Feature**: `002-v01-base-ui` | **Branch**: `feat/v0.1-base-ui` | **Spec**: [spec.md](spec.md)

This guide summarizes how to validate the `v0.1.0` (`api_level = 1`) deliverables end-to-end across all four verification tiers. Refer to [data-model.md](data-model.md) and [contracts/](contracts/layer2-widgets.md) for authoritative API signatures, state transitions, and invariants.

## 1. Prerequisites

- Enable repository Git hooks once per clone:
  ```sh
  git config --local core.hooksPath .githooks
  ```
- Host / CI toolchain:
  - Neovim `>= 0.11.0` (CI qualification targets: `0.11.0`, `0.12.0`, `0.12.6`)
  - `python3` (standard library `pty` for Tier 3 PTY tests and Markdown link verification)
  - StyLua `v2.1.0` (`stylua --check .`)
  - Linux `unshare -rn` (or CI `sudo-netns`) for network-isolated offline runs

## 2. Static & Hygiene Checks

```sh
stylua --check .
for f in tests/run.sh .githooks/pre-commit .githooks/commit-msg .githooks/pre-push; do
  sh -n "$f"
done
.githooks/pre-commit --check-tracked-paths
.githooks/pre-commit --check-tracked-secrets
git diff --check
```

Verify repository invariants:
- `0` files under `plugin/` and `doc/tags` untracked.
- Committed public core module count in `lua/devon/` equals `18` (`<= 20` cap; excluding `types.lua` and `testing.lua`).
- Zero `require("devon.<L2>")` inside Layer 0/1 modules and zero `buf =` in buffer-local `nvim_create_autocmd` calls.

## 3. Running the Four Verification Tiers

Report exact commands, Neovim versions, and pass/fail/unavailable results separately for each tier (per [qualification-matrix.md](contracts/qualification-matrix.md)):

```sh
# Tier 1a — Offline headless contracts (including 6-point matrix, render-cost, multi-window, status/health)
unshare -rn -- env NVIM_BIN=nvim sh tests/run.sh

# Tier 1b — Offline Neovim 0.12 ui2 (attached local stdio RPC UI) + cmdheight = 0
unshare -rn -- env NVIM_BIN=nvim-0.12.6 nvim-0.12.6 --headless -u NONE -i NONE --noplugin \
  -l tests/test_ui2_driver.lua

# Tier 2 — Experimental headless grid snapshots (reported separately)
unshare -rn -- env NVIM_BIN=nvim nvim --headless -u NONE -i NONE --noplugin \
  --cmd 'set rtp^=.' -l tests/test_testing_grid_preview.lua

# Tier 3 — Real local PTY fixtures (bracketed paste + <CR>, pumvisible <CR>, i_<C-c>, mouse="", yank())
python3 tests/run_pty.py --nvim nvim

# Tier 4 — Preserved level-1 console fixture (standalone, host-before-client, client-before-host)
unshare -rn -- env NVIM_BIN=nvim nvim --headless -u NONE -i NONE --noplugin \
  --cmd 'set rtp^=.' -l tests/test_matrix_host.lua
```

## 4. End-to-End Acceptance Checklist

1. **Table & Tree (US1)**. Verify that 500-row and 500-node no-op renders and highlight-only changes issue zero buffer writes. Check single-cell mark preservation, span precedence, atomic duplicate-ID rejection, and `60×20` column dropping alongside action hints. After `:render()`, verify `:get(id)` and `_membership(id)` see the accepted data immediately while actions still resolve the currently painted rows. After commit, the same selection source uses the new order without rebind. Force a paint and its single guarded recovery to fail. Both selection queries should return `nil`, with exactly two attempts until fresh inputs or an attachment change permit a new commit. Check pre-mount and hidden renders, and narrowest-window width and independent views with zero writes on focus change. [Layer 2 widget contracts](contracts/layer2-widgets.md)
2. **Bounded Streaming Log (US2)**. Verify owned `undolevels = -1` and guarded undo on `lent_display`, ANSI and `\r` stripping across chunks, and all three caps. From a real fast event, send the very first append to an unmounted log and verify that buffer allocation waits for the main loop. Check `#line + 1` accounting with a cap of one byte, UTF-8-safe clamp and oldest eviction, two-window reader protection, and silent post-destroy appends. [Log contract](contracts/layer2-widgets.md#3-devonlog-luadevonloglua)
3. **Prompt & Confirm (US3)**. Verify occupied-pane takeover, refused-swap rollback, successful release, `n_q` isolation, preflight rejection, and `close_all()` in a caller-lent layout. After an embedded commit is accepted, force a `BufEnter` redirect or competing writer during release. Verify the successor survives and the prompt emits `"cancel"()` → `"close"(nil)` → `done(nil)` once with zero `"submit"` events. Check Cancel default, independent `bind` / `cancel_on` cancellation, background focus, frozen event order and payloads, and rejection of reserved options. For PTY paste, run both join modes in floating and embedded prompts. With `join_newlines = "\n"`, `a\n\nb` must commit as `"a\n\nb"` and `" a\n\nb "` as `" a\n\nb "`. With the default `" "`, they must commit as `"a  b"` and `" a  b "`. Verify completion-menu `<CR>`, `i_<C-c>` / `<Esc>`, and chaining. [Modal contracts](contracts/layer2-widgets.md#modal-handle-events) · [PTY fixtures](contracts/qualification-matrix.md#tier-3-pty)
4. **Host Feedback, Health & Vimdoc (US4)**. Verify `api_level = 1`, 14 stable and 2 experimental keys, and pure status getters. Check status widths below, equal to, and above the suffix width. Exercise real fast-event notifications with main-loop-only sinks, stale generation guards after removal and recreation, fresh `progress_sink(item)` snapshots, throttling, and `User DevonStatus`. Check live health diagnostics across runtime `ambiwidth` / `setcellwidths()` changes and verify all four `:help devon` recipes with `doc/tags` absent from Git. [Layer 3 contracts](contracts/layer3-host-and-docs.md)
5. **Multi-Resolution, `0.12` `ui2` & Dual Fixture (US5)**. Verify all six resolutions, `notermguicolors`, `ambiwidth = "double"` with `"unicode"` and `"nerd"`, and `0.12` `ui2` with `cmdheight = 0`. Verify the seeded detail widget survives `horizontal -> vertical -> single -> horizontal`, an actual hide/show in single mode, and a separate close/open cycle. Run the same console fixture in standalone, host-before-client, and client-before-host modes. [Qualification matrix](contracts/qualification-matrix.md)

## 5. Local qualification record (2026-12-10)

Linux x86_64, StyLua 2.1.0, official Neovim release archives verified against
the SHA-256 digests pinned in CI. Each process ran inside `unshare -rn`.
`NVIM_BIN` selects the absolute executable for the version in each column.
The smoke script is the `smoke_require.lua` heredoc in the
[CI workflow](../../.github/workflows/ci.yml).

| Check | 0.11.0 | 0.12.0 | 0.12.6 | Success criteria |
| --- | --- | --- | --- | --- |
| Offline smoke and all nine headless suites | Pass | Pass | Pass | SC-001, SC-002, SC-003, SC-004, SC-005 |
| Attached stdio RPC UI, `ui2`, `cmdheight=0` | Outside version scope | Pass | Pass | SC-003, SC-005 |
| Experimental grid, six resolutions including both ultrawide sizes | Pass | Pass | Pass | SC-002, SC-004 |
| Local TUI through a real PTY | 22/22 | 22/22 | 22/22 | SC-003, SC-005 |
| Same console standalone, host-first and client-first | 3/3 | 3/3 | 3/3 | SC-006 |

From the repository root, use the pinned binary for each run:

```sh
unshare -rn -- "$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l "$SMOKE_SCRIPT"
unshare -rn -- sh tests/run.sh
# Neovim 0.12 only
unshare -rn -- "$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua
unshare -rn -- sh tests/run.sh tests/test_testing_grid_preview.lua tests/test_matrix_host.lua
unshare -rn -- python3 tests/run_pty.py --nvim "$NVIM_BIN"
```

The PTY suite drives the local terminal. The host fixture simulates the
`azalea.nvim` bridge. Remote SSH and an installed production host were outside
this run. The help recipes were opened using tags built in a temporary copy.
