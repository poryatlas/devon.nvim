<p align="center">
  <img src="assets/banner.png" width="100%" alt="Beldum hovering above Devon Corporation Headquarters in Rustboro City">
</p>
<h1 align="center"><img src="assets/icon.png" width="72" height="72" align="middle" alt="Emblem with Beldum’s red eye above the rooftop gear">&nbsp;Devon.nvim</h1>
<p align="center">
  <strong>SSH-safe, zero-dependency, versioned native Lua UI kernel for Neovim frontends to external tools.</strong>
</p>
<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a> · <a href="#readme-quick-start">Quick start</a><br>
  <a href="docs/PRD.md">Product requirements</a> · <a href="docs/DESIGN.md">Architecture &amp; API</a> · <a href="docs/ROADMAP.md">Roadmap</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="LICENSE">MIT License</a>
</p>

`poryatlas/devon.nvim` (`require("devon")`) takes its name from Devon Corporation in Rustboro City, Hoenn—the precision instrument maker behind the PokéNav, Devon Scope, and Devon Parts. In the circular emblem, Beldum peers over the roof of Devon Corporation Headquarters with its single red eye. [Release `v0.2.1`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.1) (`api_level = 2`) supports existing [`v0.1.0`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.1.0) Base UI clients (`api_level = 1`).

<a name="readme-quick-start"></a>

## Quick start

Try formatting a latency reading with [Neovim 0.12.x or 0.13.x](#readme-platforms) (minimum 0.12.0) and a POSIX shell. No plugin installation or sign-in is required.

Extract the [v0.2.1 source archive](https://github.com/poryatlas/devon.nvim/archive/refs/tags/v0.2.1.zip) into a new directory. Run this offline from the folder containing `lua/devon/`.

```sh
nvim --headless -u NONE -i NONE --noplugin -l - <<'LUA'
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local ui = require("devon")
local doc = ui.kv.format({ { label = "Latency", value = "42ms" } })
print(doc.lines[1].text)
LUA
```

Neovim prints `Latency: 42ms` and exits. The extra runtime path lasts only for this process. Your configuration stays unchanged. You can delete the extracted copy when finished.

<a name="readme-design"></a>

## Project Design

1. **Small, zero-dependency native kernel.** Built clean-room on **Neovim >= 0.12.0** with zero third-party runtime dependencies, no top-level `plugin/` directory, and a hard **<= 20 public modules** cap at `v1.0.0`. `require("devon")`, `devon.has()`, `devon.require()`, the pure formatters `text.compile`, `text.fit` and `kv.format`, and the status getters have zero side effects. The 21 `default = true` `Devon*` highlight groups (cap 24) and a single `ColorScheme` augroup initialize lazily on the first highlight-applying operation (or `setup()`).
2. **Visual craft, multi-resolution fit, and SSH isolation.** Works completely with `mouse = ""` and zero idle redraws. Supports styled titles (`DevonTitle`), three highlight customization forms, `"ascii"` / `"unicode"` / opt-in Nerd Font v3 `"nerd"` icon presets (with runtime `strdisplaywidth()` + `ambiwidth` handling), clamped `DevonSize` sizing across `40×12` to `320×80` terminals, fit-driven `horizontal -> vertical -> single` orientation with hysteresis, L0–L5 chrome degradation + focus cues, and real-text incremental patching (`render`). Respects `vim.o.winborder` read-only, never overrides `vim.ui.input` / `vim.ui.select` / `vim.notify`, never binds `<leader>` or shadows `?` (default display-pane help key `g?`, actions default `nowait = false`), and rejects animations, backdrop windows, `winblend`, scrollbar floats, and per-redraw Lua callbacks.
3. **Versioned singleton for hosts and standalone clients.** Editor hosts (such as `poryatlas/azalea.nvim`) verify capabilities via `devon.require(...)` and call `devon.setup(...)` once. Standalone tool clients (such as `poryatlas/Hoopa`'s `hoopa-ring.nvim`) declare `poryatlas/devon.nvim` as a dependency (never vendored), customize per-instance appearance via `DevonStyle`, never call `setup()`, and run identically standalone or inside a configured host.

<a name="readme-usage"></a>

## Host and Standalone Integration

For persistent use, back up your plugin configuration and lockfile before adding `poryatlas/devon.nvim` as a dependency. The `main` branch tracks development. To pin [`v0.2.1`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.1) in `lazy-lock.json`, use branch `main` and commit `4cf867648d1e94c5e165c9962f5eead3babe3e5f`. Verify it with `git rev-parse 'v0.2.1^{commit}'` in a checkout with the tag.

To roll back, restore the previous configuration and lockfile, then restore plugins from that lockfile. Restart Neovim and check that the previous commit is active or that a newly added copy is no longer on the runtime path.

To pin `v0.1.0` in `lazy-lock.json`, use branch `main` and commit [`edddb3b8d8ca78729a8a92ef063f3004d76e8c21`](https://github.com/poryatlas/devon.nvim/commit/edddb3b8d8ca78729a8a92ef063f3004d76e8c21). Verify the commit with `git rev-parse 'v0.1.0^{commit}'` in a Devon checkout that has the tag.

An editor host checks capabilities and configures Devon once.

```lua
local devon = require("devon")
if devon.require({ api = 1, features = { "status" } }) then
  devon.setup({
    border = "rounded",
    help_key = "g?",
    icons = vim.g.have_nerd_font and "nerd" or "unicode", -- or "ascii" (default) / partial override table
    highlights = { DevonAccent = "Special" },
    progress_sink = devon.has("status.native_progress") and "native" or nil,
    on_status_change = function() vim.cmd.redrawstatus() end,
  })
end
```

Hosts can opt into native progress or provide a function. Omitting `progress_sink` preserves the receiver. Level 2 accepts `false` to disable it. A native event with `data.devon.scope = "display"` only withdraws the display. Hosts must never cancel work in response to that marker.

Standalone clients query capabilities without calling `setup()`.

```lua
local devon = require("devon")
local ok, err = devon.require({ api = 1, features = { "layout", "tree", "table", "status" } })
if not ok then
  vim.notify(err, vim.log.levels.ERROR)
  return
end
devon.notify("Probing endpoints...", vim.log.levels.INFO, { key = "client:probe" })
```

See the [host and client integration contract](docs/DESIGN.md#host-integration) and [`:help devon`](doc/devon.txt).

<a name="readme-appearance"></a>

## Appearance, Theming, and Multi-Resolution

Devon exposes **21 semantic `Devon*` tokens** (hard cap 24 until `v1.0.0`), a **14-slot icon catalog** (`"ascii"` default, `"unicode"`, and opt-in Nerd Font v3 `"nerd"`), and one unified **`DevonStyle`** mixin across windows, layouts, panes, and modals:

```lua
local devon = require("devon")

-- Host setup supports link strings, attribute tables (with cterm fallback), and dynamic theme callbacks:
devon.setup({
  icons = { preset = "nerd", mark = "◆" }, -- or "ascii" (default) / "unicode" / "nerd"
  highlights = function(ctx)
    return {
      DevonBorderActive = "DiagnosticInfo", -- 1. link string
      DevonKey = { fg = "#89b4fa", ctermfg = 12, bold = true }, -- 2. explicit attrs + cterm
      DevonTitleActive = ctx.truecolor and { fg = "#a6e3a1", ctermfg = 10, bold = true } or "Title", -- 3. ctx-aware
    }
  end,
})

-- Per-instance DevonStyle customization (no setup() mutation, clamped across narrow to 4K terminals):
local modal = devon.popup.new({
  title = { { " Routes ", "DevonTitleActive" }, { "(12) ", "DevonMuted" } },
  title_pos = "center",
  width = { ratio = 0.85, min = 60, max = 180 },
  height = { ratio = 0.8, min = 16, max = 60 },
  highlights = { DevonBorder = "DiagnosticWarn" }, -- per-instance token remap only
})
```

See [visual polish, theming, and icons](docs/PRD.md#visual-appearance) and [Layer 0 styling & sizing contracts](docs/DESIGN.md#layer-0-core).

<a name="readme-platforms"></a>

## Neovim Support and Verification

### Supported versions and migration

**This revision requires Neovim >= 0.12.0**. Devon supports `0.12.x` and `0.13.x`. The [verification matrix](docs/PRD.md#verification) covers `0.12.0`, `0.12.7` and `0.13.0`, each with ordinary attached input and `ui2` with `cmdheight = 0`. Version `0.12.6` stays in range outside the fixed sample set. Buffer-local autocmds still use `buffer`.

**On `0.11`**, upgrade to a supported version before installing `v0.1.0` or `v0.2.0`. To stay on `0.11`, pin [`316cf0793f2a32bcbb6b05014eefa8dcf56a957f`](https://github.com/poryatlas/devon.nvim/commit/316cf0793f2a32bcbb6b05014eefa8dcf56a957f) from the [stage A acceptance record](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863).

Run `:checkhealth devon` for the installed revision’s requirements. The [stage B record](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813) establishes the current support policy. Both the [Base UI results](docs/ROADMAP.md#v010-exit-criteria) and stage B results apply to their respective commits. Use the [004 matrix](specs/004-v02-preview-telemetry/quickstart.md#matrix) to verify each release commit separately.

**Client compatibility.** Level 2 retains all 14 stable level 1 keys and adds 10, for a total of 24. The experimental keys remain `testing` and `testing.grid`. Check what you need with `devon.require({ api = 2, features = { "preview.follow", "kv" } })`. Use `devon.has("actions")` for `devon.help.attach()` and `devon.has("buf")` for `devon.yank()`. Keep your existing detail view if following is unavailable. Disable actions that require a preview when `confirm.preview` is missing. Removal of any stable feature requires at least one full API level of notice.

**Closing a layout.** Display panes default to `q` for close and `g?` for help. Borrowed code panes leave both keys to the editor by default. To restore the previous close binding, set `close_keys = { "q" }` on the layout. This takes over the native `q` prefix, including macro recording, in the matching pane. Set `close_keys = false` or `close_keys = {}` to disable close bindings throughout the layout. Set `help_key = "g?"` or `help_key = false` on an individual pane. Native `?` search remains available.

**Progress and sessions.** Use distinct process-wide keys such as `alpha:build` and `beta:build`. Reusing a key replaces the previous task even if `source` differs. Devon preserves independent snapshots in most-recent-first order and expires terminal state only for the matching key and generation. Return `devon.status()` directly from a statusline expression. When building a format string, use `devon.status({ escape_statusline = true })` once so `50%` displays correctly. Before saving a session, the host calls `devon.close_all({ client = "alpha" })` on the main loop for each client to clean up. Handle any failure before saving. Progress survives window cleanup within the process.

**Prompt drafts.** A prompt destroys its temporary buffer on close. Devon rejects attempts to bind another window to that buffer. Save the text in `on_change` or `done` if you need it later.

<a name="readme-architecture"></a>

## Layered Architecture

`v0.2.0` includes `preview.lua` among **19 core modules**, plus type-only `types.lua` and experimental `testing.lua`. The public module cap at `v1.0.0` is 20. The entry point exposes `devon.popup`, `devon.split`, and `devon.help` as façades.

| Layer | Modules | Focus |
| --- | --- | --- |
| **Layer 0 — Core** | `theme`, `style`, `text`, `render`, `buf`, `guard` | 21 `Devon*` tokens (cap 24) + 3 highlight forms + `"ascii"`/`"unicode"`/`"nerd"` presets, `DevonStyle`/`DevonSize` clamps + read-only `winborder` (`zindex < 100`), pure `text.compile`/`text.fit`/`kv.format`, incremental `DevonDoc` patcher + O(columns) responsive allocator + `DevonSelectionSource`, 3-way buffer ownership + `yank()`, request/cancel tokens & tick coalescing. |
| **Layer 1 — Windows** | `win` (`popup`/`split`), `layout`, `chrome`, `actions` (`help`), `preview` | Following previews, zoom, nested layouts, unified `win` engine preserving `winid`s, multi-resolution `float`/`split` layout (`orientation` + `hysteresis` + `DevonWidget` mount), single `chrome` owner (L0–L5 ladder, fit rescue, focus cue, `%l/%L`), decoupled `actions` + multi-column `g?` help. |
| **Layer 2 — Widgets** | `table`, `tree`, `log`, `prompt`, `confirm` | Tree telemetry and lazy loading, log pause and resume, confirmation previews, stable-ID `table` and `tree` over a shared row engine, responsive table columns, strip-only bounded `log`, paste-safe float or embedded `prompt`, and Cancel-default `confirm`. |
| **Layer 3 — Host & Feedback** | `init`, `status`, `health`, `testing` (`experimental`) | `setup()`, `api_level = 2`, 24 stable and 2 experimental `features`, `has()`, `require()`, client-scoped `close_all(opts?)`, pure `status()`/`status_items()` + host `progress_sink` hook + `User DevonStatus`, `:checkhealth devon`, experimental headless `testing` / `testing.grid()` helpers. |

See the [full architecture and LuaCATS API contract](docs/DESIGN.md).

<a name="readme-roadmap"></a>

## Release Milestones

| Release | Focus |
| --- | --- |
| [v0.0.x](docs/ROADMAP.md#v00x) | Pre-release substrate spike (`api_level = 0`): `render`, 3-way ownership, `win`/2-pane `layout`/`DevonWidget`, `chrome`/`actions`, and experimental headless `testing.grid()` validation. |
| [v0.1.0](docs/ROADMAP.md#v010) | **Released.** Frozen `api_level = 1` core substrate, 21 tokens + 3 highlight forms, `"ascii"`/`"unicode"`/`"nerd"` icons, `DevonStyle`/`DevonSize` clamps, L0–L5 chrome + focus cue, 2-pane `orientation`, core widgets (`table`, `tree`, `log`, `prompt`, `confirm`), 6-point resolution matrix, and deterministic render-cost and local PTY gates. |
| [v0.2.0](docs/ROADMAP.md#v020) | **API level 2 for `azalea.nvim` and `hoopa-ring.nvim`.** `preview.follow`, composed preview `confirm` with `mark_stale` and regeneration tokens, `tree:update_node`/right-aligned columns/indent narrowing/lazy `on_expand`, `kv.format`, `log` pause/resume, `layout:toggle_zoom()`, nested `DevonLayoutBox`, and an opt-in, one-way `0.12+` native progress adapter via `progress_sink`. **Candidate Pool (pull-gated).** `tabs`, multi-select, `ctx.col_id`, `sticky_header`, sections, `match`, `select`. |
| [Candidate Profile](docs/ROADMAP.md#candidate-profile) | Pull-driven **Review / Approval Profile**: float + embedded `composer`, extmark `decor` + `m'`, `layout:set_root()`, and multi-window `role = "code"` diff verification (`:tabnew` + split as recipe). |
| [v1.0.0](docs/ROADMAP.md#v100) | Stable `v1` contracts, deprecation policy, `<= 20` module cap verified, Linux latency baselines (+ macOS & PTY SSH byte metrics), real `azalea.nvim` pin, and `>= 2` independent consumers. |
| [Future](docs/ROADMAP.md#future) | Adopt newly stabilized upstream Neovim APIs within explicit [stop lines](docs/ROADMAP.md#stop-lines) and [co-evolution rules](docs/ROADMAP.md#co-evolution). |

<a name="readme-contributing"></a>

## Documentation and Contributions

- [Product requirements](docs/PRD.md) · [简体中文](docs/PRD.zh-CN.md)
- [Architecture and API design](docs/DESIGN.md) · [简体中文](docs/DESIGN.zh-CN.md)
- [Roadmap](docs/ROADMAP.md) · [简体中文](docs/ROADMAP.zh-CN.md)
- [Contributing](CONTRIBUTING.md) · [简体中文](CONTRIBUTING.zh-CN.md)
- [Security policy](SECURITY.md) · [Repository guidelines](AGENTS.md)
- [Set up or restore Git hooks](CONTRIBUTING.md#contributing-hooks) · [Pull request template](.github/PULL_REQUEST_TEMPLATE.md)

<a name="readme-license"></a>

## License

The code is licensed under the [MIT License](LICENSE). Copyright 2026 Pory Atlas.

The [banner and icon](docs/DESIGN.md#naming) are Pokémon fan art by Pory Atlas. The code license grants no rights to third-party characters or designs.
