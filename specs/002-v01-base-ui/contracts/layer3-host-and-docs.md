# Contract: Layer 3 Entrypoint, Status, Health & Vimdoc (`v0.1.0` / `api_level = 1`)

**Feature**: `002-v01-base-ui` | **Target**: `api_level = 1` | **Layering**: `L3 -> L0` (lazy façades for `L1`/`L2`; zero eager loading or side effects on `require("devon")`)

## 1. `lua/devon/init.lua`

- **Zero-side-effect invariant**: `require("devon")`, `devon.has(unknown)`, `devon.require(...)`, `devon.text.compile(...)`, `devon.text.fit(...)`, `devon.status(...)`, and `devon.status_items()` perform **0** highlight definitions, **0** autocmds, **0** timers, **0** global option mutations, and **0** I/O.
- **Version & Capability Tiers**:
  - `devon.api_level = 1`
  - `devon.features.stable` (**14** capability keys):
    `{ render = true, buf = true, guard = true, win = true, layout = true, chrome = true, actions = true, table = true, tree = true, log = true, prompt = true, confirm = true, status = true, health = true }`
  - `devon.features.experimental` (**2** capability keys):
    `{ testing = true, ["testing.grid"] = true }`
  - `devon.has("confirm.preview") == false`, `devon.has("preview.follow") == false`, `devon.has("kv") == false` (reserved for `v0.2.0`).
  - `devon.require({ api = 0, ... })` and `devon.require({ api = 1, features = { ... } })` both succeed when requested features exist.
- **Host Setup (`devon.setup(opts?)`)**:
  - Merges top-level keys (`border`, `help_key`, `zindex_base`, `notify_sink`, `progress_sink`, `on_status_change`) into the single shared `M.setup_opts` table (validating function types for sinks/callbacks when provided); atomically replaces explicitly supplied `highlights` / `icons` and immediately initializes the 21 canonical `Devon*` tokens and single `DevonTheme` `ColorScheme` augroup via `theme.apply_setup()`.
  - Render-time default resolution: every Layer 1/2/3 façade reads from `M.setup_opts` dynamically so clients loaded before `devon.setup(...)` automatically inherit host configuration.
- **Exports & Lazy Façades**:
  - Direct functions: `has`, `require`, `setup`, `close_all`, `yank`, `notify`, `status`, `status_items`.
  - Lazy modules/façades via `__index`: Layer 0 (`theme`, `style`, `text`, `render`, `buf`, `guard`), Layer 1 (`win`, `popup`, `split`, `layout`, `chrome`, `actions`, `help`), Layer 2 (`table`, `tree`, `log`, `prompt`, `confirm`), Layer 3 (`health`, `testing`).
  - `devon.prompt` and `devon.confirm` are callable tables (`devon.prompt(opts, done)` / `devon.prompt.open(opts, done)` and `devon.confirm(opts, done)` / `devon.confirm.open(opts, done)`), propagating `M.setup_opts`.

<a name="status-api"></a>

## 2. `lua/devon/status.lua` (Backed via `devon.notify`, `devon.status`, `devon.status_items`)

- **Keyless `devon.notify(text, level?, opts?)`** (`opts == nil` or `opts.key == nil`):
  - Validates `text` (string) and optional `level` (integer, default `vim.log.levels.INFO`).
  - On main-loop delivery, resolves `setup_opts.notify_sink` or the current `vim.notify` and delegates `(text, level, opts)`. The call leaves the MRU store and timers untouched and emits no `User DevonStatus`.
- **Keyed `devon.notify(text, level?, opts)`** (`type(opts.key) == "string" and opts.key ~= ""`):
  - Normalizes `DevonStatusItem`:
    - `key = opts.key`
    - `text = text`
    - `level = level or vim.log.levels.INFO`
    - `status = opts.status` (validated if present: `"running" | "success" | "failed" | "cancel"`)
    - `done = (opts.done == true) or (opts.status == "success" or opts.status == "failed" or opts.status == "cancel")`
    - `updated_at = math.floor(vim.uv.hrtime() / 1e6)`
    - `percent = opts.percent` (validated integer `0..100` if present), `title = opts.title`, `source = opts.source`
  - Synchronously commit the normalized item, assign the next store-wide generation from `StatusStore.next_generation`, move `key` to MRU index `1`, and capture a fresh `DevonStatusItem` snapshot in pure Lua. These steps preserve call order even in fast events. The counter never resets on removal or expiry, so recreating a key cannot match older work.
- **Main-loop delivery for both notify paths**.
  - With `vim.in_fast_event()`, defer all host-facing work via `vim.schedule`: keyless `notify_sink` / `vim.notify`, keyed `WARN+` forwarding for terminal items, `progress_sink(item)`, throttled `on_status_change`, `User DevonStatus`, and timer arming and cleanup. Expiry and throttle timer callbacks enter the main loop via `vim.schedule_wrap` or `guard.schedule`.
  - Recheck `(key, generation)` before keyed delivery and after host callbacks before any further keyed work. Dispose superseded expiry handles on the main loop without affecting the timer of a replacement entry.
  - For the current generation of a committed keyed mutation, forward `(item.text, item.level, opts)` to `notify_sink` or dynamic `vim.notify` when `item.done` and `item.level >= vim.log.levels.WARN`. When configured, deliver the captured fresh copy one-way via `pcall(setup_opts.progress_sink, snapshot)` (Q5). Mutating that copy leaves the store intact.
  - For a terminal item, `clear_after_ms` is an integer `>= 0` (default `3000`). At `0`, remove the item after sink delivery if `entries[key].generation` still matches. Otherwise arm a one-shot expiry timer on the main loop and recheck the same generation at expiry before removing the item. This preserves a replacement published by synchronous re-entry from a host sink. Expiry calls neither sink.
  - On mutation or expiry, emit `vim.api.nvim_exec_autocmds("User", { pattern = "DevonStatus", modeline = false })` and throttle `on_status_change` to at most once per `100` ms with a single disposable trailing one-shot timer. These change notifications refer to the current store, including after removal.
- **Pure Getters (zero side effects, zero redraws, zero autocmds, zero timers)**:
  - `devon.status(opts?) -> string`:
    - Returns `""` when idle or when `max_width <= 0` (`max_width` defaults to `48`).
    - Reads the MRU head item's message and collapses line breaks (`\r` / `\n`) to single spaces. With `rest` remaining items, use the suffix `" (+" .. rest .. ")"` when `rest > 0`, otherwise `""`.
    - When `0 < max_width <= display_width(suffix)`, fit the combined message and suffix with `text.fit` to at most `max_width` display cells. When `max_width > display_width(suffix)`, reserve the suffix's full display width, fit the message with `text.fit` in the remaining space, and append the suffix.
    - Measure display cells using runtime `strdisplaywidth()`. When `opts.escape_statusline == true`, escape literal `%` -> `%%` once after width fitting.
  - `devon.status_items() -> DevonStatusItem[]`:
    - Returns a fresh MRU-ordered array of cloned `DevonStatusItem` tables (`{}` when idle).

## 3. `lua/devon/health.lua` (`:checkhealth devon`)

- Implements standard Neovim `M.check()` using `vim.health` (`start`, `ok`, `info`, `warn`, `error`) without mutating global options, creating highlight groups, or registering autocmds:
  1. **Runtime & Floor**: verifies `vim.fn.has("nvim-0.11.0") == 1` (`ok` for `0.11.x`/`0.12.x`, `error` for `< 0.11.0`).
  2. **Kernel Hygiene**: confirms zero third-party runtime dependencies and checks that no top-level `plugin/` directory exists inside Devon's runtime path root (`error` if detected, `ok` otherwise).
  3. **Global UI & Terminal Isolation**: reports read-only `'winborder'`, `'mouse'`, `'clipboard'`, `'termguicolors'`, `'ambiwidth'`, and `#vim.fn.getcellwidths()`.
  4. **API Level, Feature Tiers & Host Setup**: reports `api_level = 1`, sorted `features.stable` (14 keys) and `features.experimental` (2 keys), and active `setup()` summary (whether `setup()` ran, configured border/help_key/icons preset/sinks).
  5. **Theme & Icon Diagnostics**: reads highlight diagnostics from `theme.diagnostics()` and runs **live read-only icon inspection** (`theme.inspect_icons()`) against current `vim.o.ambiwidth` and `vim.fn.getcellwidths()` on every `:checkhealth devon` invocation (catching runtime `ambiwidth` or `setcellwidths()` changes without stale warnings or side effects), reporting actionable `vim.health.warn` entries for:
     - `missing_cterm` (explicit RGB highlight without `ctermfg`/`ctermbg`)
     - `unknown_token` (unknown key in `setup({ highlights = ... })`)
     - `invalid_highlight` (invalid highlight spec or `nvim_set_hl` failure)
     - `highlight_callback` (throwing or non-table `DevonThemeCtx` function)
     - `unicode_width_fallback` (`"unicode"` glyph widened under `ambiwidth=double` -> ASCII fallback)
     - `nerd_width_advisory` (`"nerd"` under `ambiwidth=double` without `vim.fn.setcellwidths()`)

## 4. Vimdoc Reference (`doc/devon.txt`, `:help devon`)

- Standard Neovim help formatting (`<= 78` col prose, valid `*tag*` targets, modeline `vim:tw=78:ts=8:ft=help:norl:`).
- Required sections & tags:
  - `*devon.txt*`, `*devon*` (overview, `api_level = 1`, zero dependencies, no `plugin/`)
  - `*devon-setup*` (host vs. standalone integration, `setup()` merge semantics, `progress_sink(item: DevonStatusItem)`)
  - `*devon-style*`, `*devon-highlights*`, `*devon-icons*` (`DevonStyle`, `DevonSize`, 21 `Devon*` tokens, 3 highlight forms, 14-slot `"ascii"`/`"unicode"`/`"nerd"` catalog)
  - `*devon-layout*`, `*devon-widgets*` (`table`, `tree`, `log`, `prompt`, `confirm` with `v0.2.0`-deferred `mark_stale?` noted), `*devon-status*`, `*devon-health*`
  - In `*devon-widgets*`, document the [modal handle events](layer2-widgets.md#modal-handle-events) and how to use `confirm` with externally filtered tables. `cancel_on` and `bind` cancel independently and deliver `done(false)` once. For cancellation on backend deletion, pass only a backend-driven `cancel_on` token and omit `bind`, so filtering a row out of `:render()` leaves confirmation open.
  - `*devon-recipes*` with **all 4 mandatory recipes**:
    1. `vim.g.have_nerd_font` wiring (`icons = vim.g.have_nerd_font and "nerd" or "unicode"`)
    2. File-icon `DevonFragment[]` composition (composing external icon packs in `format_node` / `cells` / `DevonTitle`)
    3. Color `blend()` helper recipe (keeping color blending in user/host config outside Devon's kernel)
    4. Dedicated tabpage workspaces via `:tabnew` + `devon.layout.new({ mode = "split", ... })`
- **Repository hygiene**: `doc/tags` MUST NEVER be generated inside the working tree or committed (blocked by `.githooks/pre-commit`).
