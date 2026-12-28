**English** · [简体中文](ROADMAP.zh-CN.md) · [Back to README](../README.md) · [PRD](PRD.md) · [Design](DESIGN.md)

<a name="roadmap"></a>

# Devon.nvim Roadmap

Devon.nvim is **the SSH-safe, zero-dependency, versioned native Lua UI kernel for Neovim frontends to external tools**. Base UI (`api_level = 1`) builds on the qualified `v0.0.x` substrate (`api_level = 0`). [PR #2](https://github.com/poryatlas/devon.nvim/pull/2) merged into `main` by rebase. After the [`v0.1.0`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.1.0) release, [PR #8](https://github.com/poryatlas/devon.nvim/pull/8) introduced [`v0.2.0`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.0), which extends this API to level 2. [`v0.2.1`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.1) fixes lost input when opening a prompt from Terminal mode and keeps API level 2.

This roadmap follows three governance rules:

1. **Named-consumer pull before speculative build:** Committed work serves concrete, named consumers first—`poryatlas/azalea.nvim` (`v0.1.0`) and `poryatlas/Hoopa`'s `hoopa-ring.nvim` (`v0.2.0` Committed). Candidate items stay in the pool until a named consumer opens an issue committing to integrate them.
2. **Stability tiers (`stable` vs. `experimental`):** Stable modules and `devon.features` entries are versioned under cumulative `api_level` with at least one full API-level deprecation window before removal. Experimental surfaces (such as `devon.testing` and `testing.grid()`) are listed separately and may evolve across minors.
3. **Hard size budget:** Keep the `v1.0.0` surface within **<= 20 public modules** and **<= 24 highlight tokens** (21 canonical tokens in `v0.1.0`).

<a name="roadmap-overview"></a>

## Release Overview

| Release | Outcome | Downstream milestone alignment |
| --- | --- | --- |
| [v0.0.x](#v00x) | Pre-release substrate spike (`api_level = 0`): Layer 0 `render` patcher, 3-way buffer ownership, `win`/2-pane `layout`/`DevonWidget` mount, `chrome`/`actions`, and experimental headless `testing.grid()` validation. | Targets an unpinned `azalea.nvim` branch before locking `lazy-lock.json`. |
| [v0.1.0](#v010) | **Released.** Frozen `api_level = 1` core substrate, 21 `Devon*` tokens + 3 highlight forms, `"ascii"`/`"unicode"`/`"nerd"` icon presets, `DevonStyle`/`DevonSize` clamps, L0–L5 `chrome` ladder + focus cue, two-pane `orientation` + hysteresis, responsive column allocation, core widgets (`table`, `tree`, strip-only `log`, paste-safe `prompt`, `confirm`), Layer 3 APIs + host `progress_sink` hook, 6-point resolution matrix, and deterministic render-cost and local PTY gates. | `poryatlas/azalea.nvim` pinned this commit in [`lazy-lock.json`](https://github.com/poryatlas/azalea.nvim/blob/be940f75149e4be367e3a0d54a120717058676d0/lazy-lock.json#L3). |
| [v0.2.0](#v020) | **API level 2.** `preview.follow`, composed preview `confirm` with `mark_stale` and regeneration tokens, `tree:update_node` + right-aligned columns + indent narrowing + lazy `on_expand`, `kv.format`, `log` `pause()`/`resume()`, `layout:toggle_zoom()`, nested `DevonLayoutBox` vertical flipping, built-in `0.12+` `progress_sink` adapter. **Candidate Pool (pull-gated).** `tabs`, multi-select/`ctx.ids`, `ctx.col_id`, `sticky_header`, `section = true`, `match`, `select`. | Targets `poryatlas/Hoopa` (`hoopa-ring.nvim` in `Hoopa v0.3`) and `azalea.nvim` `v0.2+` frontends. |
| [Candidate Profile](#candidate-profile) | The **Review / Approval Profile** includes float + pane-embeddable `composer` (`on_persist`, `VimLeavePre`), extmark `decor` anchors + `m'` nav, `layout:set_root()`, and multi-window `role = "code"` diff verification (`:tabnew` + split documented as recipe). | Activated only when a named review/approval consumer files an issue committing to integrate it. |
| [v1.0.0](#v100) | Stable `v1` Lua/LuaCATS contracts, deprecation policy, `<= 20` public module cap verified, calibrated Linux latency baselines (+ reported macOS & PTY SSH byte metrics), real `azalea.nvim` pin, and `>= 2` independent external consumers. | Matches `azalea.nvim` `v1.0` Base UI contract freeze. |
| [Future](#future) | Adopt newly stabilized upstream Neovim window, extmark, `ui2`, and accessibility APIs within our [stop lines](#stop-lines) and [co-evolution rules](#co-evolution). | Evaluated against isolation, module cap, and SSH budgets. |

<a name="v00x"></a>

## v0.0.x — Pre-Release Substrate Spike (`api_level = 0`)

<a name="v00x-deliverables"></a>

### Deliverables

- Bootstrap `stylua.toml`, `lua/devon/types.lua`, and `tests/run.sh` across the original CI targets `0.11.0`, `0.12.0`, and `0.12.6`.
- Prototype the shared substrate before cutting any immutable `v0.1.0` tag: Layer 0 `render` (`DevonSpan`/`DevonLine`/`DevonDoc` + incremental patching + `DevonSelectionSource`), `buf` 3-way attachment modes, `guard` request/cancel tokens, Layer 1 unified `win` engine + 2-pane `DevonLayout`/`DevonPane`/`DevonWidget` mount protocol + `chrome` slots + `actions`, and `DevonHandle`.
- Validate ergonomics with a caller-rendered custom detail pane and an unpinned `azalea.nvim` integration branch so layout/handle/widget shapes are battle-tested before freezing `api_level = 1`.

<a name="v00x-exit-criteria"></a>

### Exit Criteria

- Verify zero-side-effect `require("devon")`, `has(unknown)`, and pure `text.compile`/`text.fit`, single lazy highlight/ColorScheme init, and late host `setup({ highlights = ... })` overriding Devon's built-in defaults while preserving user/colorscheme overrides.
- Confirm no known blocker for adding Layer 1 `preview.follow` cleanly on top of `DevonPane` and `DevonWidget` in `v0.2.0`.
- Verify `devon.testing` screen-cell snapshot helper `testing.grid()` runs deterministically in offline headless mode (flagged `experimental` outside `api_level`).

<a name="v010"></a>

## v0.1.0 — Frozen Core Substrate, Visual Polish, and Multi-Resolution Base UI (`api_level = 1`)

<a name="v010-deliverables"></a>

### Deliverables

The Base UI implementation comprises **18 core modules**, type-only `types.lua`, and experimental `testing.lua`. Level 1 rejects layout `root` and the confirm fields `preview`, `on_regenerate`, `arm_delay_ms`, `enabled` and `reason`. The [level 2 API](#v020) implements `toggle_zoom`, `mark_stale` and lazy `has_children` expansion.

- Ship [`:help devon`](../doc/devon.txt) (including recipes for `vim.g.have_nerd_font` wiring, file-icon `DevonFragment` composition, `blend()`, and `:tabnew` + split tabpage workspaces), complete `lua/devon/types.lua`, and `experimental` `devon.testing` headless snapshot/grid/fast-event helpers.
- Freeze **Layer 0** (`theme`, `style`, `text`, `render`, `buf`, `guard`):
  - **21 lazy `default = true` `Devon*` tokens** (cap 24 until `v1.0.0`), all three `setup({ highlights })` forms (link string, attribute table with `cterm*` health warning, `DevonThemeCtx` function inside `pcall`), default-tracking late `setup()`, per-instance token-name remapping (`DevonStyle.highlights`), and single lazy `ColorScheme` augroup.
  - **14-slot icon catalog** (cap 20) with built-in `"ascii"` (default), `"unicode"`, and opt-in Nerd Font v3 `"nerd"` presets (never auto-detected), partial overrides, runtime `strdisplaywidth()` padding, `"unicode"` `ambiwidth=double` fallback to `"ascii"`, and `:checkhealth` width advisories.
  - **`DevonStyle` & clamped `DevonSize`:** unified `title` (`DevonTitle`), `title_pos`, horizontal `padding` (floats `1`, splits `0`, zero trailing spaces, zero vertical filler rows), read-only `vim.o.winborder` fallback chain (`instance > setup() > non-empty vim.o.winborder > "rounded"`), `role = "code"`, and `zindex < 100`.
  - Pure `text.compile` & `text.fit` with tab/control normalization; public `render.apply` incremental patcher + pure O(columns) responsive column allocator (`min_width`/`priority`/`flex`, `+N cols`) + `DevonSelectionSource`; 3-way buffer ownership + `yank()`; request/cancel tokens + per-tick coalescing.
- Freeze **Layer 1** (`win`, `layout`, `chrome`, `actions` + `devon.popup`/`devon.split`/`devon.help` façades):
  - Unified `win` engine preserving `winid`s across hides/resizes. The 2-pane responsive `float`/`split` layouts support `orientation = "auto" | "horizontal" | "vertical" | "single"`, `breakpoints`, `hysteresis = 4`, `layout:on("orientation", fn)`, and the typed `DevonWidget` mount protocol with `detach(ctx?)`. Passing the reserved `root` key raises an error in `v0.1.0`.
  - Single `VimResized` + `WinResized` watcher, expected-winid close separation, `E444` guard limited to Devon-initiated closure of the sole tab's last window, and nested modal focus stack.
  - Single `chrome` owner mapping bordered floats (`title`/`footer`) and borderless floats/splits (`winbar`) automatically, implementing the pure `chrome.fit` **L0–L5 degradation ladder**, **fit rescue** border drop on tiny screens, coalesced `WinEnter` focus cue (never touching `winhighlight` on `role = "code"`), and overflow-only `%l/%L`/`%P` or coalesced footer position indicator.
  - Decoupled `actions` (`nowait = false` default, active-window dispatch, ownership-checked restore, `DevonKey`/`DevonMuted`/`DevonDim` hints) + multi-column `g?` cheat sheet.
- Ship **Layer 2 Core** (`table`, `tree`, `log`, `prompt`, `confirm`):
  - `table` and `tree` façades over the shared row/column engine (`:mount`, `:get`, `:on`, `:batch`, `:set_state`, per-window `winsaveview()`, responsive column allocation, `format_node` receiving `width` and `icons`).
  - Strip-only bounded streaming `log` (`undolevels = -1` on owned logs, displayed `max_lines` + queued byte + unterminated partial-line caps, ANSI stripping and `\r` overwrite handling, per-window reader protection).
  - Preserve shared drafts during client cleanup and restore each host window’s view independently. Keep each prompt’s temporary draft private.
  - Float + pane-embeddable `prompt` (`filetype = "devon_prompt"`, commit-request `<CR>` draining same-burst bracketed paste, textlock-safe `on_change`, `i_<C-c>`).
  - Cancel-default `confirm` (`DevonConfirmHandle`, independent `cancel_on` token and optional `bind`). Both modal handles dispatch terminal events after cleanup and eligible focus restoration, before `done(...)`. `DevonConfirmHandle.mark_stale?` is deferred to `v0.2.0`. [Widget contracts](DESIGN.md#layer-2-widgets)
- Ship **Layer 3** (`init`, `status`, `health`, experimental `testing`):
  - `setup()` merge + render-time default resolution + `progress_sink` hook, `api_level = 1`, `features` (14 stable and 2 experimental), `has()`, `require()`, client-scoped `close_all(opts?)`, pure `status()`/`status_items()` + 0.12-aligned `DevonStatusItem` fields + `User DevonStatus`, and `:checkhealth devon` (version, isolation, missing `cterm*`, unknown hl keys, `ambiwidth=double` fallbacks).
- Publish the clean-room implementation under the MIT license. Keep the `v0.1.0` tag immutable so downstream lockfiles resolve to the same commit.

<a name="v010-exit-criteria"></a>

### Exit Criteria

**v0.1.0 release.** The immutable tag resolves to [`edddb3b8d8ca78729a8a92ef063f3004d76e8c21`](https://github.com/poryatlas/devon.nvim/commit/edddb3b8d8ca78729a8a92ef063f3004d76e8c21). [PR #6 CI](https://github.com/poryatlas/devon.nvim/actions/runs/49133528716) and [post-merge CI](https://github.com/poryatlas/devon.nvim/actions/runs/49136789262) each passed all four jobs. The [release notes](https://github.com/poryatlas/devon.nvim/releases/tag/v0.1.0) cover the separate offline run on the tagged commit, including the additional `0.12.6` sample for host integration.

**Historical checks.** The original Base UI qualification used network isolation (`unshare -rn`) on Neovim `0.11.0`, `0.12.0`, and `0.12.6`.

| Local check | Result |
| --- | --- |
| Offline headless | All 9 default `tests/run.sh` suites passed on each version, including the 6-point resolution and terminal capability matrix. The separate attached-UI `ui2` + `cmdheight = 0` check (`tests/test_ui2_driver.lua`) passed on `0.12.0` and `0.12.6`. |
| Experimental grid snapshots | `tests/test_testing_grid_preview.lua` passed on all three versions. |
| PTY / SSH | The real local Neovim TUI passed all 22 `tests/run_pty.py` cases per version. Real SSH sessions and SSH byte metrics remain unverified. |
| Host / standalone client | The level-1 console fixture (`tests/test_matrix_host.lua`) passed on all three versions in standalone mode and with simulated host `setup()` both before and after client load. Real host and external client integration remain unverified. |

[Hosted CI](https://github.com/poryatlas/devon.nvim/actions/runs/48902305405) passed on those three versions at `78bba658f044a5e92e723da65f62178da1071ff2`. The [five-version transition](#co-evolution) passed local and hosted checks separately at [`316cf0793f2a32bcbb6b05014eefa8dcf56a957f`](https://github.com/poryatlas/devon.nvim/commit/316cf0793f2a32bcbb6b05014eefa8dcf56a957f). See the [stage A acceptance record](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863).

- Run the full offline contract suite and StyLua checks. Verify side-effect-free loading, capability queries, `text.compile`, `text.fit` and status getters, absence of a top-level `plugin/`, a single lazy highlight and `ColorScheme` initialization, and late host `setup()` precedence across all three highlight forms.
- Pass the **6-point multi-resolution & terminal-capability matrix**: `40×12` (ordinary single-pane clamped positive interior with configured border retained, zero crash — paired with a constrained-rectangle fixture where bordered interior collapses to `0` to qualify fit rescue `border -> "none"` + L4/L5 chrome), `60×20` (single-pane + column drop `+N cols`), `80×24` (classic SSH baseline), `70×55` (portrait tmux split -> vertical orientation), `120×40` (standard horizontal 2-pane), and `220×65` / `320×80` (4K ultrawide -> clamped float `max = 180` centered), plus `notermguicolors` (16-color legibility) and `ambiwidth=double` with `"unicode"` (automatic ASCII fallback) and `"nerd"` (uniform runtime width-group alignment + `:checkhealth` advisory).
- Pass **deterministic render-cost and preservation gates**: a no-op 500-row render performs **0** buffer text writes; a 1-row cell or highlight-only update leaves unrelated lines, extmarks, and named marks untouched; bounded `log` caps lines, queued bytes, and unterminated partial lines.
- Pass **multi-window, focus, and PTY gates** for 2 windows displaying 1 buffer with independent views and out-of-order `detach(ctx)`, background closure without stealing focus, caller-rendered custom `DevonWidget` detail pane surviving hide/show/resize/orientation switch, and real local PTY fixtures for same-burst bracketed-paste + `<CR>`, completion-menu `<CR>`, `i_<C-c>`/`<Esc>`, `mouse = ""`, and `yank()` without implicit clipboard queries.
- Run an identical level-1 console fixture both standalone (no `setup()`) and with a simulated `azalea.nvim` host bridge (client loading both before and after `setup()`), preserving that fixture unchanged across future releases.

<a name="v020"></a>

## v0.2.0 — Preview Controller, Tree Telemetry, and Pull-Gated Candidates (`api_level = 2`)

<a name="v020-deliverables"></a>

### Deliverables

**API level 2 for `poryatlas/azalea.nvim` and `poryatlas/Hoopa`’s `hoopa-ring.nvim`.** The addition of `preview.lua` brings the core to 19 modules, with type-only `types.lua` and experimental `testing.lua` counted separately. The 21 semantic highlights are unchanged.

- `devon.preview.follow` observes the selection source of a table or tree. It validates the committed snapshot, request and attachment before applying `lines`, `doc` or an already loaded `bufnr`. Users can scroll from the source via `<C-d>` and `<C-u>` without changing borrowed files.
- `confirm.preview` accepts a `DevonReviewPreview` with the target and version. Borrowed previews also require `changedtick`. Refresh with `handle:mark_stale(reason?)`, `on_regenerate(handle, token)` and `handle:update({ preview = spec, enabled = true }, token)`. Apply `arm_delay_ms` to the current readable preview. Revalidate the `DevonReview` returned by `handle:approved()` before execution.
- `tree:update_node(id, patch)` updates labels, highlights, telemetry cells and payloads by ID. Default auxiliary columns to right alignment. Above 40% of usable width, narrow indentation to 1 cell per level and hide guides. Preserve successful `on_expand(id, done)` results through collapse. Change `load_key` in a full render to invalidate the branch.
- Pure `devon.kv.format` in Layer 0 `text` reserves space for badge text and color within `width`, including `indent`. At one cell, distinguish `[stale]`, `[unknown]` and `[est]` by `S`, `?` and `E`. Use `>` for clipped custom badges.
- `log:pause()` freezes streaming writes across readers while all limits remain active. `log:resume()` returns `{ unread = n, truncated = boolean }` and preserves each reader’s position. Use `render` for mutable documents.
- `layout:toggle_zoom(name?)` reuses single-pane mode with no default key. Use up to three flat panes or a nested `DevonLayoutBox` in `root`. Restore against current dimensions after portrait reflow.
- The host selects `progress_sink = "native"` to mirror keyed progress through `nvim_echo`. A function replaces the adapter and `false` disables the sink. Only the task owner decides completion.
- `api_level = 2` preserves valid level 0 and 1 requests and adds 10 stable keys to the original 14, for 24 stable and 2 experimental keys. Query the exact names via `devon.has` or `devon.require`. The new keys are `preview.follow`, `confirm.preview`, `tree.update_node`, `tree.columns`, `tree.on_expand`, `kv`, `log.pause`, `layout.toggle_zoom`, `layout.root`, `status.native_progress`.

The **Candidate Pool** requires a named consumer to file an issue committing to integration. Keep within the `<= 20` public module budget.

- Pane-bound **`tabs`** integrating into the `chrome` `left` slot.
- Multi-select (`toggle_mark`, `marked_ids`, `ids_in_range`, live Visual `line("v")`/`line(".")` `ctx.ids`), `ctx.col_id` cell-level actions, `table` `sticky_header`, collapsible `section = true` headers, cell `match?: integer[]` (`DevonMatch`), and console-local **`select`**.

<a name="v020-exit-criteria"></a>

### Exit Criteria

[T050](../specs/004-v02-preview-telemetry/tasks.md#t050) records the checks on `5b5bad7` after [PR #8](https://github.com/poryatlas/devon.nvim/pull/8) merged. See the [release notes](https://github.com/poryatlas/devon.nvim/releases) for checks on tagged commits.

Verify the [35 scenarios](../specs/004-v02-preview-telemetry/quickstart.md#cases) against a single revision through its public API. Run the [unchanged level 1 client](../tests/fixture_level1_console.lua) and [level 2 client](../tests/fixture_level2_console.lua) on every fixed sample. Require 3/3 for each client across standalone, host-first and client-first runs. Preserve custom detail views when follow is missing and disable changes requiring unavailable previews. Check both exit orders and independent progress expiry. Record local, pull request, post-merge and real client results separately.

| Commitment | Exercise and expected result |
| --- | --- |
| `preview.follow` | Read the current selection on first subscription and remount. Invalidate pending requests on model updates, including same-ID edits, even before the screen changes. Once the screen reflects the update, verify the content, request token and attachment generation before displaying the current selection without another cursor move. A → B → A, failed redraws, deletion and recreation, redirected focus and late replies must never deliver stale content. Scroll from the source pane without changing borrowed file text, `modifiable` or `filetype`. |
| `confirm` | Start regeneration A, trigger drift B and start regeneration B. Deliver A’s late success. Keep Confirm disabled throughout refresh until B succeeds and any arming delay elapses. Reset to Cancel and require backend validation at execution. |
| `tree` | Expand two nodes, collapse one and delete and recreate it. Late `on_expand` results cannot reopen the collapsed node, populate its replacement or invalidate the other node. Across `WinResized`, `VimResized` and all six layout bands, `tree:update_node` preserves selection by ID. Above 40% of usable width, indent drops to one cell and guides disappear. Right-aligned columns remain searchable and copyable as real text. |
| Zoom and nesting | Call `layout:toggle_zoom()`, resize the owning tab and verify that nested three-pane layouts flip vertically in portrait. On restore, use the latest available space. Restore the prior orientation if it fits and preserve focus, selected IDs and per-window viewports. |
| `log` | Overflow each limit during `pause()`. Displayed lines, queued bytes and unterminated fragments stay bounded. `resume()` reports unread and truncated content. |
| `kv.format` | Fit narrow rows under both `ambiwidth` settings with wide and combining characters. Keep UTF-8 boundaries intact, reserve readable text alongside badge color and verify zero side effects. |

**Native progress on Neovim `0.12+`**

- Only explicit host opt-in enables native display. Missing, empty or reserved `"nvim"` sources display as `"devon"`. Unfinished tasks default to `"running"`. A bare `done = true` withdraws an existing display without asserting success. Preserve the level 1 snapshots.
- Distinguish omitted `percent` (unknown) from explicit `0`. A `running` task stays active at 100%. A native cancellation request leaves it active until its owner reports a terminal state such as `cancel`.
- Reuse a message ID for updates to the same task. Allocate a fresh ID when a new task reuses its key. Disable the adapter, force an echo failure and simulate an invalid ID in separate runs. Verify `status()` and `status_items()` retain level 1 ordering and expiry in each case. The default statusline must never duplicate progress. Each terminal `WARN+` notification arrives once.

**Candidate Pool**

Require offline headless and PTY tests for each promoted item.

- Switch `tabs` and rebind windows. The active tab and its actions follow the pane. Multi-select must coexist with native multiple cursors. After sorting and filtering, marked and Visual actions use backend IDs and skip sticky headers and section headings.
- With variable cell widths, `ctx.col_id` identifies the displayed column and `DevonMatch` spans cover only the intended UTF-8 bytes. Console-local `select` skips disabled items, completes once and leaves `vim.ui.select` and global mappings unchanged.

<a name="candidate-profile"></a>

## Candidate Profile — Review / Approval Workbench (Pull-Driven)

A named review or approval consumer must file an issue committing to integration before work starts. This profile has no planned `v0.3.0` release and stays within the `<= 20` public module budget. Dedicated tabpages use the documented `:tabnew` + `mode = "split"` recipe.

<a name="candidate-profile-deliverables"></a>

### Deliverables

- Multi-line **`composer`** usable as a float or embedded layout pane (`opts.pane`), preserving native buffer undo, accepting display-only `context?: DevonFragment[]`, persisting drafts synchronously via `on_persist(text)` on pane switches and `VimLeavePre` (never invoking `done`), and returning `{ status = "submitted", text = text }` / `{ status = "cancelled" }` / `{ status = "closed" }`.
- Lightweight **`decor`** (extmark-backed borrowed-buffer anchors + `m'` navigation helpers).
- Runtime layout variant switching via **`layout:set_root(box)`** without losing mounted widget state.
- Multi-window `role = "code"` borrowed diff-pane qualification alongside `decor` and `set_root()`.

<a name="candidate-profile-exit-criteria"></a>

### Exit Criteria

- Run `composer` as a float and in a pane. Check native undo and synchronous `on_persist` on pane switches and `VimLeavePre` without submission or `done`. Verify distinct results for an empty submission (`{ status = "submitted", text = "" }`), explicit cancellation and closure.
- After `DiffUpdated`, recheck the request, tab, window and buffer before `layout:set_root()`. A stale request leaves the layout intact. A valid switch preserves mounted widget state. In two diff windows sharing a borrowed `role = "code"` buffer, check `decor` anchors and `m'` navigation. Attachment, switching and detachment must preserve text, undo, `diff`, `scrollbind`, folds, diagnostics, mappings and `winhighlight`. Leave `q` and `g?` alone by default.
- Have the host clean up the client before saving a session. Restart Neovim and reload the session. Verify that user files reopen, temporary panes never appear as files and the saved draft remains available without submission.

<a name="v100"></a>

## v1.0.0 — Stable Contracts, Budgets, and Cross-Platform Qualification

<a name="v100-deliverables"></a>

### Deliverables

- Freeze `v1` public Lua APIs, LuaCATS types, 21 `Devon*` semantic highlight tokens (<= 24 cap), the **<= 20 public module budget**, and a formal **additive compatibility and deprecation policy** (`api_level` only increases; stable features require at least one full API-level deprecation notice; `experimental` features remain explicitly separated).
- Calibrate and publish reproducible Linux latency baselines (no-op 500-row render, single-cell edit, highlight-only update, reorder, bounded log streaming), plus reported macOS calibration and PTY SSH output byte metrics.
- Qualify against a **real `poryatlas/azalea.nvim` host pin** (catching real load-order, colorscheme, completion, and statusline interactions) and at least **two independent external consumers** (`poryatlas/Hoopa`'s `hoopa-ring.nvim` plus a second external consumer) running both standalone and inside a host.

<a name="v100-exit-criteria"></a>

### Exit Criteria

- Use the support matrix in effect at release. Pass offline headless checks across all six layout bands, local PTY tests and real SSH tests. Report experimental grid snapshots separately. Pass unchanged `v0.1.0` and `v0.2.0` client fixtures against the next API level. Check feature queries, notice of at least one full API level before removal, and module and highlight counts.
- Publish reproducible Linux baselines and macOS calibration for all five workloads. Record real SSH bytes in each direction separately from local PTY output. Include exact Neovim versions, OS, runner, terminal settings and commands.
- Pass integration tests with `hoopa-ring.nvim` and at least one other independent external client. Test each standalone and with a real pinned `azalea.nvim`. Record revisions and results per mode for load order, colorscheme, completion and statusline interaction.

<a name="future"></a>

## Future — Upstream Neovim Evolution

<a name="future-deliverables"></a>

### Deliverables

- Adopt newly stabilized upstream Neovim window, extmark, `ui2`, and accessibility APIs once available across supported release lines, while keeping Devon's public surface minimal and additive.

<a name="future-exit-criteria"></a>

### Exit Criteria

- Preserve zero runtime external dependencies, zero global UI hijacking, clean-room MIT licensing, `<= 20` public module discipline, and backwards-compatible `api_level` / `has()` / `require()` checks for every addition.

<a name="stop-lines"></a>

## Stop Lines (Explicitly Out of Scope)

Devon.nvim refuses features that violate SSH thrift, 16-color legibility, or kernel size discipline:

- **Not a plugin suite:** No fuzzy picker framework, no floating notification popup UI, no terminal-pane manager (`buftype = "terminal"` / `nvim_open_term` log mode), no `oil.nvim`-style editable-buffer mutation engine, no chat UI framework, and no mutable history rewrites inside `log` (mutable streaming documents use Layer 0 `render`).
- **Not a CSS or template engine:** No CSS/Flexbox/responsive DSL, no format-string templating language, and no reactive virtual DOM / signal store.
- **No expensive or fragile visual gimmicks:** No animations or spinner timers, no backdrop overlay windows, no `winblend`, no scrollbar floats, no vertical padding filler rows, no per-redraw Lua callbacks (`%{%v:lua...%}` in `winbar` or Lua `statuscolumn`), no color-only pill badges, no built-in color `blend()` utility, no Nerd Font auto-detection or bundled file-type icon database (opt-in `"nerd"` covers only Devon's 14 UI chrome slots; file/domain icons compose via `DevonFragment[]`), and never > 24 `Devon*` highlight tokens before `v1.0.0`.

<a name="co-evolution"></a>

## Neovim Co-Evolution and Sunset Policy

**Stage B requires Neovim >= 0.12.0** and targets stable releases on `0.12.x` and `0.13.x`. Version `0.12.6` stays in range outside the fixed matrix. The [migration notes](../README.md#readme-platforms) explain how to find the delivery record for a revision. Results apply only to the commit tested.

| Stage | Fixed Neovim samples with ordinary attached input (`plain`) | Attached `ui2` with `cmdheight = 0` |
| --- | --- | --- |
| A · Accepted | `0.11.0`, `0.12.0`, `0.12.6`, `0.12.7`, `0.13.0` | All three `0.12` builds and `0.13.0` |
| B · This revision | `0.12.0`, `0.12.7`, `0.13.0` | All three builds |

- **Stage A** covered `0.11.x` and `0.12.x` from `0.11.0`. It retained the three original targets and added `0.12.7` and `0.13.0`. Only `0.13.0` was outside A’s target lines. The [accepted revision](#v010-exit-criteria) passed the Base UI checks and the new regression tests on all five builds, including ordinary attached input and resize checks on `0.11.0`.
- **Governance** took effect on `main` through [PR #4](https://github.com/poryatlas/devon.nvim/pull/4) at [`13f2036deed0e46f2f28cc4a45df97d288326bbf`](https://github.com/poryatlas/devon.nvim/commit/13f2036deed0e46f2f28cc4a45df97d288326bbf), the verified base of the separate B branch. The [constitution](../.specify/memory/constitution.md#governance) moved from `1.0.2` to `2.0.0`. An upstream release alone can no longer change the floor or retire level-1 progress.
- **Stage B** may retire only adaptations proven exclusive to `0.11`. Keep the `0.12.0` paths for `buffer`, split resizing, target-tab measurement and named-mark restoration. Preserve level-1 progress in `status.lua`, including most-recent-first order, independent snapshots and expiry by full key and generation.
- **Qualification** requires separate [four-tier results](../CONTRIBUTING.md#contributing-verification) for each stage. Run the Base UI checks and added regressions on every fixed sample. Check input and resizing on the ordinary attached UI. On each applicable `ui2` build, verify float stacking, prompt `<CR>` and geometry. Require passing pull request and post-merge CI, recording the actual checkout for each event. The clean local matrix and post-merge CI must pass on the same final `main` commit. Repeat local qualification if the revision changes.
- **Public support** switched under the [delivery contract](../specs/003-neovim-013-compatibility/contracts/qualification.md#交付记录与支持生效) when the authorized maintainer published the [stage B acceptance record](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813) for `30edc95`. Each release under this policy requires its own qualification.
- Display panes default to `q` and `g?`. Borrowed code panes leave both keys to the editor. Set `close_keys = { "q" }` to restore the close shortcut. Set `close_keys` to `false` or `{}` to disable close keys.
- Honor a nonempty `vim.o.winborder` as a read-only fallback between host `setup({ border })` and `"rounded"`. Layer 1 `chrome` remains the sole owner of titles, footers, focus cues and overflow counters across native UI changes. [Product requirements](PRD.md)
