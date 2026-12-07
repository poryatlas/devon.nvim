# Contract: Layer 0 Core (`theme`, `style`, `text`, `render`, `buf`, `guard`)

**Feature**: `001-v0-substrate-spike` | **Target**: `api_level = 0`

## `lua/devon/theme.lua`

- `theme.CANONICAL_TOKENS`: ordered array of the 21 canonical `Devon*` highlight names (`DevonNormal`, `DevonBorder`, `DevonBorderActive`, `DevonTitle`, `DevonTitleActive`, `DevonFooter`, `DevonCursorLine`, `DevonHeader`, `DevonAccent`, `DevonKey`, `DevonDim`, `DevonMatch`, `DevonOk`, `DevonWarn`, `DevonError`, `DevonInfo`, `DevonMuted`, `DevonStale`, `DevonUnknown`, `DevonEstimated`, `DevonMark`).
- `theme.ensure_highlights()` — lazily registers missing canonical tokens with `default = true` and installs the single `DevonTheme` `ColorScheme` augroup (idempotent).
- `theme.apply_setup(opts)` — applies `opts.highlights` (link string / attr table / `fun(ctx: DevonThemeCtx): table`) and `opts.icons` (`DevonIconsSpec`); updates `"devon_default"`/`"host_override"` tokens without clobbering `"user_preexisting"` tokens; records diagnostics for missing `cterm*` on explicit RGB, unknown token keys, throwing theme callbacks, and `ambiwidth=double` fallbacks/advisories.
- `theme.resolve_hl(hl, instance_remap?) -> DevonHl` — resolves per-instance `DevonStyle.highlights` token-name remapping without mutating global highlight groups.
- `theme.resolve_icons(spec?) -> table<string, string>` — resolves `"ascii"` (default), `"unicode"`, or `"nerd"` + partial overrides using runtime `strdisplaywidth()` + uniform group padding + `ambiwidth=double` policy.
- `theme.diagnostics() -> table[]` — pure read of recorded theme/icon diagnostics (used by tests in `v0.0.x` and `:checkhealth devon` in `v0.1.0`).

## `lua/devon/style.lua`

- `style.resolve_border(opts, setup_opts, is_structural?) -> string | table` — strictly returns `"none"` for structural floats; otherwise `opts.border > setup_opts.border > non-empty vim.o.winborder > "rounded"` without mutating `vim.o.winborder`.
- `style.border_edges(border) -> { top, right, bottom, left }` — computes exact occupied cells including asymmetric 8-part custom borders.
- `style.resolve_size(size, avail, role_default?) -> integer` — clamps `number | "auto" | { ratio?, cells?, min?, max? }` cleanly so tiny terminals clamp `min` down to `avail`.
- `style.resolve_zindex(role, opts, setup_opts, owner_zindex?) -> integer` — computes local `zindex < 100` (`layout=50 < prompt=60 < composer=65 < confirm/select=70 < help=80`), honoring `zindex_base` and relative elevation above elevated owner floats.
- `style.popup_opts(opts, setup_opts) -> { config, fits, degraded_border, inner_width, inner_height, role, padding, win_opts }` — pure geometry & option resolution respecting `role = "code"` / `win_opts = "inherit"`.
- `style.split_opts(opts, setup_opts) -> { position, width, height, role, padding, win_opts }` — excludes float-only keys (`border`, `title`, `footer`).

## `lua/devon/text.lua` (Strictly Pure — Zero Side Effects)

- `text.normalize(str, opts?) -> string` — sanitizes CR/LF, control bytes (`0x00–0x1F`, `0x7F`), and table tabs deterministically before width measurement.
- `text.display_width(str) -> integer` — wraps runtime `vim.fn.strdisplaywidth` cleanly.
- `text.compile(fragments, opts?) -> DevonLine` — compiles `DevonFragment[]` into `{ text, spans }` with 0-based UTF-8 byte ranges `[start_byte, end_byte)` and array `DevonHl` support. Zero highlight/augroup side effects.
- `text.fit(fragments, width, opts?) -> DevonFragment[]` — truncates fragments to fit `width` display cells reserving `icons.truncate` (default ASCII `>`), safely handling `width <= 0` or `width == 1`. Zero side effects.

## `lua/devon/render.lua`

- `render.apply(bufnr, ns, doc, opts?) -> { writes: integer, selection: DevonSelectionSource }` — calls `theme.ensure_highlights()`, validates unique `DevonLine.id`s before mutation, applies horizontal `padding` (leading spaces only, zero trailing spaces), performs incremental diff patching (`writes == 0` on no-op; `nvim_buf_set_text` on same-line-count edits preserving unrelated marks/folds), writes extmarks with resolved per-instance highlight remaps, and returns a `DevonSelectionSource`.
- `render.allocate_columns(columns, rows_or_widths, avail_width, opts?) -> { visible, hidden_count, widths }` — pure O(columns) allocator implementing `min_width`, `priority`, `flex`, `width`/`max_width` capping, and lowest-priority drop (`+N cols`).
- `render.clear(bufnr, ns)` — clears Devon extmarks and cache for `(bufnr, ns)`.

## `lua/devon/buf.lua`

- `buf.create_scratch(opts?) -> integer` — creates named `devon://<role>#<n>` scratch buffer (`buftype = "nofile"`, `bufhidden = "hide"`, `swapfile = false`), sets `b:devon_role`/`b:devon_client`, optional `filetype`, locks `modifiable = false` for `owned_display`.
- `buf.attach(bufnr, mode, opts?) -> table` — registers 3-way ownership (`owned_display`/`owned_editable`, `lent_display`, `borrowed_readonly`), enforces single text renderer vs. multi-namespace decoration isolation, never mutates `borrowed_readonly` buffer options/text.
- `buf.detach(bufnr, token)` / `buf.destroy(bufnr)` — cleans up only owned resources; deletes buffer ONLY for `owned_*` modes; locks `owned_editable` to `modifiable = false` on close.
- `buf.yank(text, opts?)` — writes raw text to `"` by default (never mutating `vim.o.clipboard` or reading `+`/`*`), or directly to `opts.register` when explicitly requested.

## `lua/devon/guard.lua`

- `guard.new() -> DevonGuard` — provides `:next(scope?) -> integer`, `:is_current(token, scope?) -> boolean`, `:cancel(scope?)`.
- `guard.token() -> DevonCancelToken` — provides `:cancel()`, `:is_cancelled() -> boolean`, `:on_cancel(fn) -> unsubscribe`.
- `guard.schedule(fn)` — executes immediately on the main loop when safe or defers via `vim.schedule` when `vim.in_fast_event()` is true.
- `guard.coalesce(fn) -> { trigger: fun(), cancel: fun(), flush: fun() }` — coalesces repeated calls to at most one execution per event-loop tick.
