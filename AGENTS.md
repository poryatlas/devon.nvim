# Repository Guidelines for Agents and Contributors

Read [CONTRIBUTING.md](CONTRIBUTING.md), [docs/PRD.md](docs/PRD.md),
[docs/DESIGN.md](docs/DESIGN.md), and [docs/ROADMAP.md](docs/ROADMAP.md) before
making changes.

## Non-Negotiable Rules

1. Develop on a dedicated topic branch or an isolated `git worktree` on a
   topic branch. Keep development and direct pushes off `main` and `master`,
   never commit on a detached HEAD, and never move or delete published tags
   under `refs/tags/*` (`DEVON_ALLOW_MAIN=1` is reserved strictly for rare
   maintainer bootstrap or release maintenance on `main`/`master`, never branch
   deletion, tag replacement/deletion, or force-pushing). Never force-push.
   Follow Conventional Commits 1.0 and verify both author and committer
   identities, respecting any effective `devon.allowedEmailPattern`.
2. Keep local overrides, runtime logs, generated help tags, top-level `plugin/`
   files, scratch artifacts, and credentials out of Git. This includes
   `plugin/`, `doc/tags`, `local.lua`, `devon.local.*`, `*.local`, `*.local/`,
   `*.local.*`, `*.local.*/`, `.nvimlog`, `*.log`, `nvim-pack-lock.json`,
   `.acceptance/`, `.backups/`, `state/`, `cache/`, `*.shada`, `*.shada.tmp.*`,
   `Session.vim`, `*.sw[a-p]`, `*~`, and `.env`. Use generic examples and
   placeholder paths in repository content.
3. Apply the [constitutional support policy](.specify/memory/constitution.md#governance).
   Stage A and governance keep **Neovim >= 0.11.0** across `0.11.x` and
   `0.12.x`. Test `0.11.0`, `0.12.0`, `0.12.6`, `0.12.7` and `0.13.0`.
   Begin B only after verifying the approved amendment is effective on
   `main` and its merged commit is an ancestor of the separate B branch.
   B targets **Neovim >= 0.12.0** across `0.12.x` and `0.13.x`. Test
   `0.12.0`, `0.12.7` and `0.13.0`. Keep `0.12.6` in range. Retire only
   proven `0.11`-specific adaptations. Preserve level-1 MRU order, independent
   snapshots and expiry by full key and generation. The [stage A acceptance record](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863)
   governs public support until an authorized maintainer publishes B's
   passing record for the final revision in its PR discussion.
   Use native Neovim APIs with **zero third-party runtime
   dependencies**, **no top-level `plugin/` directory**, **<= 20 public modules
   at `v1.0.0`**, and **21 canonical `Devon*` highlight tokens (hard cap 24
   until `v1.0.0`)**. Keep `require("devon")`, `has()`, and pure formatters
   (`text.compile`, `text.fit`, `kv.format`) side-effect free; lazily register
   `default = true` `Devon*` highlight groups and the single `ColorScheme`
   augroup on the first highlight-applying buffer or window operation (or
   `setup()`). Use `buffer` (never `buf`) in buffer-local autocmds, and never
   mix `buffer` with `pattern`.
4. Preserve global UI and terminal isolation: never mutate `vim.o.winborder`,
   `vim.o.mouse`, or `vim.o.clipboard`; resolve visible float borders via
   `instance > setup() > non-empty read-only vim.o.winborder > "rounded"` and
   pass an explicit `border` to every floating window (visible floats use
   configured borders unless fit rescue degrades them to `"none"` on tiny
   screens; structural floats use `"none"` and omit `winbar` hints when height
   fits only one row); keep default `zindex` below `100`; never override
   `vim.ui.input`, `vim.ui.select`, or `vim.notify`; never bind `<leader>`;
   never shadow native reverse search `?` (default help key `g?`, disabled by
   default on borrowed editable code buffers; actions default
   `nowait = false`); never apply focus-cue `winhighlight` to `role = "code"`
   panes; never set `winblend`, create backdrop overlay windows, run animation
   or spinner timers, spawn scrollbar floats, insert vertical padding filler
   rows, or install per-redraw Lua callbacks (`%{%v:lua...%}` in `winbar` or
   Lua `statuscolumn`); never initiate network I/O, background polling timers,
   or subprocess execution.
5. Follow the **eight engineering patterns** and reject all **six anti-patterns**
   in [docs/DESIGN.md](docs/DESIGN.md): normalize control bytes/tabs and
   measure icon slots under runtime `strdisplaywidth()` / `ambiwidth` before
   applying typed `DevonDoc` lines and UTF-8 byte spans via the shared Layer 0
   incremental patcher; pair explicit RGB highlights with `cterm*` fallbacks
   and keep status badges dual-encoded (text + color); track table and tree
   identity by stable backend `id` rather than screen line numbers; enforce
   3-way buffer ownership (owned display/editable vs. lent display vs. borrowed
   code/preview with `role = "code"`); guard async delivery with request tokens
   and `vim.in_fast_event()` scheduling; handle `prompt` `<CR>` as a paste-safe
   commit request outside textlock (`E565`); preselect Cancel in `confirm` with
   request-token regeneration and backend-authoritative execution validation;
   keep `status()`/`status_items()` pure; implement clean-room MIT code without
   copying third-party source.
6. Update the English and Simplified Chinese pairs for `README`, `docs/PRD`,
   `docs/DESIGN`, `docs/ROADMAP`, and `CONTRIBUTING` together. Align sections,
   explicit anchors, counts, LuaCATS types, API contracts, and milestones.
   Verify relative links and anchors, UTF-8, trailing newlines, and
   `git diff --check`. Report offline headless (including the six layout
   bands and ordinary attached input on every sample, plus attached
   `ui2` with `cmdheight = 0` on each `0.12` and `0.13` sample), experimental
   grid snapshots, local PTY and real SSH, and host / standalone client
   integration separately. Identify versions, revisions and unavailable
   checks. Keep local, PR and post-merge results separate.
