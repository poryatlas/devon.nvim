**English** · [简体中文](ROADMAP.zh-CN.md) · [Back to README](../README.md) · [PRD](PRD.md) · [Design](DESIGN.md)

<a name="roadmap"></a>

# Devon.nvim Roadmap

Devon.nvim is **the SSH-safe, zero-dependency, versioned native Lua UI kernel for Neovim frontends to external tools**. This branch implements `v0.1.0` Base UI (`api_level = 1`) on the qualified `v0.0.x` substrate (`api_level = 0`). The `v0.1.0` release tag is pending.

This roadmap follows three governance rules:

1. **Named-consumer pull before speculative build:** Committed work serves concrete, named consumers first—`poryatlas/azalea.nvim` (`v0.1.0`) and `poryatlas/Hoopa`'s `hoopa-ring.nvim` (`v0.2.0` Committed). Candidate items stay in the pool until a named consumer opens an issue committing to integrate them.
2. **Stability tiers (`stable` vs. `experimental`):** Stable modules and `devon.features` entries are versioned under cumulative `api_level` with at least one full API-level deprecation window before removal. Experimental surfaces (such as `devon.testing` and `testing.grid()`) are listed separately and may evolve across minors.
3. **Hard size budget:** Keep the `v1.0.0` surface within **<= 20 public modules** and **<= 24 highlight tokens** (21 canonical tokens in `v0.1.0`).

<a name="roadmap-overview"></a>

## Release Overview

| Release | Outcome | Downstream milestone alignment |
| --- | --- | --- |
| [v0.0.x](#v00x) | Pre-release substrate spike (`api_level = 0`): Layer 0 `render` patcher, 3-way buffer ownership, `win`/2-pane `layout`/`DevonWidget` mount, `chrome`/`actions`, and experimental headless `testing.grid()` validation. | Targets an unpinned `azalea.nvim` branch before locking `lazy-lock.json`. |
| [v0.1.0](#v010) | **Implemented on this branch.** Frozen `api_level = 1` core substrate, 21 `Devon*` tokens + 3 highlight forms, `"ascii"`/`"unicode"`/`"nerd"` icon presets, `DevonStyle`/`DevonSize` clamps, L0–L5 `chrome` ladder + focus cue, 2-pane `orientation` + hysteresis, responsive column allocation, core widgets (`table`, `tree`, strip-only `log`, paste-safe `prompt`, `confirm`), Layer 3 APIs + host `progress_sink` hook, 6-point resolution matrix, and deterministic render-cost and local PTY gates. | After release, `poryatlas/azalea.nvim` `v0.1` can pin the peeled immutable tag SHA in `lazy-lock.json`. |
| [v0.2.0](#v020) | **Planned commitments.** `preview.follow`, composed preview `confirm` with `mark_stale` and regeneration tokens, `tree:update_node` + right-aligned columns + indent narrowing + lazy `on_expand`, `kv.format`, `log` `pause()`/`resume()`, `layout:toggle_zoom()`, nested `DevonBox` vertical flipping, built-in `0.12+` `progress_sink` adapter. **Candidate Pool (pull-gated).** `tabs`, multi-select/`ctx.ids`, `ctx.col_id`, `sticky_header`, `section = true`, `match`, `select`. | Targets `poryatlas/Hoopa` (`hoopa-ring.nvim` in `Hoopa v0.3`) and `azalea.nvim` `v0.2+` frontends. |
| [Candidate Profile](#candidate-profile) | Pull-driven **Review / Approval Profile**: float + pane-embeddable `composer` (`on_persist`, `VimLeavePre`), extmark `decor` anchors + `m'` nav, `layout:set_root()`, and multi-window `role = "code"` diff verification (`:tabnew` + split documented as recipe). | Activated only when a named review/approval consumer commits to integrating it. |
| [v1.0.0](#v100) | Stable `v1` Lua/LuaCATS contracts, deprecation policy, `<= 20` public module cap verified, calibrated Linux latency baselines (+ reported macOS & PTY SSH byte metrics), real `azalea.nvim` pin, and `>= 2` independent external consumers. | Matches `azalea.nvim` `v1.0` Base UI contract freeze. |
| [Future](#future) | Adopt newly stabilized upstream Neovim window, extmark, `ui2`, and accessibility APIs within our [stop lines](#stop-lines) and [co-evolution rules](#co-evolution). | Evaluated against isolation, module cap, and SSH budgets. |

<a name="v00x"></a>

## v0.0.x — Pre-Release Substrate Spike (`api_level = 0`)

<a name="v00x-deliverables"></a>

### Deliverables

- Bootstrap `stylua.toml`, `lua/devon/types.lua`, and `tests/run.sh` across CI qualification targets `0.11.0`, `0.12.0`, and `0.12.6`.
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

The Base UI implementation comprises **18 core modules**, type-only `types.lua`, and experimental `testing.lua`.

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
  - Float + pane-embeddable `prompt` (`filetype = "devon_prompt"`, commit-request `<CR>` draining same-burst bracketed paste, textlock-safe `on_change`, `i_<C-c>`).
  - Cancel-default `confirm` (`DevonConfirmHandle`, independent `cancel_on` token and optional `bind`). Both modal handles dispatch terminal events after cleanup and eligible focus restoration, before `done(...)`. `DevonConfirmHandle.mark_stale?` is deferred to `v0.2.0`. [Widget contracts](DESIGN.md#layer-2-widgets)
- Ship **Layer 3** (`init`, `status`, `health`, experimental `testing`):
  - `setup()` merge + render-time default resolution + `progress_sink` hook, `api_level = 1`, `features` (14 stable and 2 experimental), `has()`, `require()`, client-scoped `close_all(opts?)`, pure `status()`/`status_items()` + 0.12-aligned `DevonStatusItem` fields + `User DevonStatus`, and `:checkhealth devon` (version, isolation, missing `cterm*`, unknown hl keys, `ambiwidth=double` fallbacks).
- Release step pending. Publish an immutable `v0.1.0` tag with clean-room MIT code (never replaced or deleted after publication) so `poryatlas/azalea.nvim` can pin the peeled commit SHA in `lazy-lock.json`.

<a name="v010-exit-criteria"></a>

### Exit Criteria

Local qualification used network isolation (`unshare -rn`) on Neovim `0.11.0`, `0.12.0`, and `0.12.6`.

| Local check | Result |
| --- | --- |
| Offline headless | All 9 default `tests/run.sh` suites passed on each version, including the 6-point resolution and terminal capability matrix. The separate attached-UI `ui2` + `cmdheight = 0` check (`tests/test_ui2_driver.lua`) passed on `0.12.0` and `0.12.6`. |
| Experimental grid snapshots | `tests/test_testing_grid_preview.lua` passed on all three versions. |
| PTY / SSH | The real local Neovim TUI passed all 22 `tests/run_pty.py` cases per version. Real SSH sessions and SSH byte metrics remain unverified. |
| Host / standalone client | The level-1 console fixture (`tests/test_matrix_host.lua`) passed on all three versions in standalone mode and with simulated host setup both before and after client load. Real host and external client integration remain unverified. |

Hosted CI results are pending.

- Pass network-isolated CI on Neovim `0.11.0`, `0.12.0`, and `0.12.6`, plus **`ui2` (`vim._core.ui2`, attached UI) + `cmdheight = 0` on both `0.12` versions**. Verify zero-side-effect loading, capability queries, `text.compile`, `text.fit`, and status getters, no top-level `plugin/`, single lazy highlight/ColorScheme init, standalone-before-host `setup()` precedence across all 3 highlight forms, StyLua formatting, and the full offline contract suite.
- Pass the **6-point multi-resolution & terminal-capability matrix**: `40×12` (ordinary single-pane clamped positive interior with configured border retained, zero crash — paired with a constrained-rectangle fixture where bordered interior collapses to `0` to qualify fit rescue `border -> "none"` + L4/L5 chrome), `60×20` (single-pane + column drop `+N cols`), `80×24` (classic SSH baseline), `70×55` (portrait tmux split -> vertical orientation), `120×40` (standard horizontal 2-pane), and `220×65` / `320×80` (4K ultrawide -> clamped float `max = 180` centered), plus `notermguicolors` (16-color legibility) and `ambiwidth=double` with `"unicode"` (automatic ASCII fallback) and `"nerd"` (uniform runtime width-group alignment + `:checkhealth` advisory).
- Pass **deterministic render-cost and preservation gates**: a no-op 500-row render performs **0** buffer text writes; a 1-row cell or highlight-only update leaves unrelated lines, extmarks, and named marks untouched; bounded `log` caps lines, queued bytes, and unterminated partial lines.
- Pass **multi-window, focus, and PTY gates** for 2 windows displaying 1 buffer with independent views and out-of-order `detach(ctx)`, background closure without stealing focus, caller-rendered custom `DevonWidget` detail pane surviving hide/show/resize/orientation switch, and real local PTY fixtures for same-burst bracketed-paste + `<CR>`, completion-menu `<CR>`, `i_<C-c>`/`<Esc>`, `mouse = ""`, and `yank()` without implicit clipboard queries.
- Run an identical level-1 console fixture both standalone (no `setup()`) and with a simulated `azalea.nvim` host bridge (client loading both before and after `setup()`), preserving that fixture unchanged across future releases.

<a name="v020"></a>

## v0.2.0 — Preview Controller, Tree Telemetry, and Pull-Gated Candidates (`api_level = 2`)

<a name="v020-deliverables"></a>

### Deliverables

**Committed (driven by `poryatlas/azalea.nvim` and `poryatlas/Hoopa` `hoopa-ring.nvim`):**

- Ship reusable Layer 1 **`preview.follow`** controller (`devon.preview.follow`) with debounce, generation request tokens, remote `<C-d>/<C-u>` scrolling, and non-mutating read-only display of borrowed file buffers.
- Compose `preview` into **`confirm`** (`has("confirm.preview")`), exposing `handle:mark_stale(reason?)`, `handle:update({ preview?, message?, enabled?, reason? })`, request-token `on_regenerate(handle, token)`, and optional `arm_delay_ms`.
- Extend **`tree`** with `tree:update_node(id, patch)`, right-aligned real-text `columns` with responsive column allocation, automatic tree indent narrowing (`depth * indent > 40%` -> 1 cell, guides off), and per-node generation-guarded lazy `on_expand(id, done)`.
- Ship pure **`kv.format`** in Layer 0 `text` (re-exported as `devon.kv.format`, supporting `width`/`indent` and dual-encoded `[stale]`/`[unknown]`/`[est]` badges).
- Extend **`log`** with `:pause()`/`:resume()` plus unread and truncation indicators (strip-only; mutable streaming docs use Layer 0 `render`, not `log`).
- Add **`layout:toggle_zoom(name?)`** (reusing `single` mode with no hardcoded default key) and nested `root` / 3-pane layouts with portrait vertical flipping.
- Ship a lightweight opt-in built-in **Neovim `0.12+` `progress_sink` adapter** mirroring `devon.notify` one-way into native `nvim_echo({ kind = "progress" })` with duplicate-display suppression.
- Bump `api_level` to `2` additively and advertise committed capabilities via `devon.has(...)` / `devon.features`.

**Candidate Pool (pull-gated: implemented only when a named consumer files an issue, within the `<= 20` module cap):**

- Pane-bound **`tabs`** integrating into the `chrome` `left` slot.
- Multi-select (`toggle_mark`, `marked_ids`, `ids_in_range`, live Visual `line("v")`/`line(".")` `ctx.ids`), `ctx.col_id` cell-level actions, `table` `sticky_header`, collapsible `section = true` headers, cell `match?: integer[]` (`DevonMatch`), and console-local **`select`**.

<a name="v020-exit-criteria"></a>

### Exit Criteria

- Verify `confirm` regeneration token ordering under `drift A -> regenerate A -> drift B -> late success A`: Confirm MUST remain disabled until regeneration B succeeds, and authoritative validation remains in the backend at execution time.
- Verify `preview.follow` discards stale cursor renders, never mutates borrowed file buffer `modifiable`/`filetype`, and scrolls remotely from the source pane; verify `tree:update_node`, right-aligned columns, and indent narrowing preserve cursor stability and real-text search/copy across `WinResized`/`VimResized` and the 6-point resolution matrix.
- Verify `layout:toggle_zoom()` restores prior orientation cleanly, `log` `pause()`/`resume()` bounds memory while paused, the `0.12+` `progress_sink` adapter avoids duplicate display, and `v0.1.0` fixtures pass unchanged.
- Any Candidate Pool item promoted into `v0.2.x` MUST land with offline headless and PTY contract tests matching its feature contract.

<a name="candidate-profile"></a>

## Candidate Profile — Review / Approval Workbench (Pull-Driven)

This profile replaces a speculative `v0.3.0` release. It activates only when a named review or approval workbench consumer commits to integrating it and stays within the `<= 20` public module budget. Dedicated tabpage workspaces use the documented `:tabnew` + `mode = "split"` recipe rather than a separate `mode = "tab"` layout engine.

<a name="candidate-profile-deliverables"></a>

### Deliverables

- Multi-line **`composer`** usable as a float or embedded layout pane (`opts.pane`), preserving native buffer undo, accepting display-only `context?: DevonFragment[]`, persisting drafts synchronously via `on_persist(text)` on pane switches and `VimLeavePre` (never invoking `done`), and returning `{ status = "submitted", text = text }` / `{ status = "cancelled" }` / `{ status = "closed" }`.
- Lightweight **`decor`** (extmark-backed borrowed-buffer anchors + `m'` navigation helpers).
- Runtime layout variant switching via **`layout:set_root(box)`** without losing mounted widget state.
- Multi-window `role = "code"` borrowed diff-pane qualification alongside `decor` and `set_root()`.

<a name="candidate-profile-exit-criteria"></a>

### Exit Criteria

- Verify `composer` invokes `on_persist` synchronously on pane switches and `VimLeavePre` without calling `done`, distinguishes empty submissions (`{ status = "submitted", text = "" }`), explicit cancellation, and uncommitted closure, and behaves identically in float and embedded modes.
- Verify two diff windows displaying the same borrowed `role = "code"` buffer preserve `diff`, `scrollbind`, user folds, diagnostics, and buffer mappings across `decor` attach/detach and `layout:set_root()` switches, leaving `g?` unbound by default and focus `winhighlight` untouched.

<a name="v100"></a>

## v1.0.0 — Stable Contracts, Budgets, and Cross-Platform Qualification

<a name="v100-deliverables"></a>

### Deliverables

- Freeze `v1` public Lua APIs, LuaCATS types, 21 `Devon*` semantic highlight tokens (<= 24 cap), the **<= 20 public module budget**, and a formal **additive compatibility and deprecation policy** (`api_level` only increases; stable features require at least one full API-level deprecation notice; `experimental` features remain explicitly separated).
- Calibrate and publish reproducible Linux latency baselines (no-op 500-row render, single-cell edit, highlight-only update, reorder, bounded log streaming), plus reported macOS calibration and PTY SSH output byte metrics.
- Qualify against a **real `poryatlas/azalea.nvim` host pin** (catching real load-order, colorscheme, completion, and statusline interactions) and at least **two independent external consumers** (`poryatlas/Hoopa`'s `hoopa-ring.nvim` plus a second external consumer) running both standalone and inside a host.

<a name="v100-exit-criteria"></a>

### Exit Criteria

- Record reproducible latency and PTY SSH byte measurements with exact Neovim version (`0.11.x` / `0.12.x`), OS, runner, and terminal scenario.
- Pass offline headless (including the 6-point resolution matrix), PTY / SSH, and real host + multi-consumer integration suites with zero regressions against historic `v0.1.0`–`v0.2.0` fixtures.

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

- **Rolling two-minor floor:** Start at **Neovim >= 0.11.0** (`0.11.x` and `0.12.x`). Once Neovim `0.13` releases, advance the floor to `0.12` and retire `0.11` compatibility polyfills cleanly.
- **`status` polyfill sunset:** Devon's internal MRU progress store (`status.lua`) bridges Neovim `0.11` hosts lacking native `Progress` support. Once the floor reaches `0.12+`, native `nvim_echo({ kind = "progress" })` and `Progress` autocmd become the primary path and the `0.11` polyfill becomes eligible for retirement.
- **Read-only `'winborder'` alignment:** Never mutate `vim.o.winborder`; automatically honor a user's non-empty `vim.o.winborder` as the fallback between host `setup({ border })` and `"rounded"`.
- **Neovim `0.12` `ui2` (`vim._core.ui2`) & `cmdheight = 0` readiness:** Track a dedicated `0.12` `ui2` (attached local stdio UI) + `cmdheight = 0` CI row starting in `v0.1.0` so float z-index, prompt `<CR>`, and dynamic height geometry stay verified against Neovim's evolving message UI.
- **Single `chrome` owner:** Routing all titles, footers, focus cues, and overflow counters through Layer 1 `chrome` lets Devon adopt future native Neovim float/surface primitives internally without breaking callers. [Product requirements](PRD.md)
