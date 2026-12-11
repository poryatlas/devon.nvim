<a name="contributing"></a>

# Contributing to devon.nvim

**English** · [简体中文](CONTRIBUTING.zh-CN.md) · [Back to README](README.md)

<a name="contributing-hooks"></a>

## Local Git Hooks

Enable the hooks once per clone from the repository root.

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

- Target native **Neovim >= 0.11.0** across `0.11.x` and `0.12.x` (rolling two-minor floor, CI targets `0.11.0`, `0.12.0`, and `0.12.6`, plus `0.12` `ui2` + `cmdheight = 0`) with **zero runtime external dependencies**, **no top-level `plugin/` directory**, **<= 20 public modules at `v1.0.0`**, and **21 canonical `Devon*` tokens (hard cap 24 until `v1.0.0`)**. Keep `require("devon")`, `has()`, `require()`, the `text.compile` and `text.fit` formatters, and `status()` and `status_items()` side-effect free. Lazily register `default = true` `Devon*` highlight groups and the single `ColorScheme` augroup on the first highlight-applying buffer or window operation (or `setup()`). [Core boundaries](docs/PRD.md#core-boundaries)
- Never mutate global `vim.o.winborder`, `vim.o.mouse`, or `vim.o.clipboard`. Resolve visible float borders via `instance > setup() > non-empty read-only vim.o.winborder > "rounded"` and pass an explicit `border` to every float (fit rescue may degrade to `"none"` on tiny screens), keep default `zindex < 100`, never override `vim.ui.input` / `vim.ui.select` / `vim.notify`, never bind `<leader>`, default actions to `nowait = false`, never shadow native `?` reverse search, never apply focus-cue `winhighlight` to `role = "code"` panes, and never introduce `winblend`, backdrop windows, animations/spinners, scrollbar floats, vertical filler rows, or per-redraw Lua callbacks (`%{%v:lua...%}`). [Isolation rules](docs/PRD.md#isolation)
- Follow the [8 engineering patterns and 6 forbidden anti-patterns](docs/DESIGN.md#engineering-patterns): normalize tabs/control bytes and measure icon slots under runtime `strdisplaywidth()` / `ambiwidth` before patching real buffer lines via the Layer 0 `render` core with UTF-8 byte spans; pair explicit RGB highlights with `cterm*` fallbacks and keep status badges dual-encoded; preserve selection and expansion by stable `id`; enforce 3-way buffer ownership (`owned`, `lent`, `borrowed` with `role = "code"`); guard async delivery with request tokens and `vim.in_fast_event()` scheduling; handle `prompt` `<CR>` as a paste-safe commit request outside textlock; preselect Cancel in `confirm` with backend-authoritative validation at execution time.
- Keep all code clean-room under the [MIT License](LICENSE). Community plugins cited in [docs/DESIGN.md](docs/DESIGN.md) serve strictly as behavioral and architectural references, never as copied source.
- Maintain complete LuaCATS (`---@class`) annotations in `lua/devon/types.lua` and evolve capabilities additively through `devon.api_level`, `stable`/`experimental` `devon.features` (14 stable and 2 experimental at level 1), `devon.has(feature)`, and `devon.require(...)`. Candidate Pool items require a named consumer and issue before implementation. [Host integration](docs/DESIGN.md#host-integration)

<a name="contributing-verification"></a>

## Verification and Bilingual Documentation

From `v0.1.0` onward, use the qualification matrix defined in the [CI workflow](.github/workflows/ci.yml). Format Lua across the entire repository with StyLua using two-space indentation and run `sh -n` on changed POSIX hooks and test runners. The default `tests/run.sh` runs nine suites with `nvim --headless -u NONE -i NONE --noplugin`. Run it under network isolation on `0.11.0`, `0.12.0`, and `0.12.6`, with the separate `ui2` driver on `0.12.0` and `0.12.6`. Keep default tests offline and deterministic. Any change touching `layout`, `chrome`, or `style` MUST exercise the **6-point multi-resolution matrix** (`40×12`, `60×20`, `80×24`, `70×55`, `120×40`, `220×65`/`320×80`, plus `notermguicolors` and `ambiwidth=double` with `"unicode"` / `"nerd"` presets).

Report commands, versions, and pass, fail, or unavailable results separately across tiers in the pull request. Include the reason for unavailable checks or versions.

| Verification tier | Coverage |
| --- | --- |
| Offline headless (`0.11` / `0.12`) | Zero-side-effect loading, capability queries, `text.compile`, `text.fit`, and status getters, single lazy highlight/ColorScheme init, late-`setup()` highlight precedence across all 3 forms, 6-point multi-resolution matrix + `notermguicolors` + `ambiwidth=double`, `0.12` `ui2` (`vim._core.ui2`, attached UI) + `cmdheight = 0`, deterministic render-cost & mark-preservation gates, 2-window buffer view & out-of-order `detach(ctx)`, `WinResized`/`VimResized`, prompt textlock safety, Cancel-default confirm and modal event order, bounded log line/byte/partial-line caps, statusline `%` escaping, and `:checkhealth devon`. |
| Grid snapshots (`experimental`) | Screen-cell layout and chrome-fit assertions via `devon.testing.grid()`, reported separately from stable contract suites while `devon.testing` remains `experimental`. |
| PTY / SSH (`mouse = ""` & redraw) | Use `tests/run_pty.py` in a real local PTY to verify keyboard-only navigation, same-burst bracketed-paste + `<CR>` prompt submission, completion-menu `<CR>`, `i_<C-c>`/`<Esc>`, orientation/resize collapse and restore, and `yank()` without implicit clipboard queries. Report real SSH and its output byte metrics separately when available. |
| Host / standalone client integration | Run the same level-1 console fixture standalone (without `setup()`) and with a simulated `azalea.nvim` bridge before and after client load. Verify `devon.setup()` merging, semantic theme links, and statusline/progress integration. Report real host and external client runs separately when available. |

See the [Base UI local results](docs/ROADMAP.md#v010-exit-criteria) and [`:help devon`](doc/devon.txt).

Update `README`, `docs/PRD`, `docs/DESIGN`, `docs/ROADMAP`, and `CONTRIBUTING` with their `.zh-CN.md` counterparts in the same change. Align section order, stable anchors, numbers, LuaCATS definitions, API contracts, and milestones. Check all relative links and fragments. Keep UTF-8, final newlines, and clean whitespace. Use generic examples and placeholder paths.

Disclose vulnerabilities through the process in [SECURITY.md](SECURITY.md).

<a name="contributing-license"></a>

## Licensing

Copyright 2026 Pory Atlas. Contributions use the [MIT License](LICENSE).
