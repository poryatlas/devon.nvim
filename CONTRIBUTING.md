<a name="contributing"></a>

# Contributing to devon.nvim

**English** · [简体中文](CONTRIBUTING.zh-CN.md) · [Back to README](README.md)

For a quick offline check, run `sh tests/run.sh tests/test_entrypoint_theme.lua` from the repository root with a [supported Neovim](README.md#readme-platforms) on `PATH`. Expect `PASS tests/test_entrypoint_theme.lua`. See the [verification matrix](#contributing-verification) for the full checks.

<a name="contributing-hooks"></a>

## Local Git Hooks

Enable the hooks once per clone from the repository root. Record the previous value of `git config --local --get core.hooksPath` first. To undo the change, restore that value or run `git config --local --unset core.hooksPath` if it was unset. Verify with the same lookup.

```sh
git config --local core.hooksPath .githooks
```

- `.githooks/pre-commit` blocks detached HEAD commits and direct commits to `main`/`master` (unless `DEVON_ALLOW_MAIN=1`), validates author and committer identities, runs `git diff --cached --check`, and checks the index for forbidden paths (including top-level `plugin/` and generated `doc/tags`) and secrets across staged additions and type changes (including encrypted PKCS#8 private keys).
- `.githooks/commit-msg` validates strict UTF-8 and rejects disallowed control bytes across the entire commit message, and enforces Conventional Commits 1.0 on line 1 with a limit of 100 Unicode characters and a recommendation of 72. Prefixes `Merge `, `Revert `, `fixup! `, and `squash! ` skip the format check after passing UTF-8 and the 100-character limit.
- `.githooks/pre-push` derives the zero-object-ID sentinel from the repository's Git object format (`sha1` or `sha256`), blocks non-fast-forward updates (force-pushes) on all branches, blocks moving or deleting any published tag under `refs/tags/*` unconditionally (because downstream lockfiles pin tag commit SHAs), blocks deletion of `refs/heads/main` and `refs/heads/master` unconditionally, and blocks direct pushes to `refs/heads/main` and `refs/heads/master`. Only rare maintainer bootstrap or release maintenance may use the exceptional `DEVON_ALLOW_MAIN=1` hook override for fast-forward updates on `main` or `master`.

<a name="contributing-branches"></a>

## Topic Branches and Branch Protection

Develop on a dedicated topic branch or an isolated `git worktree` on a topic branch; do not commit on a detached HEAD. Once `origin/main` exists, branch from `origin/main` and name the branch for the change, such as `feat/table-byte-extmarks`, `fix/prompt-textlock`, or `docs/api-contract`. In an unborn repository before the first commit, either create an initial topic branch (`git checkout -b feat/initial-scaffold`) or perform rare maintainer bootstrap on `main` with `DEVON_ALLOW_MAIN=1`. Open a pull request targeting `main`. Keep development and direct pushes off `main` and `master`, never force-push, and never replace or delete published release tags.

After review and passing CI, use **Squash and merge** or **Rebase and merge**. Keep the resulting commit headers compliant with the commit convention below.

Protect `main` and `master` where present, and protect `v*` release tags against deletion or replacement. Require pull requests with an approving review, passing CI, and a linear history. Disable force pushes and branch deletion, and apply the rules to administrators.

<a name="contributing-identity"></a>

## Author and Committer Identity

Set `user.name` and `user.email` to the identity you intend to publish. Use the repository host's private commit address if you prefer to keep your personal address private. The hook rejects empty or placeholder identities, `root`, and host-local or reserved placeholder addresses (`@localhost`, `.localhost`, `.localdomain`, `.local`, `.invalid`, and `@example.{com,org,net}`).

Use `includeIf` in `~/.gitconfig` to scope settings to your checkout. Replace the example path with the location of your clone.

```gitconfig
[includeIf "gitdir:~/src/devon.nvim/"]
    path = ~/.gitconfig-devon
```

Set your identity and optional `devon.allowedEmailPattern` in the included file, or use `git config --local --edit` for per-clone settings. The hook uses the effective allowlist for both author and committer.

Check the effective identities before committing. SSH and GPG commit signing are optional.

```sh
git var GIT_AUTHOR_IDENT
git var GIT_COMMITTER_IDENT
```

<a name="contributing-files"></a>

## Local Files and Credentials

- Keep local overrides out of Git, including `local.lua`, `devon.local.*`, `*.local`, `*.local/`, `*.local.*`, and `*.local.*/`.
- Keep top-level `plugin/` absent and keep scratch files and generated state local, including `.nvimlog`, `*.log`, `nvim-pack-lock.json`, `.acceptance/`, `.backups/`, `state/`, `cache/`, `*.shada`, `*.shada.tmp.*`, `Session.vim`, `doc/tags`, and swap files (`*.sw[a-p]`, `*~`).
- Keep `.env`, keys, and credentials out of Git. Use placeholders for machine-specific paths, private repositories, hostnames, and identities in docs, fixtures, and shared diagnostics.

The hook scans paths forced into the index (including top-level `plugin/` and `doc/tags`) and symlink-to-file type changes. It scans staged additions for private keys (including encrypted PKCS#8 keys), tokens, webhooks, and credentials embedded in URLs. CI runs secret scans first across the tracked tree and pull request commit ranges (including merge-resolution diffs against every parent).

Review the index before committing.

```sh
git status --short
git diff --cached --name-status
git diff --cached --check
git diff --cached
```

<a name="contributing-commits"></a>

## Commit Message Convention

Use Conventional Commits 1.0 with a short, imperative summary and an optional scope. The header may have at most 100 characters. Aim for 72 characters or fewer.

```text
fix(prompt): dispatch on_change outside textlock
```

| Type | Use |
| --- | --- |
| `feat` | Adds a feature. |
| `fix` | Fixes a defect. |
| `docs` | Changes documentation. |
| `refactor` | Restructures code while preserving behavior. |
| `test` | Adds or changes tests. |
| `perf` | Improves performance. |
| `build` | Changes the build or dependencies. |
| `ci` | Changes continuous integration. |
| `chore` | Handles routine maintenance. |
| `revert` | Reverts an earlier change. |

Suggested scopes include `core`, `theme`, `style`, `text`, `render`, `buf`, `guard`, `win`, `popup`, `split`, `layout`, `chrome`, `actions`, `help`, `preview`, `tabs`, `table`, `tree`, `log`, `kv`, `prompt`, `confirm`, `select`, `composer`, `decor`, `status`, `health`, `testing`, `docs`, `ci`, and `repo`. Keep one logical change per commit. Mark breaking changes with `!` before the header colon or a `BREAKING CHANGE:` footer.

<a name="contributing-contracts"></a>

## Development Contracts

Keep changes within the [product requirements](docs/PRD.md), [architecture and API design](docs/DESIGN.md), and [roadmap](docs/ROADMAP.md) (including [stop lines](docs/ROADMAP.md#stop-lines)).

- Support native **Neovim >= 0.12.0** across `0.12.x` and `0.13.x` (rolling two-minor floor) with **zero runtime external dependencies**, **no top-level `plugin/` directory**, **19 core modules (<= 20 public modules at `v1.0.0`)**, and **21 canonical `Devon*` tokens (hard cap 24 until `v1.0.0`)**. Keep `require("devon")`, `has()`, `require()`, the `text.compile`, `text.fit` and `kv.format` formatters, and `status()` and `status_items()` side-effect free. Lazily register `default = true` `Devon*` highlight groups and the single `ColorScheme` augroup on the first highlight-applying buffer or window operation (or `setup()`). [Core boundaries](docs/PRD.md#core-boundaries)
- Never mutate global `vim.o.winborder`, `vim.o.mouse`, or `vim.o.clipboard`. Resolve visible float borders in order of precedence from the instance, `setup()`, non-empty read-only `vim.o.winborder`, then `"rounded"`. Pass an explicit `border` to every float (fit rescue may degrade to `"none"` on tiny screens), keep default `zindex < 100`, never override `vim.ui.input` / `vim.ui.select` / `vim.notify`, never bind `<leader>`, default actions to `nowait = false`, never shadow native `?` reverse search, never apply focus-cue `winhighlight` to `role = "code"` panes, and never introduce `winblend`, backdrop windows, animations/spinners, scrollbar floats, vertical filler rows, or per-redraw Lua callbacks (`%{%v:lua...%}`). [Isolation rules](docs/PRD.md#isolation)
- Follow the [8 engineering patterns and 6 forbidden anti-patterns](docs/DESIGN.md#engineering-patterns): normalize tabs/control bytes and measure icon slots under runtime `strdisplaywidth()` / `ambiwidth` before patching real buffer lines via the Layer 0 `render` core with UTF-8 byte spans; pair explicit RGB highlights with `cterm*` fallbacks and keep status badges dual-encoded; preserve selection and expansion by stable `id`; enforce 3-way buffer ownership (`owned`, `lent`, `borrowed` with `role = "code"`); guard async delivery with request tokens and `vim.in_fast_event()` scheduling; handle `prompt` `<CR>` as a paste-safe commit request outside textlock; preselect Cancel in `confirm` and require backend validation at execution time.
- Keep all code clean-room under the [MIT License](LICENSE). Community plugins cited in [docs/DESIGN.md](docs/DESIGN.md) serve strictly as behavioral and architectural references, never as copied source.
- Maintain complete LuaCATS (`---@class`) annotations in `lua/devon/types.lua` and evolve capabilities additively through `devon.api_level`, `stable`/`experimental` `devon.features` (14 stable keys at level 1, 24 at level 2, plus 2 experimental keys at each level), `devon.has(feature)`, and `devon.require(...)`. Candidate Pool items require an issue and an adoption commitment from a named consumer before implementation. [Host integration](docs/DESIGN.md#host-integration)

<a name="contributing-verification"></a>

## Verification and Bilingual Documentation

Use the [CI workflow](.github/workflows/ci.yml) and the [004 verification matrix](specs/004-v02-preview-telemetry/quickstart.md#matrix). Check Lua with StyLua 2.1.0 (two spaces) and POSIX hooks and runners with `sh -n`. Test `v0.2.0` on `0.12.0`, `0.12.7` and `0.13.0`. Version `0.12.6` remains in range outside the fixed sample set. Verify official archives and matching runtimes before switching to an isolated network namespace (`unshare -rn`) with a fresh home and XDG directories per command. Keep tests offline and deterministic.

Use a separate clean checkout for each baseline, trial, candidate, and delivery. Set `DEVON_PHASE=B`, `DEVON_EXPECTED_SHA` from the recorded full commit, and `DEVON_NVIM_ROOT` to the parent of the extracted releases. Check the revision and the full working tree, including untracked files, before and after testing. Within the guide's isolated environment, `NVIM_BIN` selects the current version. The 004 matrix produces 18 rows in `results.tsv`, six commands per version. Check the exit status and individual cases for every row. Missing versions or cases, timeouts, signals and nonzero exits fail qualification.

For shared input, start in each window and test both staying there and switching windows. Compare one input burst with separate keystrokes. For cleanup, reverse the client release order and check text, views and write ownership after a failed attempt and retry.

| Verification layer | Commands and evidence per version |
| --- | --- |
| Offline headless | Run `sh tests/run.sh` (9/9, `--headless -u NONE -i NONE --noplugin`). Check pure loading, queries, formatters and status reads, lazy highlights, all three late theme overrides, incremental writes, marks, independent views, resize, textlock, modal events, bounded logs, literal percentages and health. |
| Ordinary attached UI | Run `"$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua plain`. Exercise real input, resize, preview approval and zoom. Compare native progress with a direct control at 120×40. Verify one visible 37% update and successful removal. |
| Attached ui2 | Run `"$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua` with `cmdheight = 0`. Check command-line overlap, float stacking, prompt paste, review visibility, focus and zoom. |
| Experimental grid | Run `sh tests/run.sh tests/test_testing_grid_preview.lua`. Record the five original screens, the one-cell round trip, level-2 output, resize notifications, and handle cleanup separately. |
| Local PTY and real SSH | Run `python3 tests/run_pty.py --nvim "$NVIM_BIN"` with `mouse = ""`. Report the original 22/22, compatibility 5/5, 004 cases (12/12) and terminal-entry cases (5/5) separately. Retain paste and Enter in one burst, completion, Ctrl-C, Esc, recording, search, copying, explicit close, viewport restoration and clipboard isolation. Exercise preview scrolling, approval, tree cells, shared log pause and zoom. Record terminal settings and both byte directions for real SSH separately. |
| Native real scenarios, tmux and upgrade probes | Run `sh tests/check_nvim_compat.sh --nvim "$NVIM_BIN" --profile ci --mode strict --skip-existing` (combining `tests/test_real_scenarios.lua`, `tests/test_compat_ui2.lua`, `tests/bench_baseline.lua`, and `python3 tests/run_tmux_pty.py` for offline `tmux` resize with 0 idle bytes and native `:terminal` coexistence). Report `ci` vs `stress` profiles, 5-workload write counts and timings, `vim.deprecate` findings, and the scheduled/manual [compat-bench workflow](.github/workflows/compat-bench.yml) (`stress`, Neovim `nightly` advisory sentinel, and `macos-latest` calibration) separately from required PR checks and real SSH. |
| Standalone and host integration | Run `sh tests/run.sh tests/test_matrix_host.lua`. Report the unchanged [level-1 client](tests/fixture_level1_console.lua) and the [level-2 client](tests/fixture_level2_console.lua) separately, each 3/3 per version. Test standalone without `setup()`, host first and client first. Verify setup merging, theme links, progress, statusline, health, approval and cleanup. Report a pinned `azalea.nvim`, real clients with and without the host, and macOS calibration separately. |

Grid and host reruns count only once in the nine suites. The [level-2 checks](specs/004-v02-preview-telemetry/quickstart.md#stages) cover the complete public API and fallback behavior. A client requiring `confirm.preview` must disable execution if it is missing. Verify all six layout bands (`40×12`, `60×20`, `80×24`, `70×55`, `120×40`, and both `220×65` and `320×80`), plus `notermguicolors` and `ambiwidth=double` with `"unicode"` and `"nerd"`.

Use the [pull request template](.github/PULL_REQUEST_TEMPLATE.md) to separate local, pull request, and post-merge `main` results by version and layer. Keep failed attempts, explain unavailable checks, and compare actual checkouts against event revisions. Repeat the complete local run if the delivery commit changes. Record task completion only in the development checkout. Carry post-merge checks by task ID into the next topic branch or a separate progress commit referencing the [original delivery record](specs/003-neovim-013-compatibility/contracts/qualification.md#验收检出与进度记录). Leave the tested revision intact. Later commits need their own qualification for delivery.

**Support history.** After [stage A](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863), the [governance amendment](https://github.com/poryatlas/devon.nvim/pull/4) updated the [constitution](.specify/memory/constitution.md#governance) from `1.0.2` to `2.0.0`. The [stage B acceptance record](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813) for `30edc9549392b65a5d8a929d266154f3eabe6fd3` established the current support floor. Users on `0.11` can [pin A or upgrade](README.md#readme-platforms).

[Historical results](specs/004-v02-preview-telemetry/research.md) apply only to their recorded revisions. Repeat the 004 matrix on the release commit. Preserve level-1 progress in most-recent-first order with independent snapshots and expiry by full key and generation. Native display requires explicit host opt-in and leaves business state under client control.

Compare `git rev-parse 'v0.2.1^{commit}'` with the full commit SHA in the [release notes](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.1). For `v0.1.0`, compare `git rev-parse 'v0.1.0^{commit}'` with the [Base UI release results](docs/ROADMAP.md#v010-exit-criteria). Pin the verified commit in downstream lockfiles. Never move or delete a published tag. See [`:help devon`](doc/devon.txt) for the API.

Update `README`, `docs/PRD`, `docs/DESIGN`, `docs/ROADMAP`, and `CONTRIBUTING` with their `.zh-CN.md` counterparts in the same change. Align section order, stable anchors, numbers, LuaCATS definitions, API contracts, and milestones. Check all relative links and fragments. Keep UTF-8, final newlines, and clean whitespace. Use generic examples and placeholder paths.

Disclose vulnerabilities through the process in [SECURITY.md](SECURITY.md).

<a name="contributing-license"></a>

## Licensing

Copyright 2026 Pory Atlas. Contributions use the [MIT License](LICENSE).
