# Devon.nvim Constitution

## Core Principles

### I. Zero-Dependency Native Kernel & Strict Size Budget (NON-NEGOTIABLE)

Devon.nvim MUST be built clean-room under the [MIT License](../../LICENSE) on native **Neovim >= 0.11.0** (`0.11.x` and `0.12.x`, rolling two-minor floor; CI qualification targets `0.11.0`, `0.12.0`, and `0.12.6`, plus a `0.12` `ui2` + `cmdheight = 0` row) with **zero third-party runtime dependencies**, **no top-level `plugin/` directory**, **<= 20 public modules at `v1.0.0`**, and **21 canonical `Devon*` highlight tokens (hard cap 24 until `v1.0.0`)**. `require("devon")`, `devon.has()`, and pure formatters (`text.compile`, `text.fit`, `kv.format`) MUST execute with zero side effects; `default = true` `Devon*` highlight groups and the single `ColorScheme` augroup MUST initialize lazily on the first highlight-applying buffer/window operation (or `setup()`). Buffer-local autocmds MUST use `buffer` (never `buf`) and MUST NOT mix `buffer` with `pattern`.

**Rationale**: Downstream editor hosts (`poryatlas/azalea.nvim`) and standalone tool clients (`poryatlas/Hoopa`'s `hoopa-ring.nvim`) depend on Devon as a process-wide versioned singleton rather than vendoring UI glue. Side-effect-free loading, portable `0.11.0` API spellings, and hard module/token caps prevent dependency bloat and upstream lock-in.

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

**Rationale**: Real SSH terminals coalesce pasted bursts with `<CR>`, and async probes arrive out of order; guarding textlock, paste ordering, and stale confirmations prevents data loss and destructive mis-clicks.

### VI. Pull-Driven Evolution, Strict Layering & Additive Versioning (NON-NEGOTIABLE)

Dependencies MUST flow strictly downward (`L3 -> L0`, `L2 -> L1 -> L0`); Layer 1 (`win`, `layout`, `chrome`, `actions`, `preview`) MUST NEVER import Layer 2 modules, communicating exclusively via Layer 0 interfaces (`DevonSelectionSource`, `DevonDoc`, `DevonWidget`, `DevonCancelToken`). Public capabilities MUST evolve additively via monotonic `api_level`, `stable` vs. `experimental` `features`, `has()`, and `require()`, with at least one full API-level deprecation window before removing any stable feature. Committed milestones serve named real consumers (`azalea.nvim`, `hoopa-ring.nvim`); Candidate Pool items MUST NOT be built until a named consumer files an issue committing to integrate them.

**Rationale**: Strict layering keeps widgets composable and testable, while consumer pull prevents speculative framework sprawl.

## Technical & Platform Constraints

- **API Floor & Co-Evolution**: Target **Neovim >= 0.11.0** (`0.11.x` / `0.12.x`) with zero `0.10` compatibility shims; advance the floor to `0.12` and retire `0.11` polyfills (including the `status` MRU polyfill) once Neovim `0.13` ships. Track a dedicated `0.12` `ui2` (`vim._core.ui2`, attached local stdio UI) + `cmdheight = 0` CI row starting in `v0.1.0`.
- **Single-Process Singleton**: Devon is declared as a plugin dependency (never vendored). Hosts call `devon.setup(opts?)` once; standalone tool clients never call `setup()` and scope instances via `client` plus per-instance `DevonStyle`.
- **Forbidden Paths & Security**: Keep `plugin/`, `doc/tags`, `local.lua`, `devon.local.*`, `*.local`, `*.local/`, `*.local.*`, `*.local.*/`, `.nvimlog`, `*.log`, `nvim-pack-lock.json`, `.acceptance/`, `.backups/`, `state/`, `cache/`, `*.shada`, `*.shada.tmp.*`, `Session.vim`, `*.sw[a-p]`, `*~`, `.env`, keys, and tokens out of Git. Use generic examples and placeholder paths. Report vulnerabilities per [SECURITY.md](../../SECURITY.md).
- **Clean-Room Licensing**: Community plugins cited in [docs/DESIGN.md](../../docs/DESIGN.md) inform behavioral patterns only; never copy third-party source code.

## Development Workflow & Quality Gates

- **Topic Branches & Immutable Tags**: Develop on a dedicated topic branch or isolated `git worktree` on a topic branch. Keep development and direct pushes off `main` and `master`, never commit on a detached HEAD, never force-push, and never move or delete published tags under `refs/tags/*` (`DEVON_ALLOW_MAIN=1` is reserved strictly for rare maintainer bootstrap or release maintenance on `main`/`master`).
- **Commits & Identity Hygiene**: Follow Conventional Commits 1.0 (strict valid UTF-8, <= 100 Unicode characters, <= 72 recommended) and verify both `GIT_AUTHOR_IDENT` and `GIT_COMMITTER_IDENT`, respecting any effective `devon.allowedEmailPattern`.
- **Formatting & Automated Checks**: Format all tracked Lua files with StyLua (`stylua.toml`, 2-space indentation, Unix LF), validate POSIX hooks and `tests/run.sh` with `sh -n`, verify relative Markdown links and anchors across all tracked `.md` files, keep UTF-8 with trailing newlines and clean `git diff --check`, and run network-isolated headless checks across Neovim `0.11.0`, `0.12.0`, and `0.12.6`.
- **Tiered Verification Reporting**: Report exact commands, Neovim versions, and pass/fail/unavailable results separately across four tiers: (1) offline headless (`0.11`/`0.12`, including the 6-point multi-resolution matrix and `0.12` `ui2`), (2) experimental grid snapshots (`testing.grid()`), (3) PTY / SSH (`mouse = ""`, bracketed paste + `<CR>`, `yank()` without clipboard queries), and (4) host / standalone client integration.
- **Bilingual Documentation Parity**: Update English and Simplified Chinese pairs for `README`, `docs/PRD`, `docs/DESIGN`, `docs/ROADMAP`, and `CONTRIBUTING` together, keeping sections, explicit anchors, counts, LuaCATS definitions, API contracts, and milestones synchronized.
- **Shared Agent Skills**: Maintain Spec Kit skills under `.agents/skills/speckit-*/SKILL.md` so both Antigravity (`agy`) and Codex discover and execute them consistently without duplicate-manifest collisions.

## Governance

This constitution supersedes ad-hoc conventions and enforces the non-negotiable standards in [AGENTS.md](../../AGENTS.md), [CONTRIBUTING.md](../../CONTRIBUTING.md), [docs/PRD.md](../../docs/PRD.md), [docs/DESIGN.md](../../docs/DESIGN.md), and [docs/ROADMAP.md](../../docs/ROADMAP.md).

- **Amendment Procedure**: Any change to this constitution MUST be proposed on a topic branch via pull request, include a clear rationale, keep dependent repository docs (`AGENTS.md`, `CONTRIBUTING*`, `docs/PRD*`, `docs/DESIGN*`, `docs/ROADMAP*`) synchronized when rules change, and remove any temporary top-of-file Sync Impact Report comment before committing.
- **Versioning Policy**: Constitution versions follow `MAJOR.MINOR.PATCH` semantic versioning—**MAJOR** for backward-incompatible principle removals or redefinitions, **MINOR** for newly added principles/sections or materially expanded governance requirements, and **PATCH** for non-semantic clarifications or wording fixes.
- **Compliance Review Expectations**: Every Spec Kit specification, plan, task list, and pull request MUST verify compliance with all six Core Principles and Quality Gates. Any exception or added complexity MUST be explicitly justified in writing before execution; unresolved constitution conflicts block implementation until either the artifact is corrected or the constitution is formally amended.

**Version**: 1.0.2 | **Ratified**: 2026-12-07 | **Last Amended**: 2026-12-08
