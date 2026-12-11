**English** · [简体中文](DESIGN.zh-CN.md) · [Back to README](../README.md) · [PRD](PRD.md) · [Roadmap](ROADMAP.md)

<a name="design"></a>

# Devon.nvim Architecture and Public API Design

This document defines the architectural model, engineering patterns, forbidden anti-patterns, target repository layout (capped at **<= 20 public modules at `v1.0.0`**), LuaCATS type contracts, visual/theming/icon/multi-resolution contracts, Layer 0–3 module interfaces, and host/client integration conventions for `poryatlas/devon.nvim` (`require("devon")`).

<a name="motivation"></a>

## 1. Motivation and Design Drivers

Editor hosts (`poryatlas/azalea.nvim`) and standalone Neovim-frontend tool clients (such as `poryatlas/Hoopa`'s `hoopa-ring.nvim`) need a small, stable, versioned native Lua UI kernel built specifically for real SSH terminals and disciplined buffer isolation:

1. **Upstream maintenance stalls and unversioned internals:** Low-frequency upstream wrappers (such as [`MunifTanjim/nui.nvim`](https://github.com/MunifTanjim/nui.nvim), where tree line-number regression [`#421`](https://github.com/MunifTanjim/nui.nvim/issues/421) / fix [`#422`](https://github.com/MunifTanjim/nui.nvim/pull/422) remained unmerged) stall consumers, while end-user QoL suites such as `snacks.nvim` do not provide general stable-ID table/tree primitives or a versioned `api_level` compatibility contract for third-party plugin dependencies.
2. **Real-terminal correctness, visual polish, and multi-resolution fit:** Naive width math misaligns CJK, `ambiwidth=double` glyphs, tabs, and emoji; full-buffer `nvim_buf_set_lines` shifts/wipes unrelated marks; synchronous `on_change` in `on_lines` triggers textlock `E565` (see [`nui.nvim` `input/init.lua`](https://github.com/MunifTanjim/nui.nvim/blob/f535005e6ad1016383f24e39559833759453564e/lua/nui/input/init.lua#L82-L93) and Neovim's [textlock docs](https://github.com/neovim/neovim/blob/v0.11.0/runtime/doc/api.txt#L367-L377)); naive `<CR>` submission drops same-burst bracketed paste in PTYs; unclamped ratios stretch uncomfortably on 4K ultrawides while fixed breakpoints crush narrow portrait tmux panes.
3. **Host-agnostic singleton with strict size discipline:** Devon is a process-wide dependency (never vendored) with a clean Layer 0–3 substrate, unified `DevonStyle` customization, and explicit stop lines so it stays small, calm, and fast as Neovim `0.12+` evolves.

<a name="engineering-patterns"></a>

## 2. Adopted Engineering Patterns

Synthesizing proven native Neovim UI implementations—including [`esmuellert/codediff.nvim` PR #260](https://github.com/esmuellert/codediff.nvim/pull/260), `lazy.nvim`, `mason.nvim`, `snacks.nvim`, `trouble.nvim` v3, `diffview.nvim`, `neogit`, `grug-far.nvim`, `kubectl.nvim`, `overseer.nvim`, `mini.nvim`, `nvim-dap-ui`, and `neotest`—Devon.nvim enforces **8 engineering patterns** (implemented clean-room under MIT):

| ID | Pattern | Open-source reference | Devon.nvim requirement |
| --- | --- | --- | --- |
| **P1** | **Shared document compilation to real lines + minimal incremental patching** | [`lazy.nvim` `view/text.lua`](https://github.com/folke/lazy.nvim/blob/306a05526ada86a7b30af95c5cc81ffba93fef97/lua/lazy/view/text.lua#L63-L113) · [`mason.nvim` `ui/display.lua`](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason-core/ui/display.lua#L29-L43) · [`overseer.nvim` `render.lua`](https://github.com/stevearc/overseer.nvim/blob/a93d9f6d6defdac4bcd6d2c8ba988650e42e0a0e/lua/overseer/render.lua#L5-L48) | Normalize control bytes/tabs and measure icon slots under runtime `ambiwidth` before `strdisplaywidth()`, compile into typed `DevonDoc` lines and UTF-8 byte spans `[start_byte, end_byte)`, and apply via Layer 0 `render.apply` (0 writes on no-op; `nvim_buf_set_text` / changed-run writes preserving unrelated marks and folds). Keep virtual text decorative only. |
| **P2** | **Logical identity decoupled from screen line numbers** | [`mason.nvim` cursor restore](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason-core/ui/display.lua#L294-L319) · [`codediff.nvim` `ui/lib/tree.lua`](https://github.com/esmuellert/codediff.nvim/blob/d72a1ece94826ca3e46744b5d76b44306038ff7c/lua/codediff/ui/lib/tree.lua#L189-L269) · [`trouble.nvim` v3](https://github.com/folke/trouble.nvim) · [counterexample: `nui.nvim#421`](https://github.com/MunifTanjim/nui.nvim/issues/421) | Persist selection and expansion by unique stable `id`. Validate IDs before touching the buffer, build next-generation `id -> row` and `row -> id` maps atomically, and restore selection plus scroll offset per attached window via `winsaveview()`. |
| **P3** | **Three-way ownership (lifetime, text-write, window) & `DevonWidget` mount** | [`snacks.nvim` `win.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/win.lua#L541-L581) · [`trouble.nvim` `preview.lua`](https://github.com/folke/trouble.nvim/blob/main/lua/trouble/view/preview.lua) · [`diffview.nvim`](https://github.com/sindrets/diffview.nvim) | Separate (1) owned scratch buffers (display vs. open editable `prompt`/`composer`), (2) caller-lent exclusive display buffers, and (3) borrowed `role = "code"` buffers (never touching text, `modifiable`, `filetype`, `undolevels`, `winfixbuf`, baseline UI `win_opts`, or focus `winhighlight`). Mount widgets via typed `DevonWidget` + `DevonAttachmentContext`. |
| **P4** | **Request tokens, cancel chains, and fast-event safety** | [`grug-far.nvim` `tasks.lua`](https://github.com/MagicDuck/grug-far.nvim/blob/91b7e58b6ffc6ddad5acb7a7c1df21257724449e/lua/grug-far/tasks.lua#L84-L123) | Keep handle constructors synchronous on the main loop; capture a monotonic request token (`guard:next()`) when an async job starts and validate `guard:is_current(token)` at application. Schedule fast-event delivery via `vim.schedule` and coalesce high-frequency updates per tick. |
| **P5** | **Multi-bounded streaming log writes and per-window reading protection** | [`grug-far.nvim` update queue](https://github.com/MagicDuck/grug-far.nvim/blob/91b7e58b6ffc6ddad5acb7a7c1df21257724449e/lua/grug-far/actions/search.lua#L133-L158) · [`kubectl.nvim` log session](https://github.com/ramilito/kubectl.nvim/blob/e60cadd8845cced40b9feb1f996faf576a5f6ea8/lua/kubectl/views/logs/session.lua#L139-L185) | Set local `undolevels = -1` on owned log buffers before the first write; bound displayed `max_lines`, queued bytes, and unterminated partial-line length; strip ANSI/`\r`; adjust reader cursor and `topline` per window on top-trim; auto-scroll only when `follow` is active and the window sits at the tail. |
| **P6** | **Clamped multi-resolution orientation, window preservation, and focus stacks** | [`snacks.nvim` `layout.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/layout.lua#L112-L164) · [`diffview.nvim`](https://github.com/sindrets/diffview.nvim) | Clamp float/split sizing (`min`/`max`) across all terminal resolutions; drive `horizontal -> vertical -> single` orientation from fit with hysteresis; observe both `VimResized` and `WinResized`; preserve `winid`s across resizes/hides; guard `E444` only when Devon closes the sole tab's last window; unwind nested modals by recorded `(tabpage, winid)`. |
| **P7** | **Paste-safe, textlock-safe prompt commit path** | [`snacks.nvim` `input.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/input.lua#L122-L135) · [counterexample: `nui.nvim` `input`](https://github.com/MunifTanjim/nui.nvim/blob/f535005e6ad1016383f24e39559833759453564e/lua/nui/input/init.lua#L82-L93) | Coalesce `TextChangedI`/`TextChanged`/`TextChangedP` outside textlock; treat `<CR>` as a commit request keeping buffer/focus/insert mode intact until queued TUI input (including same-burst bracketed paste) applies, then read live lines, join newlines without trimming whitespace, invalidate pending `on_change`, close, restore eligible focus, and call `done` once. Map `i_<C-c>` explicitly. |
| **P8** | **Single chrome owner (L0–L5 ladder) + decoupled action dispatch + `g?` help** | [`snacks.nvim` footer builder](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/win.lua#L843-L861) · [`mason.nvim` header](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason/ui/components/header.lua#L23-L31) | Route all `winbar`/float-`title`/float-`footer` content through one Layer 1 `chrome` composer (`chrome.fit` L0–L5 ladder + fit rescue; never line 1; zero per-redraw Lua callbacks). Resolve actions (`nowait = false` default) through Layer 0 `DevonSelectionSource`, dispatch shared-buffer maps by active window, restore only Devon-owned maps/`winbar`, and serve `g?` help. |

<a name="anti-patterns"></a>

## 3. Forbidden Anti-Patterns

1. **Never place primary data content in virtual text over blank lines** (breaks `/`, `yy`, and Visual selection).
2. **Never invoke user `on_change` synchronously inside `on_lines`, or close a prompt synchronously before queued bracketed paste applies** (triggers textlock `E565` or drops/misroutes pasted text).
3. **Never submit a cached `on_change` string on `<CR>`** (drops characters under SSH coalescing or rapid typing).
4. **Never write hint banners into line 1 of a split buffer, or replace an entire buffer when a single row/highlight changed** (corrupts search, copy, row indexing, and unrelated marks/extmarks).
5. **Never apply baseline UI `win_opts`, focus `winhighlight`, `winfixbuf = true`, `modifiable = false`, `undolevels = -1`, or `filetype` changes to borrowed `role = "code"` buffers, and never pass float-only keys (`border`, `title`, `footer`) to split configurations**.
6. **Never create backdrop overlay windows, set `winblend`, run animation/spinner timers, spawn scrollbar floats, insert vertical padding filler rows, or install per-redraw Lua expressions (`%{%v:lua...%}` in `winbar` or Lua `statuscolumn`)** (wastes SSH bytes, degrades non-truecolor terminals, and breaks idle-zero guarantees).

<a name="architecture"></a>

## 4. Layered Architecture

This diagram shows the implemented `v0.1.0` Base UI (`api_level = 1`).

```mermaid
flowchart TB
  subgraph L3["Layer 3 · Host Setup, Feedback, Capabilities, and Experimental Testing"]
    SETUP["setup(opts?) · api_level · features · has() · require() · close_all(opts?) · :checkhealth devon"]
    FEEDBACK["notify() / status() / status_items() / progress_sink · testing (experimental)"]
  end

  subgraph L2["Layer 2 · Interactive Widgets"]
    DATA["Data views: table · tree (shared row engine) · log"]
    INPUT["Controls: prompt · confirm (Cancel preselected)"]
  end

  subgraph L1["Layer 1 · Windows, Multi-Resolution Layout, Chrome, and Actions"]
    WIN["win (core + popup/split façades) · layout (DevonSize / orientation / DevonPane)"]
    CHROME["chrome (L0–L5 winbar/footer + focus cue) · actions (keymap + g? help)"]
  end

  subgraph L0["Layer 0 · Rendering, Theming, Ownership, and Lifecycle Core"]
    THEME["theme · 21 Devon* tokens (cap 24), 3 hl forms, presets (ascii/unicode/nerd), ColorScheme"]
    STYLE["style · DevonStyle, DevonSize clamps, winborder read-only chain, role='code', zindex<100"]
    TEXT["text · pure compile / fit · render · DevonDoc diff patcher + DevonSelectionSource"]
    BUF["buf · 3-way buffer ownership, namespaces, and yank()"]
    GUARD["guard · request tokens, cancel tokens, tick coalescing, fast-event scheduling"]
  end

  L3 --> L0
  L2 --> L1
  L2 --> L0
  L1 --> L0
```

Dependencies flow strictly downward (`L3 -> L0`, `L2 -> L1 -> L0`), with lazy Layer 1 and 2 façades at the entry point. Layer 1 interacts with Layer 2 widgets strictly via Layer 0 interfaces (`DevonSelectionSource`, `DevonDoc`, `DevonWidget`, `DevonCancelToken`).

<a name="module-layout"></a>

## 5. Target Repository Layout (No `plugin/`, Budget <= 20 Public Modules)

The `v0.1.0` Base UI implementation has **18 core modules**, alongside type-only `types.lua` and experimental `testing.lua`. The planned `v0.2.0` addition of `preview.lua` brings the core count to 19, within the **<= 20 public module cap at `v1.0.0`**. Compatibility entry points `devon.popup`, `devon.split`, and `devon.help.attach` are exposed by `init.lua`.

```text
devon.nvim/
├── lua/devon/
│   ├── init.lua          # L3: setup / api_level / features / has / require / close_all / lazy façades
│   ├── health.lua        # L3: :checkhealth devon (version, isolation, cterm, ambiwidth, setup diagnostics)
│   ├── status.lua        # L3: MRU progress store, host progress_sink hook, pure getters, User DevonStatus
│   ├── testing.lua       # L3 (experimental): headless snapshots, grid(), extmark assertions, fast-event harness
│   ├── types.lua         # Complete LuaCATS ---@class public type definitions
│   ├── theme.lua         # L0: 21 Devon* tokens (cap 24), 3 hl forms, ascii/unicode/nerd presets, lazy ColorScheme
│   ├── style.lua         # L0: DevonStyle, DevonSize clamps, read-only winborder chain, role="code", zindex<100
│   ├── text.lua          # L0: pure normalization, strdisplaywidth/ambiwidth, text.compile, text.fit
│   ├── render.lua        # L0: DevonDoc builder, incremental line/span diff patcher, column allocator, DevonSelectionSource
│   ├── buf.lua           # L0: 3-way buffer ownership hygiene, namespace isolation, and yank()
│   ├── guard.lua         # L0: request tokens, cancel tokens, tick coalescing, in_fast_event scheduling
│   ├── win.lua           # L1: unified window engine (backs devon.popup & devon.split; winid stability, winfixbuf, focus stack)
│   ├── layout.lua        # L1: responsive float/split layout, orientation+hysteresis, WinResized/VimResized, DevonPane
│   ├── chrome.lua        # L1: single winbar/footer/title composer (L0–L5 ladder, fit rescue, focus cue, %l/%L)
│   ├── actions.lua       # L1: decoupled keymap registry, active-window dispatch, ownership-checked restore, g? help (devon.help)
│   ├── table.lua         # L2: multilingual stable-ID data table façade over shared row/column engine
│   ├── tree.lua          # L2: stable-ID collapsible tree over the shared row engine
│   ├── log.lua           # L2: multi-bounded streaming log buffer (max_lines + queue/partial byte caps, ANSI strip)
│   ├── prompt.lua        # L2: paste-safe, textlock-safe live filter prompt (float + embedded pane)
│   └── confirm.lua       # L2: Cancel-default confirmation with cancel_on and bind
├── doc/devon.txt         # Neovim :help documentation (incl. have_nerd_font wiring, file-icon fragments, blend(), :tabnew)
└── tests/run.sh          # Offline deterministic headless test runner (incl. 6-point resolution matrix)
```

Pull-driven candidate modules (`tabs.lua`, `select.lua`, `composer.lua`, `decor.lua`) are added only when a named consumer commits to them; if multiple candidates are promoted, small related capabilities fold into existing layers (`chrome`, `buf`, or shared widget engines) so the public surface stays strictly within **<= 20 modules at `v1.0.0`**.

<a name="types"></a>

## 6. Shared LuaCATS Public Types

All examples below use `local ui = require("devon")`. The source annotations include the table, tree, and log options and methods. Fields marked for a future milestone or the Candidate Pool are type-only in `v0.1.0`. Byte offsets in `DevonSpan` are **0-based start, exclusive end** on 0-based line indices. Candidate action ranges (`ids_in_range(l1, l2)`) are **1-based inclusive** line numbers matching Vim's `line()`. [LuaCATS source](../lua/devon/types.lua)

```lua
---@alias DevonHl string | string[]
---@alias DevonFragment string | { [1]: string, [2]?: DevonHl, id?: string, action?: string }
---@alias DevonTitle string | DevonFragment[]
---@alias DevonPos "left" | "center" | "right"
---@alias DevonSize number | "auto" | { ratio?: number, cells?: integer, min?: integer, max?: integer }
---@alias DevonHlSpec string | vim.api.keyset.highlight -- string = link
---@alias DevonHighlights table<string, DevonHlSpec> | fun(ctx: DevonThemeCtx): table<string, DevonHlSpec>
---@alias DevonIconsSpec "ascii" | "unicode" | "nerd" | (table<string, string> & { preset?: "ascii" | "unicode" | "nerd" })
---@alias DevonCellSpec string | { text: string, hl?: DevonHl, align?: "left" | "right", match?: integer[] } -- match is a v0.2.0 candidate
---@alias DevonStateKind "ready" | "loading" | "empty" | "error"
---@alias DevonAttachmentMode "owned_display" | "owned_editable" | "lent_display" | "borrowed_readonly"
---@alias DevonPaneRef { layout: DevonLayout, pane: string }
---@alias DevonAnchor integer | DevonPaneRef
---@alias DevonProgressSink fun(item: DevonStatusItem)

---@class DevonSetupOpts
---@field border? string | table
---@field help_key? string | false
---@field zindex_base? integer
---@field icons? DevonIconsSpec
---@field highlights? DevonHighlights
---@field notify_sink? fun(text: string, level?: integer, opts?: table)
---@field progress_sink? DevonProgressSink
---@field on_status_change? fun()

---@class DevonThemeCtx
---@field get fun(name: string): vim.api.keyset.get_hl_info -- nvim_get_hl(0, { name = name, link = false })
---@field truecolor boolean                                 -- vim.o.termguicolors
---@field background "dark" | "light"
---@field colors_name? string

---@class DevonStyle -- Unified appearance & sizing mixin accepted by windows, layouts, panes, and modals
---@field title? DevonTitle
---@field title_pos? DevonPos               -- Modals default "center"; panels default "left"
---@field border? string | table            -- Precedence: instance > setup() > read-only vim.o.winborder > "rounded"
---@field padding? integer                  -- Horizontal only; floats default 1, splits default 0
---@field width? DevonSize
---@field height? DevonSize
---@field icons? DevonIconsSpec             -- Partial merge over resolved host icons
---@field highlights? table<string, string> -- Per-instance token-name remapping only (no global group mutation)
---@field zindex_base? integer

---@class DevonSpan
---@field [1] integer       -- 0-based start_byte (inclusive)
---@field [2] integer       -- 0-based end_byte (exclusive)
---@field hl DevonHl
---@field priority? integer

---@class DevonLine
---@field text string
---@field spans DevonSpan[]
---@field id? string        -- Optional stable backend ID mapped to this row
---@field depth? integer
---@field meta? table       -- Optional row metadata

---@class DevonDoc
---@field lines DevonLine[]

---@class DevonSelectionSource
---@field id_at fun(row: integer): string | nil
---@field item_at? fun(row: integer): any
---@field col_at? fun(row: integer, byte_col: integer): string | nil -- Candidate
---@field ids_in_range? fun(l1: integer, l2: integer): string[] -- Candidate, 1-based inclusive
---@field marked_ids? fun(): string[] -- Candidate

---@class DevonAttachmentContext
---@field pane string
---@field bufnr integer
---@field winid? integer          -- nil while pane is hidden
---@field generation integer
---@field attachment? DevonAttachmentMode
---@field role? string
---@field on_dispose fun(fn: fun()): fun()

---@class DevonWidget -- Stable protocol for built-in and custom caller-mounted pane widgets
---@field attach fun(self: DevonWidget, ctx: DevonAttachmentContext)
---@field detach fun(self: DevonWidget, ctx?: DevonAttachmentContext)
---@field on_resize? fun(self: DevonWidget, ctx: DevonAttachmentContext)
---@field selection_source? fun(self: DevonWidget): DevonSelectionSource | nil
---@field destroy fun(self: DevonWidget)

---@class DevonCancelToken
---@field cancel fun(self: DevonCancelToken)
---@field is_cancelled fun(self: DevonCancelToken): boolean
---@field on_cancel fun(self: DevonCancelToken, fn: fun()): fun() -- returns unsubscribe

---@class DevonGuard
---@field next fun(self: DevonGuard, scope?: string): integer
---@field is_current fun(self: DevonGuard, token: integer, scope?: string): boolean
---@field cancel fun(self: DevonGuard, scope?: string)

---@class DevonHandle
---@field cancel fun(self: DevonHandle)
---@field close fun(self: DevonHandle)
---@field is_open fun(self: DevonHandle): boolean
---@field on DevonPromptOn
---@field update fun(self: DevonHandle, patch: DevonPromptUpdatePatch)

---@alias DevonPromptOn
---| fun(self: DevonHandle, event: "change" | "submit", fn: fun(value: string)): fun()
---| fun(self: DevonHandle, event: "cancel", fn: fun()): fun()
---| fun(self: DevonHandle, event: "close", fn: fun(value: string | nil)): fun()

---@alias DevonConfirmOn
---| fun(self: DevonConfirmHandle, event: "select", fn: fun(choice: "cancel" | "confirm")): fun()
---| fun(self: DevonConfirmHandle, event: "confirm" | "cancel", fn: fun()): fun()
---| fun(self: DevonConfirmHandle, event: "close", fn: fun(confirmed: boolean)): fun()

---@class DevonConfirmHandle: DevonHandle
---@field on DevonConfirmOn
---@field update fun(self: DevonConfirmHandle, patch: DevonConfirmUpdatePatch)
---@field mark_stale? fun(self: DevonConfirmHandle, reason?: string) -- Deferred to v0.2.0

---@class DevonPromptUpdatePatch
---@field title? DevonTitle
---@field prompt? string

---@class DevonConfirmUpdatePatch
---@field title? DevonTitle
---@field message? string | DevonFragment[]
---@field confirm_label? string
---@field cancel_label? string

---@class DevonCursorCtx
---@field winid integer
---@field bufnr integer
---@field item? any

---@class DevonColumnSpec
---@field id string
---@field title string
---@field width? integer          -- Fixed display cells; auto-sized up to max_width when omitted
---@field max_width? integer      -- Upper bound for auto-sized display width
---@field min_width? integer      -- Default min(4, title width); numeric right-aligned columns typically 5–7
---@field priority? integer       -- Higher survives longer on narrow screens; first column is implicitly required
---@field flex? number            -- Share of leftover width; default 0 (primary label column: 1)
---@field align? "left" | "right" -- Default "left"

---@class DevonRowSpec
---@field id string                        -- Unique stable row ID within table (duplicate errors)
---@field cells table<string, DevonCellSpec>
---@field hl? DevonHl                      -- Optional row base highlight
---@field data? any                        -- Opaque caller payload exposed via ctx.item / widget:get(id)

---@class DevonTreeNode
---@field id string               -- Unique stable ID across the tree (prefer "group/node" if shared)
---@field label string            -- Primary display text
---@field section? boolean        -- Renders as a collapsible section header (Candidate)
---@field children? DevonTreeNode[]
---@field has_children? boolean   -- v0.2.0 lazy loading via on_expand
---@field expanded? boolean       -- Initial expansion state on first appearance (default false)
---@field columns? table<string, DevonCellSpec> -- Optional right-aligned real-text columns (v0.2.0 Committed)
---@field hl? DevonHl
---@field data? any               -- Opaque caller payload exposed via ctx.item / widget:get(id)

---@class DevonTreeNodePatch -- v0.2.0 Committed
---@field label? string
---@field columns? table<string, DevonCellSpec>
---@field hl? DevonHl
---@field data? any

---@class DevonActionCtx
---@field id? string
---@field ids? string[]           -- Candidate
---@field item? any
---@field col_id? string          -- Candidate
---@field count integer           -- vim.v.count
---@field pane? string
---@field bufnr integer
---@field winid integer
---@field widget? DevonWidget
---@field layout? DevonLayout

---@class DevonActionSpec
---@field key string
---@field mode? string | string[] -- Default "n"; batch actions may declare "x"
---@field desc string
---@field fn fun(ctx: DevonActionCtx)
---@field nowait? boolean         -- Default false (prevents shadowing multi-key maps like gg / g?)
---@field visible? boolean        -- Show in compact chrome footer/winbar (default true)

---@class DevonActionsHandle
---@field detach fun(self: DevonActionsHandle)
---@field open_help fun(self: DevonActionsHandle): DevonWin

---@class DevonWin
---@field open fun(self: DevonWin): integer | nil
---@field hide fun(self: DevonWin): boolean
---@field show fun(self: DevonWin): boolean
---@field close fun(self: DevonWin)
---@field update fun(self: DevonWin, cfg: table)
---@field set_buf fun(self: DevonWin, bufnr: integer, opts?: { attachment?: DevonAttachmentMode }): boolean
---@field focus fun(self: DevonWin): boolean
---@field is_open fun(self: DevonWin): boolean
---@field bufnr fun(self: DevonWin): integer
---@field winid fun(self: DevonWin): integer | nil
---@field set_chrome fun(self: DevonWin, slot: "left" | "center" | "right", fragments: DevonFragment[] | nil)
---@field scroll fun(self: DevonWin, delta: integer)
---@field destroy fun(self: DevonWin)

---@class DevonWinOpts: DevonStyle
---@field role? string            -- Built-in presets: "panel" | "detail" | "prompt" | "confirm" | "select" | "help" | "composer" | "code"
---@field position? "left" | "right" | "above" | "below"
---@field relative? "editor" | "win" | "cursor"
---@field bufnr? integer          -- Creates an owned scratch buffer when omitted
---@field attachment? DevonAttachmentMode
---@field filetype? string        -- Optional filetype override (b:devon_role / b:devon_client always set)
---@field client? string          -- Client namespace for close_all({ client = ... })
---@field enter? boolean          -- Focus on open (default true)
---@field win_opts? table | "inherit" -- "inherit" applies no baseline UI win_opts or winfixbuf (default for role="code")
---@field anchor? DevonAnchor
---@field owner? DevonPaneRef     -- Alias for anchor
---@field owner_win? integer      -- Alias for anchor
---@field on_close? fun()

---@class DevonPane
---@field name string
---@field bufnr fun(self: DevonPane): integer
---@field winid fun(self: DevonPane): integer | nil
---@field is_visible fun(self: DevonPane): boolean
---@field set_buf fun(self: DevonPane, bufnr: integer, opts?: { attachment?: DevonAttachmentMode }): boolean
---@field mount fun(self: DevonPane, widget: DevonWidget)
---@field focus fun(self: DevonPane): boolean
---@field scroll fun(self: DevonPane, delta: integer)
---@field set_chrome fun(self: DevonPane, slot: "left" | "center" | "right", fragments: DevonFragment[] | nil)

---@class DevonPaneSpec: DevonStyle
---@field name string
---@field role? string            -- Default "panel"; use "code" for borrowed code/diff buffers
---@field size? DevonSize         -- Split-axis clamped size (overrides inherited width/height on split axis); size.min drives auto orientation breakpoints
---@field collapse_priority? integer
---@field bufnr? integer          -- Creates an owned scratch buffer when omitted
---@field attachment? DevonAttachmentMode
---@field widget? DevonWidget     -- Optional widget auto-mounted into this pane
---@field actions? DevonActionSpec[]

---@class DevonLayout
---@field open fun(self: DevonLayout): boolean
---@field close fun(self: DevonLayout)
---@field destroy fun(self: DevonLayout)
---@field is_open fun(self: DevonLayout): boolean
---@field pane fun(self: DevonLayout, name: string): DevonPane | nil
---@field winid fun(self: DevonLayout, name: string): integer | nil
---@field focus fun(self: DevonLayout, name: string): boolean
---@field orientation fun(self: DevonLayout): "horizontal" | "vertical" | "single"
---@field switch_pane fun(self: DevonLayout, name: string)
---@field cycle_pane fun(self: DevonLayout, step?: integer)
---@field toggle_zoom fun(self: DevonLayout, name?: string) -- v0.2.0 Committed
---@field on fun(self: DevonLayout, event: string, fn: fun(...)): fun()

---@class DevonLayoutSpec: DevonStyle
---@field mode "float" | "split"  -- Dedicated tabpage uses documented :tabnew + split recipe
---@field position? "left" | "right" | "above" | "below"
---@field client? string          -- Client namespace for close_all({ client = ... })
---@field panes? DevonPaneSpec[]  -- 2-pane (v0.1.0) / 3-pane (v0.2.0) pane list
---@field root? table             -- Reserved key for nested boxes (errors cleanly in v0.1.0 until v0.2.0)
---@field orientation? "auto" | "horizontal" | "vertical" | "single" -- Default "auto"
---@field breakpoints? { horizontal?: { cols?: integer, lines?: integer }, vertical?: { cols?: integer, lines?: integer } }
---@field hysteresis? integer     -- Default 4 cells (prevents drag-resize thrashing)
---@field close_keys? string[]    -- Default { "q" }
---@field on_pane_rebind? fun(pane: string, winid: integer | nil)
---@field on_close? fun()

---@class DevonPromptOpts: DevonStyle
---@field prompt? string
---@field default? string
---@field pane? DevonPane         -- Embed into a layout pane instead of opening a float
---@field anchor? DevonAnchor
---@field owner? DevonPaneRef     -- Alias for anchor
---@field owner_win? integer      -- Alias for anchor
---@field on_change? fun(val: string)
---@field debounce_ms? integer
---@field esc_behavior? "cancel" | "normal" -- Default "cancel"
---@field join_newlines? string   -- Default " " (applied on commit without trimming whitespace)
---@field client? string

---@class DevonPreviewSpec -- v0.2.0 Committed
---@field lines? string[]
---@field doc? DevonDoc
---@field bufnr? integer          -- Borrowed read-only display; never mutates modifiable/filetype
---@field filetype? string        -- Applied only to Devon-owned scratch preview buffers

---@class DevonConfirmOpts: DevonStyle
---@field title DevonTitle
---@field message? string | DevonFragment[]
---@field confirm_label? string
---@field cancel_label? string
---@field anchor? DevonAnchor
---@field owner? DevonPaneRef     -- Alias for anchor
---@field owner_win? integer      -- Alias for anchor
---@field cancel_on? DevonCancelToken
---@field bind? { widget: table, id: string, cancel_on_hidden?: boolean } -- Widget-model membership
---@field preview? DevonPreviewSpec -- v0.2.0
---@field arm_delay_ms? integer   -- v0.2.0
---@field on_regenerate? fun(handle: DevonConfirmHandle, token: integer) -- v0.2.0
---@field client? string

---@class DevonStatusItem
---@field key string
---@field text string
---@field level integer
---@field done boolean
---@field updated_at integer      -- Monotonic timestamp (ms)
---@field status? "running" | "success" | "failed" | "cancel" -- Neovim 0.12-aligned
---@field percent? integer        -- 0..100 when determinate
---@field title? string
---@field source? string

---@class DevonKvItem -- v0.2.0 Committed
---@field label string
---@field value string | DevonFragment[]
---@field badge? { text: string, hl?: DevonHl } -- Dual-encoded badge, e.g., { text = "[stale]", hl = "DevonStale" }

---@class DevonSelectItem -- v0.2.0 Candidate
---@field id string
---@field label string | DevonFragment[]
---@field desc? string
---@field disabled? boolean
```

<a name="layer-0-core"></a>

## 7. Layer 0 — Rendering, Theming, Icons, Sizing, and Ownership Core

- **`theme` (21 `Devon*` tokens, cap 24 until `v1.0.0`, and 14-slot icon catalog, cap 20):**
  - **21 canonical tokens:** `DevonNormal`, `DevonBorder`, `DevonBorderActive` (default `DevonAccent`), `DevonTitle`, `DevonTitleActive` (default `FloatTitle`), `DevonFooter`, `DevonCursorLine`, `DevonHeader`, `DevonAccent`, `DevonKey` (default `Special`), `DevonDim` (default `NonText`), `DevonMatch` (default `Special`), `DevonOk`, `DevonWarn`, `DevonError`, `DevonInfo`, `DevonMuted`, `DevonStale`, `DevonUnknown`, `DevonEstimated`, `DevonMark`. Intentionally omitted: `DevonBadge` pill backgrounds (poor 16-color degradation), `DevonDiff*` (callers pass native `Added`/`Changed`/`Removed`/`DiffAdd`), and per-widget token families (use per-instance remapping).
  - **Three `setup({ highlights })` forms:** link string, explicit `nvim_set_hl` attribute table (explicit RGB without `ctermfg`/`ctermbg` logs a `:checkhealth devon` warning), or dynamic `fun(ctx: DevonThemeCtx): table` (evaluated lazily + on `ColorScheme` inside `pcall`, falling back to defaults on error). Per-instance `DevonStyle.highlights` supports token-name remapping only (resolved at span-compile and `winhighlight`-compose time; never mutating global groups or calling `nvim_win_set_hl_ns`).
  - **Late `setup()` precedence:** Tracks Devon-default vs. host vs. pre-existing user/colorscheme groups across all three forms. Unknown keys are ignored and reported in `:checkhealth`.
  - **Span highlight precedence:** Array `DevonHl` resolves strictly as **`row base -> cell -> semantic override`** (`DevonMatch` / `DevonMark`), without relying on virtual-text `hl_mode`.
  - **Built-in icon presets (`"ascii"` default, `"unicode"`, and opt-in `"nerd"` for Nerd Font v3):**

| Slot | `ascii` (default) | `unicode` | `nerd` (Nerd Font v3, opt-in) | Width group |
| --- | --- | --- | --- | --- |
| `expanded` / `collapsed` / `leaf` | `v` / `>` / ` ` | `▾` / `▸` / ` ` | `U+F0D7` (`nf-fa-caret_down`) / `U+F0DA` (`nf-fa-caret_right`) / ` ` | Twistie (padded to uniform width) |
| `indent_guide` | `  ` | `│ ` | `│ ` | Indent |
| `mark` | `*` | `●` | `U+F111` (`nf-fa-circle`) | Mark (unmarked padded with spaces) |
| `truncate` | `>` | `…` | `…` | 1 cell |
| `separator` | `\|` | `│` | `│` | 1 cell |
| `hint_sep` | `  ` | ` · ` | ` · ` | Free width |
| `prompt` | `> ` | `❯ ` | `U+F054` (`nf-fa-chevron_right`) + ` ` | Free width |
| `ok` / `warn` / `error` / `info` / `loading` | `+` `!` `x` `i` `...` | `✓` `!` `✗` `i` `…` | `U+F058` `U+F071` `U+F057` `U+F05A` `…` (`nf-fa-circle_check`/`triangle_exclamation`/`circle_xmark`/`circle_info`) | Always supplements text; `loading` is static |

  - Every slot is measured at runtime with `strdisplaywidth()` (respecting `setcellwidths()`) and uniform width groups are padded to the group's max width. `"unicode"` excludes emoji-presentation code points and falls back any glyph whose width shifts under `ambiwidth=double` to `"ascii"` (reported in `:checkhealth`). `"nerd"` is strictly opt-in (never auto-detected; hosts may pass `vim.g.have_nerd_font and "nerd" or "ascii"`), uses stable Font Awesome BMP PUA glyphs (`U+F000..U+F2FF`, unaffected by Nerd Font v2->v3 `nf-mdi` churn), keeps runtime `strdisplaywidth()` alignment intact under `ambiwidth=double`, and emits a `:checkhealth` advisory if `ambiwidth=double` is set without `setcellwidths()`. File-type/domain icon packs (`mini.icons`, `nvim-web-devicons`) stay outside Devon's zero-dependency kernel and compose cleanly as `DevonFragment[]` in `format_node`, `cells`, or `DevonTitle`; `blend()` lives in `doc/devon.txt`.
- **`style` (`DevonStyle` & clamped `DevonSize`):**
  - Resolves borders strictly as **instance -> `setup()` -> non-empty read-only `vim.o.winborder` -> `"rounded"`** (structural floats always `"none"`). Computes dynamic `cmdheight` (including `0`), `laststatus`, `showtabline`, and asymmetric border edges.
  - Default clamped sizing (`DevonSize`): console float `{ ratio = 0.85, min = 60, max = 180 }` × `{ ratio = 0.85, min = 16, max = 60 }`; split sidebar `{ ratio = 0.3, min = 30, max = 60 }`; `confirm` `"auto"` `[40, 80]`; `select` `"auto"` `[30, 72]`, max 60% height; `prompt` `{ ratio = 0.5, min = 30, max = 80 }` × `1`; `help` `"auto"` max `100` (multi-column grid when wide).
  - Enforces local `zindex < 100` (`layout = 50 < prompt = 60 < composer = 65 < confirm/select = 70 < help = 80`, configurable via `zindex_base`). Baseline UI `win_opts` never apply to `role = "code"` or `win_opts = "inherit"`.
- **`text` (pure) and `render` (public incremental patcher & responsive column allocator):**
  - `text.compile(fragments) -> { text, spans }` and `text.fit(fragments, width, opts?) -> DevonFragment[]` are **strictly pure** (zero highlight/augroup side effects).
  - `render.apply(bufnr, ns, doc, opts?)` validates IDs before mutating the buffer, derives text, span, and `id <-> row` diffs independently (0 text writes on no-op or highlight-only updates; changed-run / `nvim_buf_set_text` writes preserving unrelated marks/folds), applies horizontal `padding` (leading space; right width reserved; zero trailing spaces; zero vertical filler rows), and implements `DevonSelectionSource`.
  - The **pure O(columns) responsive column allocator** (1) drops lowest-`priority` columns while `sum(min_width) + separators > width` (contributing `+N cols` in `DevonDim` to chrome `right`), (2) assigns natural widths capped at `width`/`max_width`, (3) distributes leftover space by `flex`, and (4) shrinks lowest-`priority` columns down to `min_width` before truncating with `icons.truncate`.
- **`buf` and `guard`:**
  - Enforces 3-way buffer attachment (`owned_display`/`owned_editable`, `lent_display`, `borrowed_readonly`), sets `b:devon_role`/`b:devon_client`, permits one text renderer and multiple namespace-isolated decoration attachments per buffer, and owns `yank(text, opts?)` (re-exported at Layer 3).
  - `guard` provides `guard.new()` (`:next`, `:is_current`, `:cancel`), `guard.token()` (`DevonCancelToken`), per-tick coalescing (`batch(fn)`), and `vim.in_fast_event()` scheduling for async delivery while keeping constructors synchronous.

<a name="layer-1-windows"></a>

## 8. Layer 1 — Windows, Multi-Resolution Layout, Chrome, Actions, and Preview

- **`win` core (`devon.popup` / `devon.split` façades):** One internal window engine exposing idempotent `open()`, `hide()`, `show()`, `update(cfg)`, `focus()`, `is_open()`, `bufnr()`, `winid()`, `set_chrome()`, and `destroy()`. Preserves `winid`s across hides (`hide = true` on floats) and resizes (`nvim_win_set_config` / `nvim_win_set_width` / `nvim_win_set_height`). `winfixbuf` buffer swaps run inside `pcall`, restoring prior `winfixbuf`, revalidating `winid` and actual `bufnr`, and reapplying chrome only if still owned.
- **`layout` (`ui.layout.new(spec) -> DevonLayout`):**
  - Supports `mode = "float" | "split"` (dedicated tabpage documented as `:tabnew` + split recipe) and `orientation = "auto" | "horizontal" | "vertical" | "single"` with `hysteresis` (default `4` cells) and `layout:on("orientation", fn)`. Under `"auto"`: `horizontal` if pane `size.min` widths + borders fit -> `vertical` if pane `size.min` heights + chrome fit -> `single` (focused pane visible, hidden panes `winid = nil`, `left` chrome shows pane indicator e.g. `routes 1/2`, switch via `switch_pane`/`cycle_pane`). Built-in 2-pane defaults correspond to `96` cols horizontal, `60` cols single-pane fallback, and `20` lines vertical minimum.
  - One disposable resize watcher per console handles both `VimResized` and `WinResized` (filtered, coalesced, evaluated against allocated space). `toggle_zoom(name?)` (`v0.2.0` Committed) reuses `single` mode with no hardcoded default key.
  - Expected winids + relayout generation separate internal topology changes from external close events; `E444` blank replacement windows are created ONLY when Devon initiates closing the last ordinary window of the sole tabpage; nested modals unwind by `(tabpage, winid)` only while owning focus.
  - Exposes `DevonPane` for mounting typed `DevonWidget` instances. The layout calls `detach(ctx)` with that attachment's context after its `on_dispose` hooks, so a widget can release the corresponding view when multiple windows detach out of order. Widgets can ignore the optional context.
- **`chrome` (single `winbar` / `title` / `footer` owner):**
  - Automatically routes bordered float titles to native `title` + `title_pos` and hints to `footer`, and routes borderless floats + splits to `winbar` (escaping `%` -> `%%` and collapsing array `DevonHl` to its last element for `%#Group#`). Fits all titles/footers via `text.fit()` before calling Neovim.
  - Pure `chrome.fit(slots, W)` degradation ladder: **L0** (`left + center + right`) -> **L1** (drop `center`) -> **L2** (`right` -> `g? help`) -> **L3** (truncated title + counter) -> **L4** (truncated title only) -> **L5** (omit `winbar` on 1-row borderless floats to avoid `E36`). **Fit rescue:** drops a visible float's border to `"none"` when it cannot fit with borders yet fits borderless.
  - Focus cue (layouts with >= 2 visible panes): coalesced `WinEnter` updates Devon-owned `FloatBorder:DevonBorder[Active]` / `FloatTitle:DevonTitle[Active]` on floats and `WinBar`/`WinBarNC` + `DevonTitleActive` on splits; NEVER touches `winhighlight` on `role = "code"`.
  - Position indicator (only when content overflows window height): native `%l/%L` or `%P` in `winbar`; coalesced `CursorMoved` `12/80` in float `footer`.
- **`actions` (`devon.help.attach` façade):** Binds buffer-local keymaps (`nowait = false` default, rejecting duplicate `(mode, key)`), resolves `DevonActionCtx` via Layer 0 `DevonSelectionSource`, dispatches shared-buffer maps by active window, distinguishes inherited/global maps from overridden local maps, restores only Devon-owned maps/`winbar` on `detach()`, styles compact hints (`DevonKey` + `DevonMuted` + `DevonDim` `hint_sep`), and renders the `g?` multi-column cheat-sheet float.
- The planned `v0.2.0` **`preview.follow(source, target_pane, render_fn, opts?)`** is a reusable debounced, generation-guarded master-detail controller supporting both `DevonDoc`/`lines` and non-mutating borrowed read-only file buffers plus remote `<C-d>/<C-u>` scrolling.

<a name="layer-2-widgets"></a>

## 9. Layer 2 — Data Views and Interactive Controls

- **`ui.table.new(...)`** and **`ui.tree.new(...)`** implement `DevonWidget` over the shared Layer 0 row engine.
  - Coalesce updates per tick (`:batch(fn)`), expose `:mount(pane | winid)`, `:get(id)`, `:on("cursor", fn) -> unsubscribe`, `:set_state(state, msg?: string | DevonFragment[])`, and per-window `winsaveview()` restore. Callers own sorting/filtering and pass ordered arrays to `:render()`.
  - `:get(id)` reflects accepted data synchronously. The live `selection_source()` tracks committed screen rows, and cursor events carry a `DevonCursorCtx` for the active participating window. Shared views use the narrowest visible participating window's usable width.
  - **`v0.1.0` core:** `table` (`:render`, `:update_cell`, `:current_id`, `:select_by_id`, responsive column allocation via `min_width`/`priority`/`flex`, `+N cols` indicator); `tree` (`:render`, `:toggle`, `:expand`, `:collapse`, `:current_id`, `:select_by_id`, `format_node(node, { depth, expanded, marked, width, icons })`).
  - **`v0.2.0` Committed (`hoopa-ring.nvim`):** `tree:update_node(id, patch)`, right-aligned real-text `columns` with responsive allocation, tree indent narrowing (`depth * indent > 40%` -> 1 cell, guides off), per-node generation-guarded lazy `on_expand(id, done)`.
  - **`v0.2.0` Candidate Pool:** multi-select (`:toggle_mark`, `:marked_ids`, `:ids_in_range` + live Visual `ctx.ids`), `ctx.col_id` cell matrix lookup, cell `match?: integer[]` (`DevonMatch`), collapsible `section = true` headers, `table` `sticky_header`.
- **`ui.log.new({ bufnr?, attachment?, max_lines?, max_queue_bytes?, max_partial_bytes?, follow?, flush_ms?, ... })`**:
  - **`v0.1.0`** provides `:append(chunks)`, `:clear()`, `:set_follow(bool)`, `:set_state`, `:mount`, `:bufnr`, and `:destroy`. It sets local `undolevels = -1` on owned logs before first write, bounds displayed lines, queued bytes, and unterminated partial-line length, strips ANSI and handles `\r` overwrites, adjusts each reader's cursor and `topline` on top-trim, and drops late appends after destruction.
  - **`v0.2.0` Committed:** `:pause()`, `:resume()` with unread and truncation indicators. (No terminal-buffer mode or mutable history rewrites inside `log`.)
- **`ui.kv.format(items, opts?) -> DevonDoc`** (`v0.2.0` Committed): Pure formatter in Layer 0 `text`, re-exported at `devon.kv.format`.
- **`ui.prompt(opts, done) -> DevonHandle`** accepts `DevonStyle` and uses `filetype = "devon_prompt"` in a float or embedded layout pane (`opts.pane`). It coalesces `on_change` outside textlock (`E565`). A `<CR>` commit request waits for queued TUI input (including same-burst bracketed paste) before reading live lines and joining them with `join_newlines` (default `" "`, preserving whitespace). It invalidates pending `on_change`, closes, restores eligible focus, and invokes `done(val | nil)` once. It handles completion-menu `<CR>`, `i_<C-c>`, cancel-from-`on_change`, and chaining. `handle:update({ title?, prompt? })` changes presentation.
  - An embedded prompt takes over a visible managed display pane, suspending its widget, pane actions, and layout close keys. Hidden or closed panes and panes with `borrowed_readonly` or `role = "code"` are ineligible. The captured value is submitted only after successful pane restoration. If restoration loses the binding or writer grant, the successor is preserved and the prompt follows the cancellation path.
- **`ui.confirm(opts, done) -> DevonConfirmHandle`** accepts `DevonStyle`, requires a title, and preselects Cancel. Only explicit confirmation yields `done(true)`. All other exits yield `done(false)` once. `cancel_on` and `bind` cancel independently. `bind` cancels if the ID is missing from the dataset accepted by `:render()`. A collapsed descendant cancels only when `cancel_on_hidden = true`. For externally filtered tables, pass only a backend-driven `cancel_on` token to cancel on backend deletion and keep the dialog open across filtering. Authoritative validation runs in the backend at execution time.
  - `handle:update({ title?, message?, confirm_label?, cancel_label? })` changes presentation and resets the choice to Cancel when wording changes. Level 1 rejects `preview`, `on_regenerate`, `arm_delay_ms`, `enabled`, and `reason` in options and patches, even when a field is set to `false` or `0`. It reports `has("confirm.preview") == false`.
  - The `v0.2.0` plan adds composed `preview` (`<C-d>/<C-u>`), optional `handle:mark_stale(reason?)`, extended `handle:update({ preview?, message?, enabled?, reason? })`, and request-token `on_regenerate(handle, token)` so stale completions cannot re-arm Confirm.
- Both modals also expose `.open(opts, done)`. Their `on(event, fn)` payloads are defined by `DevonPromptOn` and `DevonConfirmOn`. Confirm emits `"select"` on a choice change. Unknown events raise a validation error. The returned unsubscribe function is idempotent and safe during emission.
  - After settlement, buffer lock, teardown, and eligible focus restoration, terminal listeners run synchronously in registration order for the outcome event first and `"close"` second, followed immediately by a single `done(...)`. An embedded prompt that loses its binding during release emits `"cancel"` then `"close"` with `nil`, followed by `done(nil)`.
  - If a terminal listener raises, the remaining listeners and `done(...)` still run. The first listener error is re-raised unchanged afterward. If all listeners succeed, any error from `done(...)` propagates unchanged.
- **Pull-driven Candidates (`select`, `composer`, `decor`):** Built only when a named consumer commits (`select` in `v0.2.0` Candidate Pool; embeddable `composer` and extmark-backed `decor` + `m'` nav in the Review/Approval Candidate Profile).

<a name="layer-3-host-feedback"></a>

## 10. Layer 3 — Host Interface, Progress, Health, and Testing

- **`ui.api_level`** is cumulative (`0` spike, `1` in `v0.1.0`, `2` planned for `v0.2.0`). **`ui.has(feature)`** and **`ui.require({ api = n, features = { ... } }) -> boolean, string?`** are side-effect free. Level-0 and level-1 requirements pass when their requested keys are present. Stable features require a full API-level deprecation window before removal. Experimental features evolve outside `api_level`.
  - `ui.features.stable` has 14 keys (`render`, `buf`, `guard`, `win`, `layout`, `chrome`, `actions`, `table`, `tree`, `log`, `prompt`, `confirm`, `status`, `health`). `ui.features.experimental` has 2 (`testing`, `testing.grid`). The `confirm.preview`, `preview.follow`, and `kv` keys are reserved for `v0.2.0`.
- **`ui.setup(opts?)`** merges the supplied `DevonSetupOpts` keys into shared defaults. Omitted keys keep their values. Supplying `highlights` or `icons` replaces that setting. Host defaults resolve at open/render time. Per-instance `DevonStyle` overrides let standalone clients customize without calling `setup()`.
- **`ui.notify(text, level?, opts?)`** delegates keyless calls to `notify_sink` or the current `vim.notify`. Keyed calls maintain the MRU progress table with 0.12-aligned `status`/`percent`/`title`/`source`, terminal retention `clear_after_ms = 3000`, and terminal `WARN+` forwarding. On the main loop, the optional host `progress_sink(item)` receives a fresh snapshot of the current keyed publication. Expiry calls neither sink. `User DevonStatus` and throttled `on_status_change` (at most once per `100` ms) track mutation and expiry. The built-in Neovim `0.12+` `nvim_echo({ kind = "progress" })` adapter is planned for `v0.2.0`. **`ui.status(opts?) -> string`** and **`ui.status_items() -> DevonStatusItem[]`** are strictly pure getters.
- **`ui.yank(text, opts?)`** (re-exported from Layer 0 `buf`), **`ui.close_all(opts?)`** (client-scoped via `{ client = "..." }` or all owned scratch panes), **`:checkhealth devon`**, and **`ui.testing`** (`experimental`: headless buffer/extmark snapshots, `testing.grid()` screen snapshots, fast-event harness).

<a name="host-integration"></a>

## 11. Host vs. Standalone Client Integration

Devon.nvim is a **process-wide singleton dependency (not vendored)** with zero per-client factory injection:

1. **Editor host (e.g., `azalea.nvim`):** Verifies capabilities via `devon.require(...)`, then calls `devon.setup(...)` once to configure theme links/attributes/derive hook, icon preset, default border, and statusline/progress bridge. The host retains ownership of global `vim.ui.input` and `vim.ui.select`.
2. **Standalone tool client (e.g., `hoopa-ring.nvim`):** Declares `dependencies = { "poryatlas/devon.nvim" }`, calls `require("devon")` directly, checks `devon.require(...)`, scopes windows via `client = "tool"`, uses `DevonStyle` for any per-instance styling, and leaves `devon.setup()` to the host.

```lua
-- Editor host checks capabilities, then configures once.
local devon = require("devon")
if devon.require({ api = 1, features = { "status" } }) then
  devon.setup({
    border = "rounded",
    help_key = "g?",
    icons = vim.g.have_nerd_font and "nerd" or "unicode", -- or "ascii" (default) / partial override table
    highlights = function(ctx)
      return {
        DevonBorderActive = "DiagnosticInfo", -- link form
        DevonKey = { fg = "#89b4fa", ctermfg = 12, bold = true }, -- attribute table with cterm fallback
      }
    end,
    on_status_change = function() vim.cmd.redrawstatus() end,
  })
end

-- Standalone tool client uses the API directly.
local devon = require("devon")
local ok, err = devon.require({
  api = 1,
  features = { "layout", "tree", "table", "log", "prompt", "confirm", "status" },
})
if not ok then
  vim.notify(err, vim.log.levels.ERROR)
  return
end
devon.notify("Probing endpoints...", vim.log.levels.INFO, { key = "tool:probe" })
```

[Vimdoc and recipes](../doc/devon.txt)

<a name="naming"></a>

## 12. Naming and Identity

- **Repository and module:** `poryatlas/devon.nvim` · `require("devon")`
- **Origin:** Named after **Devon Corporation** in Rustboro City, Hoenn (Pokémon)—the region's precision instrument maker behind the PokéNav, Devon Scope, and Devon Parts. The five-letter lowercase ASCII name reads cleanly as an engineering library while carrying a Hoenn Easter egg alongside `poryatlas/azalea.nvim` (Azalea Town, Johto).
- **Icon:** [assets/icon.png](../assets/icon.png) depicts a minimalist isometric Devon Corporation Headquarters with emerald-teal modular split-pane windows, a rooftop precision gear and Devon Scope dome, and a peeking Beldum.
