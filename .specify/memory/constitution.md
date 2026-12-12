# Devon.nvim Constitution

## Core Principles

### I. Zero-Dependency Native Kernel & Strict Size Budget (NON-NEGOTIABLE)

Devon.nvim MUST be built clean-room under the [MIT License](../../LICENSE) using native Neovim APIs on the two minor lines selected under [Governance](#governance). It MUST maintain **zero third-party runtime dependencies**, **no top-level `plugin/` directory**, **<= 20 public modules at `v1.0.0`**, and **21 canonical `Devon*` highlight tokens (hard cap 24 until `v1.0.0`)**. `require("devon")`, `devon.has()`, and pure formatters (`text.compile`, `text.fit`, `kv.format`) MUST execute with zero side effects. The `default = true` `Devon*` highlight groups and the single `ColorScheme` augroup MUST initialize lazily on the first highlight-applying buffer/window operation (or `setup()`). Buffer-local autocmds MUST use `buffer` (never `buf`) and MUST NOT mix `buffer` with `pattern`.

**Rationale**: Downstream editor hosts (`poryatlas/azalea.nvim`) and standalone tool clients (`poryatlas/Hoopa`'s `hoopa-ring.nvim`) depend on Devon as a process-wide versioned singleton rather than vendoring UI glue. Side-effect-free loading, API spellings accepted at the active floor, and hard module/token caps prevent dependency bloat and upstream lock-in.

### II. Global UI, Terminal & Keyboard-Only SSH Isolation (NON-NEGOTIABLE)

Devon.nvim MUST never hijack global editor options, global UI hooks, or user keyspaces: never mutate `vim.o.winborder`, `vim.o.mouse`, or `vim.o.clipboard`; resolve visible float borders strictly as `instance > setup() > non-empty read-only vim.o.winborder > "rounded"` and pass an explicit `border` to every float (structural floats always pass `"none"`, omitting `winbar` hints on 1-row borderless floats; fit rescue degrades visible borders to `"none"` only on tiny screens); keep default `zindex < 100`; never override `vim.ui.input`, `vim.ui.select`, or `vim.notify`; never bind `<leader>` or shadow `?` (default help key `g?`, disabled by default on borrowed editable code buffers; actions default `nowait = false`); never initiate network I/O, background polling timers, or subprocess execution; never query the clipboard implicitly.

**Rationale**: Devon serves keyboard-only SSH (`mouse = ""`) consoles embedded inside arbitrary user Neovim configurations. Global option mutations, implicit clipboard reads, or idle timers break remote terminals and hijack host editor behavior.

### III. Real-Text Incremental Rendering, Stable Identity & 3-Way Ownership (NON-NEGOTIABLE)

All searchable and copyable data content MUST be compiled into real buffer lines via the shared Layer 0 `render` core (P1): normalize control bytes/tabs and measure icon slots under runtime `strdisplaywidth()` / `ambiwidth` (respecting `setcellwidths()`) before placing UTF-8 byte-range spans `[start_byte, end_byte)`. A no-op render MUST perform **0** buffer text writes, and single-row or highlight-only updates MUST leave unrelated lines, extmarks, and named marks untouched. Tables and trees MUST track logical identity by unique stable backend `id` rather than screen line numbers (P2) and restore viewport per attached window via `winsaveview()`. Buffer lifetime, text-write rights, and window ownership MUST remain strictly separated across `owned_display`/`owned_editable`, `lent_display`, and `borrowed_readonly` (`role = "code"` — never mutating text, `modifiable`, `filetype`, `undolevels`, `winfixbuf`, baseline UI `win_opts`, or focus-cue `winhighlight`) (P3).

**Rationale**: Virtual-text primary content breaks `/`, `yy`, and Visual selection; full-buffer rewrites shift marks and waste SSH bandwidth; careless buffer mutations corrupt user code and diff panes.

### IV. Multi-Resolution Craft, Window Stability & Visual Stop Lines (NON-NEGOTIABLE)

Visual polish MUST derive from disciplined, low-byte native primitives: unified `DevonStyle` (styled `DevonTitle`, `title_pos`, horizontal `padding`, clamped `DevonSize` across `40×12` to `320×80` terminals, `"ascii"` / `"unicode"` / opt-in Nerd Font v3 `"nerd"` presets without auto-detection, three `highlights` customization forms pairing explicit RGB attributes with `cterm*` fallbacks and `:checkhealth` warnings, and per-instance token-name remapping), dual-encoded status badges (text + color), fit-driven `horizontal -> vertical -> single` orientation with hysteresis, responsive O(columns) column allocation (`min_width`/`priority`/`flex`), window stability (P6: observing both `VimResized` and `WinResized`, preserving `winid`s across resizes/hides, guarding `E444` ONLY when Devon initiates closing the sole tab's last ordinary window, and unwinding nested modals by recorded `(tabpage, winid)` only while owning focus), and the single Layer 1 `chrome` owner + decoupled `actions` dispatcher (P8: L0–L5 ladder, fit rescue, coalesced `WinEnter` focus cue, overflow-only `%l/%L` / `%P`, active-window dispatch for shared buffers, and ownership-checked restore on `detach()`). Devon MUST reject all six forbidden anti-patterns in [docs/DESIGN.md](../../docs/DESIGN.md#anti-patterns), including backdrop overlay windows, `winblend`, animations/spinners, scrollbar floats, vertical padding filler rows, color-only pill badges, and per-redraw Lua callbacks (`%{%v:lua...%}`).

**Rationale**: Unclamped floats break on 4K ultrawides and portrait tmux splits, unstable windows drop focus and steal user mappings, and animated or blended overlays degrade 16-color terminals and flood SSH connections.

### V. Paste-Safe, Textlock-Safe & Request-Guarded Interaction (NON-NEGOTIABLE)

Handle-returning constructors MUST execute synchronously on the main loop; async delivery MUST be guarded by monotonic request tokens (`guard:next()` / `is_current(token)`) and `vim.in_fast_event()` scheduling (P4). Bounded streaming logs MUST set `undolevels = -1` on owned buffers before first write and bound displayed lines, queued bytes, and partial-line lengths while protecting per-window readers (P5). `prompt` MUST coalesce `on_change` outside `on_lines` textlock (`E565`) and treat `<CR>` as a commit request draining same-burst bracketed paste before reading live buffer lines (P7). `confirm` MUST preselect Cancel, guard regeneration with request tokens, and require authoritative validation in the backend at execution time. `status()` and `status_items()` MUST remain strictly pure getters.

Level-1 progress MUST survive a floor change. Devon MUST keep process-wide state by full task key, return independent snapshots in most-recent-publication order (including timestamp ties), and expire terminal state only for the matching key and generation. A future native Progress adapter MAY forward updates one way at level 2. It MUST remain optional and MUST NOT replace this store.

**Rationale**: Real SSH terminals coalesce pasted bursts with `<CR>`, and async probes arrive out of order; guarding textlock, paste ordering, and stale confirmations prevents data loss and destructive mis-clicks.

### VI. Pull-Driven Evolution, Strict Layering & Additive Versioning (NON-NEGOTIABLE)

Dependencies MUST flow strictly downward (`L3 -> L0`, `L2 -> L1 -> L0`); Layer 1 (`win`, `layout`, `chrome`, `actions`, `preview`) MUST NEVER import Layer 2 modules, communicating exclusively via Layer 0 interfaces (`DevonSelectionSource`, `DevonDoc`, `DevonWidget`, `DevonCancelToken`). Public capabilities MUST evolve additively via monotonic `api_level`, `stable` vs. `experimental` `features`, `has()`, and `require()`, with at least one full API-level deprecation window before removing any stable feature. Committed milestones serve named real consumers (`azalea.nvim`, `hoopa-ring.nvim`); Candidate Pool items MUST NOT be built until a named consumer files an issue committing to integrate them.

**Rationale**: Strict layering keeps widgets composable and testable, while consumer pull prevents speculative framework sprawl.

## Technical & Platform Constraints

Only stable releases qualify for a support line or fixed sample. Each revision MUST declare its runtime floor, two target lines and fixed CI samples. Test ordinary attached input on every sample and an attached local stdio UI using `vim._core.ui2` with `cmdheight = 0` on every listed 0.12 and 0.13 sample.

| Revision | Minimum | Target lines | Fixed Neovim samples |
| --- | --- | --- | --- |
| A and governance | `0.11.0` | `0.11.x`, `0.12.x` | `0.11.0`, `0.12.0`, `0.12.6`, `0.12.7`, `0.13.0` |
| B after authorization | `0.12.0` | `0.12.x`, `0.13.x` | `0.12.0`, `0.12.7`, `0.13.0` |

A tests `0.13.0` for transition coverage. B keeps `0.12.6` in range without sampling it. Health checks MUST describe the installed revision's targets. Only the published delivery record establishes formal support. An upstream release alone MUST NOT move the floor.

- **Compatibility** — Devon MUST exclude `0.10` shims. B MAY remove only adaptations proven exclusive to `0.11`. It MUST preserve `0.12.0` autocmd, split and target-tab measurement paths, named-mark restoration and the level-1 progress contract in Principle V.
- **Single-Process Singleton**: Devon is declared as a plugin dependency (never vendored). Hosts call `devon.setup(opts?)` once; standalone tool clients never call `setup()` and scope instances via `client` plus per-instance `DevonStyle`.
- **Forbidden Paths & Security**: Keep `plugin/`, `doc/tags`, `local.lua`, `devon.local.*`, `*.local`, `*.local/`, `*.local.*`, `*.local.*/`, `.nvimlog`, `*.log`, `nvim-pack-lock.json`, `.acceptance/`, `.backups/`, `state/`, `cache/`, `*.shada`, `*.shada.tmp.*`, `Session.vim`, `*.sw[a-p]`, `*~`, `.env`, keys, and tokens out of Git. Use generic examples and placeholder paths. Report vulnerabilities per [SECURITY.md](../../SECURITY.md).
- **Clean-Room Licensing**: Community plugins cited in [docs/DESIGN.md](../../docs/DESIGN.md) inform behavioral patterns only; never copy third-party source code.

## Development Workflow & Quality Gates

- **Topic Branches & Immutable Tags**: Develop on a dedicated topic branch or isolated `git worktree` on a topic branch. Keep development and direct pushes off `main` and `master`, never commit on a detached HEAD, never force-push, and never move or delete published tags under `refs/tags/*` (`DEVON_ALLOW_MAIN=1` is reserved strictly for rare maintainer bootstrap or release maintenance on `main`/`master`).
- **Commits & Identity Hygiene**: Follow Conventional Commits 1.0 (strict valid UTF-8, <= 100 Unicode characters, <= 72 recommended) and verify both `GIT_AUTHOR_IDENT` and `GIT_COMMITTER_IDENT`, respecting any effective `devon.allowedEmailPattern`.
- **Formatting & Automated Checks**: Format all tracked Lua files with StyLua (`stylua.toml`, 2-space indentation, Unix LF), validate POSIX hooks and `tests/run.sh` with `sh -n`, verify relative Markdown links and anchors across all tracked `.md` files, keep UTF-8 with trailing newlines and clean `git diff --check`, and run network-isolated headless checks on every fixed sample for the revision.
- **Tiered Verification Reporting** — Report commands, versions, revisions and pass, fail or unavailable results for each layer separately. Cover (1) offline headless tests (nine suites, added regressions, six layout bands covering seven sizes including both ultrawide samples, and applicable attached UI checks), (2) experimental `testing.grid()` (five screens and the one-cell round trip), (3) local PTY (22 original and five additional scenarios, `mouse = ""`, paste with `<CR>`, `yank()` without clipboard queries) and real SSH with byte counts separately, and (4) standalone and both simulated host orders, distinguishing production hosts and independent clients. Preserve failures on retry and explain evidence gaps.
- **Bilingual Documentation Parity**: Update English and Simplified Chinese pairs for `README`, `docs/PRD`, `docs/DESIGN`, `docs/ROADMAP`, and `CONTRIBUTING` together, keeping sections, explicit anchors, counts, LuaCATS definitions, API contracts, and milestones synchronized.
- **Shared Agent Skills**: Maintain Spec Kit skills under `.agents/skills/speckit-*/SKILL.md` so both Antigravity (`agy`) and Codex discover and execute them consistently without duplicate-manifest collisions.

## Governance

This constitution supersedes ad-hoc conventions and enforces the non-negotiable standards in [AGENTS.md](../../AGENTS.md), [CONTRIBUTING.md](../../CONTRIBUTING.md), [docs/PRD.md](../../docs/PRD.md), [docs/DESIGN.md](../../docs/DESIGN.md), and [docs/ROADMAP.md](../../docs/ROADMAP.md).

- **Amendment Procedure** — Amendments MUST use a topic branch and a pull request that explains the change and its semantic version. Rule changes MUST synchronize `AGENTS.md`, the pull request template and all five bilingual pairs in the same PR. Remove the temporary Sync Impact Report before committing.
- **Authority to implement B** — The [A delivery record](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863) under constitution `1.0.2` pins [`316cf0793f2a32bcbb6b05014eefa8dcf56a957f`](https://github.com/poryatlas/devon.nvim/commit/316cf0793f2a32bcbb6b05014eefa8dcf56a957f). After that publication, the separate governance amendment takes effect only when approved, merged into `main`, and verified against the actual merged text, with required PR and push checks passing, synchronized materials and no unresolved conflicts. Record the approval, version, merged commit and evidence of effectiveness. Before implementing B, verify that its separate topic branch includes that commit with `git merge-base --is-ancestor "$GOVERNANCE_SHA" HEAD`. Any missing condition blocks B.
- **Authority to change public support** — Follow the [qualification contract](../../specs/003-neovim-013-compatibility/contracts/qualification.md). For each delivery, verify both CI events against their actual checkouts. The clean local matrix and post-merge push checks MUST pass on the same final commit. Repeat local qualification if that revision changes. Only after all B criteria pass on the final revision may an authorized maintainer publish a sanitized acceptance record in the B PR discussion. Include the phase, full SHA, governing revision, minimum, lines, fixed samples, four layers, gaps and evidence links. That publication activates B support. Until then, including after a merge or any failure or revision mismatch, the accepted A commit remains the public commitment. Users on `0.11` can pin A or upgrade Neovim before using B.
- **Versioning Policy**: Constitution versions follow `MAJOR.MINOR.PATCH` semantic versioning—**MAJOR** for backward-incompatible principle removals or redefinitions, **MINOR** for newly added principles/sections or materially expanded governance requirements, and **PATCH** for non-semantic clarifications or wording fixes.
- **Compliance Review Expectations**: Every Spec Kit specification, plan, task list, and pull request MUST verify compliance with all six Core Principles and Quality Gates. Any exception or added complexity MUST be explicitly justified in writing before execution; unresolved constitution conflicts block implementation until either the artifact is corrected or the constitution is formally amended.

**Version**: 2.0.0 | **Ratified**: 2026-12-07 | **Last Amended**: 2026-12-12
