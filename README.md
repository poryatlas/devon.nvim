<p align="center">
  <img src="assets/icon.png" width="72" height="72" alt="Devon Corporation Headquarters">
</p>
<h1 align="center">Devon.nvim</h1>
<p align="center">
  <strong>SSH-safe, zero-dependency, versioned native Lua UI kernel for Neovim frontends to external tools.</strong>
</p>
<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a><br>
  <a href="docs/PRD.md">Product requirements</a> · <a href="docs/DESIGN.md">Architecture &amp; API</a> · <a href="docs/ROADMAP.md">Roadmap</a> · <a href="CONTRIBUTING.md">Contributing</a> · <a href="LICENSE">MIT License</a>
</p>

`poryatlas/devon.nvim` (`require("devon")`) takes its name from Devon Corporation in Rustboro City, Hoenn—the precision instrument maker behind the PokéNav, Devon Scope, and Devon Parts. The icon depicts Devon Corporation Headquarters with a peeking Beldum. The `v0.0.x` (`api_level = 0`) pre-release substrate spike is implemented and qualified ahead of `v0.1.0` (`api_level = 1`) Layer 2 widgets.

<a name="readme-design"></a>

## Project Design

1. **Small, zero-dependency native kernel.** Built clean-room on **Neovim >= 0.11.0** with zero third-party runtime dependencies, no top-level `plugin/` directory, and a hard **<= 20 public modules** cap at `v1.0.0`. `require("devon")`, `devon.has()`, and pure formatters (`text.compile`, `text.fit`, `kv.format`) have zero side effects; 21 `default = true` `Devon*` highlight groups (cap 24) and a single `ColorScheme` augroup initialize lazily on the first highlight-applying operation (or `setup()`).
2. **Visual craft, multi-resolution fit, and SSH isolation.** Works completely with `mouse = ""` and zero idle redraws. Supports styled titles (`DevonTitle`), three highlight customization forms, `"ascii"` / `"unicode"` / opt-in Nerd Font v3 `"nerd"` icon presets (with runtime `strdisplaywidth()` + `ambiwidth` handling), clamped `DevonSize` sizing across `40×12` to `320×80` terminals, fit-driven `horizontal -> vertical -> single` orientation with hysteresis, L0–L5 chrome degradation + focus cues, and real-text incremental patching (`render`). Respects `vim.o.winborder` read-only, never overrides `vim.ui.input` / `vim.ui.select` / `vim.notify`, never binds `<leader>` or shadows `?` (default help key `g?`, actions default `nowait = false`), and rejects animations, backdrop windows, `winblend`, scrollbar floats, and per-redraw Lua callbacks.
3. **Versioned singleton for hosts and standalone clients.** Editor hosts (such as `poryatlas/azalea.nvim`) verify capabilities via `devon.require(...)` and call `devon.setup(...)` once. Standalone tool clients (such as `poryatlas/Hoopa`'s `hoopa-ring.nvim`) declare `poryatlas/devon.nvim` as a dependency (never vendored), customize per-instance appearance via `DevonStyle`, never call `setup()`, and run identically standalone or inside a configured host.

<a name="readme-usage"></a>

## Planned Integration

Editor host (check capabilities, then configure once):

```lua
local devon = require("devon")
if devon.require({ api = 1, features = { "status" } }) then
  devon.setup({
    border = "rounded",
    help_key = "g?",
    icons = vim.g.have_nerd_font and "nerd" or "unicode", -- or "ascii" (default) / partial override table
    highlights = host_theme_links,
    on_status_change = redraw_statusline,
  })
end
```

Standalone tool client (zero host coupling, never calls `setup()`):

```lua
local devon = require("devon")
local ok, err = devon.require({ api = 1, features = { "layout", "tree", "table", "status" } })
if not ok then
  vim.notify(err, vim.log.levels.ERROR)
  return
end
devon.notify("Probing endpoints...", vim.log.levels.INFO, { key = "client:probe" })
```

See the [host and client integration contract](docs/DESIGN.md#host-integration).

<a name="readme-appearance"></a>

## Appearance, Theming, and Multi-Resolution

Devon exposes **21 semantic `Devon*` tokens** (hard cap 24 until `v1.0.0`), a **14-slot icon catalog** (`"ascii"` default, `"unicode"`, and opt-in Nerd Font v3 `"nerd"`), and one unified **`DevonStyle`** mixin across windows, layouts, panes, and modals:

```lua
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

The API floor is **Neovim >= 0.11.0**, targeting the `0.11.x` and `0.12.x` release lines (CI qualification targets: `0.11.0`, `0.12.0`, and `0.12.6`, plus a `0.12` `ui2` + `cmdheight = 0` row), with a rolling two-minor floor (`0.13` advances the floor to `0.12`). All buffer-local autocmds use `buffer`, with zero `0.10` shims. Verification is reported separately across offline headless (`0.11`/`0.12`, including the 6-point multi-resolution matrix `40×12`–`320×80`, `notermguicolors`, and `ambiwidth=double`), experimental grid snapshots, PTY / SSH (`mouse = ""`, bracketed paste + `<CR>`, `yank()` without clipboard queries), and host / standalone integration. See [verification gates](docs/PRD.md#verification).

<a name="readme-architecture"></a>

## Layered Architecture

The committed `v0.1.0` + `v0.2.0` kernel ships **19 committed core modules** (18 in `v0.1.0` + `preview.lua` in `v0.2.0`, strictly within the **<= 20 public module cap at `v1.0.0`**), with `devon.popup`, `devon.split`, `devon.help`, and `devon.kv.format` re-exported from `init.lua`:

| Layer | Modules | Focus |
| --- | --- | --- |
| **Layer 0 — Core** | `theme`, `style`, `text`, `render`, `buf`, `guard` | 21 `Devon*` tokens (cap 24) + 3 highlight forms + `"ascii"`/`"unicode"`/`"nerd"` presets, `DevonStyle`/`DevonSize` clamps + read-only `winborder` (`zindex < 100`), pure `text.compile`/`text.fit`/`kv.format`, incremental `DevonDoc` patcher + O(columns) responsive allocator + `DevonSelectionSource`, 3-way buffer ownership + `yank()`, request/cancel tokens & tick coalescing. |
| **Layer 1 — Windows** | `win` (`popup`/`split`), `layout`, `chrome`, `actions` (`help`), `preview` | Unified `win` engine preserving `winid`s, multi-resolution `float`/`split` layout (`orientation` + `hysteresis` + `toggle_zoom` + `DevonWidget` mount), single `chrome` owner (L0–L5 ladder, fit rescue, focus cue, `%l/%L`), decoupled `actions` + multi-column `g?` help, reusable `preview.follow` controller (`v0.2.0` Committed). |
| **Layer 2 — Widgets** | `table`, `tree`, `log`, `prompt`, `confirm` | Shared-engine stable-ID `table`/`tree` (responsive columns, `tree:update_node` + lazy `on_expand` in `v0.2.0`), strip-only multi-bounded `log` (`pause`/`resume` in `v0.2.0`), paste-safe float/embedded `prompt`, Cancel-default & composed-preview `confirm`. Pull-driven candidates: `tabs`, `select`, `composer`, `decor`. |
| **Layer 3 — Host & Feedback** | `init`, `status`, `health`, `testing` (`experimental`) | `setup()`, cumulative `api_level`, `stable`/`experimental` `features`, `has()`, `require()`, client-scoped `close_all(opts?)`, pure `status()`/`status_items()` + `0.12+` `progress_sink` + `User DevonStatus`, `:checkhealth devon`, experimental headless `testing` / `testing.grid()` helpers. |

See the [full architecture and LuaCATS API contract](docs/DESIGN.md).

<a name="readme-roadmap"></a>

## Release Milestones

| Release | Focus |
| --- | --- |
| [v0.0.x](docs/ROADMAP.md#v00x) | Pre-release substrate spike (`api_level = 0`): `render`, 3-way ownership, `win`/2-pane `layout`/`DevonWidget`, `chrome`/`actions`, and experimental headless `testing.grid()` validation. |
| [v0.1.0](docs/ROADMAP.md#v010) | Frozen `api_level = 1` core substrate, 21 tokens + 3 highlight forms, `"ascii"`/`"unicode"`/`"nerd"` icons, `DevonStyle`/`DevonSize` clamps, L0–L5 chrome + focus cue, 2-pane `orientation`, core widgets (`table`, `tree`, `log`, `prompt`, `confirm`), 6-point resolution matrix, and deterministic render-cost/PTY gates (unblocks `azalea.nvim` `v0.1`). |
| [v0.2.0](docs/ROADMAP.md#v020) | **Committed (`azalea.nvim` + `hoopa-ring.nvim`):** `preview.follow`, composed preview `confirm` + regeneration tokens, `tree:update_node`/columns/indent narrowing/lazy `on_expand`, `kv.format`, `log` pause/resume, `layout:toggle_zoom()`, nested `DevonBox`, `0.12+` `progress_sink`. **Candidate Pool (pull-gated):** `tabs`, multi-select, `ctx.col_id`, `sticky_header`, sections, `match`, `select`. |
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

Enable the Git hooks from the repository root.

```sh
git config --local core.hooksPath .githooks
```

<a name="readme-license"></a>

## License

[MIT License](LICENSE). Copyright 2026 Pory Atlas.
