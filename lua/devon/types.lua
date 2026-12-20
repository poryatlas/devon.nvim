---@meta

-- API level 2 on Neovim >= 0.12.0. This revision targets 0.12.x and 0.13.x.
-- Fixed samples: 0.12.0, 0.12.7 and 0.13.0. See the delivery record for results.
-- On 0.11, upgrade Neovim or pin the accepted stage A commit in the README.

---@alias DevonHl string | string[]
---@alias DevonFragment string | { [1]: string, [2]?: DevonHl, id?: string, action?: string }
---@alias DevonTitle string | DevonFragment[]
---@alias DevonPos "left" | "center" | "right"
---@alias DevonSize number | "auto" | { ratio?: number, cells?: integer, min?: integer, max?: integer }
---@alias DevonHlSpec string | vim.api.keyset.highlight -- string = link
---@alias DevonHighlights table<string, DevonHlSpec> | fun(ctx: DevonThemeCtx): table<string, DevonHlSpec>
---@alias DevonIconsSpec "ascii" | "unicode" | "nerd" | (table<string, string> & { preset?: "ascii" | "unicode" | "nerd" })
---@alias DevonCellSpec string | { text: string, hl?: DevonHl, align?: "left" | "right", match?: integer[] }
---@alias DevonStateKind "ready" | "loading" | "empty" | "error"
---@alias DevonAttachmentMode "owned_display" | "owned_editable" | "lent_display" | "borrowed_readonly"
---@alias DevonPaneRef { layout: DevonLayout, pane: string }
---@alias DevonAnchor integer | DevonPaneRef
---@alias DevonProgressSink fun(item: DevonStatusItem)
---@alias DevonProgressReceiver DevonProgressSink | "native" | false

---@class DevonSetupOpts
---@field border? string | table
---@field help_key? string | false
---@field zindex_base? integer
---@field icons? DevonIconsSpec
---@field highlights? DevonHighlights
---@field notify_sink? fun(text: string, level?: integer, opts?: table)
---@field progress_sink? DevonProgressReceiver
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
---@field meta? table       -- Optional column/region metadata for ctx.col_id

---@class DevonDoc
---@field lines DevonLine[]

---@class DevonSelectionSource
---@field id_at fun(row: integer): string | nil
---@field item_at? fun(row: integer): any
---@field col_at? fun(row: integer, byte_col: integer): string | nil
---@field ids_in_range? fun(l1: integer, l2: integer): string[] -- 1-based inclusive
---@field marked_ids? fun(): string[]

---@class DevonSelectionSnapshot
---@field id string
---@field item any
---@field binding table
---@field content integer
---@field selection integer
---@field generation integer
---@field winid? integer
---@field bufnr integer

---@class DevonObservedSource: DevonSelectionSource
---@field snapshot fun(winid?: integer, prior?: DevonSelectionSnapshot): DevonSelectionSnapshot?
---@field observe fun(fn: fun(event: "invalidate"|"read"|"destroy")): fun()

---@class DevonAttachmentContext
---@field pane string
---@field bufnr integer
---@field winid? integer          -- nil while pane is hidden
---@field generation integer
---@field attachment? DevonAttachmentMode
---@field role? string
---@field _set_right_chrome? fun(fragments: DevonFragment[] | nil)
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

-- Unknown events raise. Unsubscribe is idempotent, including during delivery.
-- After teardown, the outcome event precedes close and the caller's done callback.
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
---@field update fun(self: DevonConfirmHandle, patch: DevonConfirmUpdatePatch, token?: integer)
---@field mark_stale fun(self: DevonConfirmHandle, reason?: string): integer?
---@field approved fun(self: DevonConfirmHandle): DevonReview?

---@class DevonPromptAPI
---@overload fun(opts: DevonPromptOpts, done: fun(value: string | nil)): DevonHandle
---@field open fun(opts: DevonPromptOpts, done: fun(value: string | nil)): DevonHandle

---@class DevonConfirmAPI
---@overload fun(opts: DevonConfirmOpts, done: fun(confirmed: boolean)): DevonConfirmHandle
---@field open fun(opts: DevonConfirmOpts, done: fun(confirmed: boolean)): DevonConfirmHandle

---@class DevonPromptUpdatePatch
---@field title? DevonTitle
---@field prompt? string

---@class DevonConfirmUpdatePatch
---@field preview? DevonReviewPreview -- Refresh reply only
---@field enabled? boolean
---@field reason? string
---@field title? DevonTitle
---@field message? string | DevonFragment[]
---@field confirm_label? string
---@field cancel_label? string

---@class DevonCursorCtx
---@field winid integer
---@field bufnr integer
---@field item? any

---@class DevonDisplayOpts
---@field bufnr? integer
---@field attachment? "owned_display" | "lent_display"
---@field client? string
---@field icons? DevonIconsSpec
---@field highlights? table<string, string>
---@field padding? integer

---@class DevonTableOpts: DevonDisplayOpts
---@field columns DevonColumnSpec[]
---@field show_header? boolean
---@field on_cursor? fun(id: string | nil, ctx: DevonCursorCtx)

---@class DevonTreeOpts: DevonDisplayOpts
---@field columns? DevonColumnSpec[]
---@field on_expand? fun(id: string, done: fun(children: DevonTreeNode[]?, err?: any))
---@field indent? integer
---@field on_cursor? fun(id: string | nil, ctx: DevonCursorCtx)
---@field format_node? fun(node: DevonTreeNode, ctx: {depth: integer, expanded: boolean, marked: boolean, width: integer, icons: table<string, string>}): string | DevonFragment[]

---@class DevonLogOpts: DevonDisplayOpts
---@field max_lines? integer
---@field max_queue_bytes? integer
---@field max_partial_bytes? integer
---@field flush_ms? integer
---@field follow? boolean

---@class DevonDisplayWidget: DevonWidget
---@field mount fun(self: DevonDisplayWidget, target: DevonPane | integer)
---@field set_state fun(self: DevonDisplayWidget, kind: DevonStateKind, msg?: string | DevonFragment[])

---@class DevonRowWidget: DevonDisplayWidget
---@field current_id fun(self: DevonRowWidget, winid?: integer): string | nil
---@field select_by_id fun(self: DevonRowWidget, id: string, winid?: integer): boolean
---@field selection_source fun(self: DevonRowWidget): DevonObservedSource
---@field on fun(self: DevonRowWidget, event: "cursor", fn: fun(id: string | nil, ctx: DevonCursorCtx)): fun()
---@field batch fun(self: DevonRowWidget, work: fun())

---@class DevonTable: DevonRowWidget
---@field render fun(self: DevonTable, rows: DevonRowSpec[])
---@field get fun(self: DevonTable, id: string): DevonRowSpec | nil
---@field update_cell fun(self: DevonTable, id: string, col_id: string, cell: DevonCellSpec)

---@class DevonTree: DevonRowWidget
---@field update_node fun(self: DevonTree, id: string, patch: DevonTreeNodePatch)
---@field render fun(self: DevonTree, nodes: DevonTreeNode[])
---@field get fun(self: DevonTree, id: string): DevonTreeNode | nil
---@field toggle fun(self: DevonTree, id?: string)
---@field expand fun(self: DevonTree, id?: string)
---@field collapse fun(self: DevonTree, id?: string)

---@class DevonResumeResult
---@field unread integer
---@field truncated boolean

---@class DevonLog: DevonDisplayWidget
---@field pause fun(self: DevonLog)
---@field resume fun(self: DevonLog): DevonResumeResult
---@field append fun(self: DevonLog, chunks: string | string[])
---@field clear fun(self: DevonLog)
---@field set_follow fun(self: DevonLog, enabled: boolean)
---@field bufnr fun(self: DevonLog): integer

---@class DevonColumnSpec
---@field id string
---@field title string
---@field width? integer          -- Fixed display cells; auto-sized up to max_width when omitted
---@field max_width? integer      -- Upper bound for auto-sized display width
---@field min_width? integer      -- Default min(4, title width); numeric right-aligned columns typically 5–7
---@field priority? integer       -- Higher survives longer. The first table column and the tree label are required.
---@field flex? number            -- Share of leftover width; default 0 (primary label column: 1)
---@field align? "left" | "right" -- Defaults to "left" in tables and "right" for tree telemetry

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
---@field has_children? boolean   -- Lazy branch when children is absent
---@field load_key? string        -- Changing this key invalidates loaded descendants
---@field expanded? boolean       -- Initial expansion state on first appearance (default false)
---@field columns? table<string, DevonCellSpec> -- Real text cells by declared column ID
---@field hl? DevonHl
---@field data? any               -- Opaque caller payload exposed via ctx.item / widget:get(id)

---@class DevonTreeNodePatch
---@field label? string
---@field columns? table<string, DevonCellSpec>
---@field hl? DevonHl
---@field data? any

---@class DevonActionCtx
---@field id? string
---@field ids? string[]
---@field item? any
---@field col_id? string
---@field count integer           -- vim.v.count
---@field pane? string
---@field bufnr integer
---@field winid integer
---@field widget? DevonWidget
---@field layout? DevonLayout

---@class DevonActionSpec
---@field key string              -- No <leader>, <SID> or reverse-search prefix in n/x/o
---@field mode? string | string[] -- Default "n"; batch actions may declare "x"
---@field desc string
---@field fn fun(ctx: DevonActionCtx)
---@field nowait? boolean         -- Default false (prevents shadowing multi-key maps like gg / g?)
---@field visible? boolean        -- Show in compact chrome footer/winbar (default true)

---@class DevonActionsHandle
---@field detach fun(self: DevonActionsHandle)
---@field open_help fun(self: DevonActionsHandle): DevonWin | nil -- Returns the open help window or nil if it does not fit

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
---@field filetype? string        -- Applied to newly created scratch buffers only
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
---@field filetype? string        -- Applied to newly created scratch buffers only
---@field widget? DevonWidget     -- Optional widget auto-mounted into this pane
---@field actions? DevonActionSpec[]
---@field help_key? string | false -- Display defaults to g?, code requires an explicit key

---@class DevonLayout
---@field open fun(self: DevonLayout): boolean
---@field close fun(self: DevonLayout)
---@field destroy fun(self: DevonLayout)
---@field is_open fun(self: DevonLayout): boolean
---@field pane fun(self: DevonLayout, name: string): DevonPane | nil
---@field winid fun(self: DevonLayout, name: string): integer | nil
---@field focus fun(self: DevonLayout, name: string): boolean
---@field orientation fun(self: DevonLayout): "horizontal" | "vertical" | "single"
---@field switch_pane fun(self: DevonLayout, name: string): boolean
---@field cycle_pane fun(self: DevonLayout, step?: integer): boolean
---@field toggle_zoom fun(self: DevonLayout, name?: string): boolean
---@field on fun(self: DevonLayout, event: string, fn: fun(...)): fun()

---@class DevonLayoutBox
---@field direction "horizontal" | "vertical"
---@field children (DevonLayoutBox | DevonPaneSpec)[]

---@class DevonLayoutSpec: DevonStyle
---@field mode? "float" | "split" -- Defaults to "float". Dedicated tabpage uses documented :tabnew + split recipe
---@field position? "left" | "right" | "above" | "below"
---@field client? string          -- Client namespace for close_all({ client = ... })
---@field panes? DevonPaneSpec[]  -- Flat layout, mutually exclusive with root
---@field root? DevonLayoutBox
---@field orientation? "auto" | "horizontal" | "vertical" | "single" -- Default "auto"
---@field breakpoints? { horizontal?: { cols?: integer, lines?: integer }, vertical?: { cols?: integer, lines?: integer } }
---@field hysteresis? integer     -- Default 4 cells (prevents drag-resize thrashing)
---@field close_keys? string[] | false -- Display defaults to { "q" }, code to none. Disable with false or {}.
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

---@class DevonFollowContext
---@field item any
---@field winid? integer
---@field bufnr integer
---@field token integer

---@alias DevonPreviewRenderer fun(id: string, ctx: DevonFollowContext, done: fun(spec: DevonPreviewSpec?, err?: any)): DevonPreviewSpec?

---@class DevonFollowOpts
---@field debounce_ms? integer
---@field scroll_keys? boolean

---@class DevonPreviewController
---@field scroll fun(self: DevonPreviewController, delta: integer)
---@field destroy fun(self: DevonPreviewController)

---@class DevonPreviewSpec
---@field lines? string[]
---@field doc? DevonDoc
---@field bufnr? integer          -- Borrowed read-only display; never mutates modifiable/filetype
---@field filetype? string        -- Applied only to Devon-owned scratch preview buffers

---@class DevonReview
---@field id string
---@field name string
---@field version string

---@class DevonReviewPreview: DevonPreviewSpec
---@field review DevonReview
---@field changedtick? integer -- Required for borrowed files

---@class DevonConfirmOpts: DevonStyle
---@field title DevonTitle
---@field message? string | DevonFragment[]
---@field confirm_label? string
---@field cancel_label? string
---@field anchor? DevonAnchor
---@field owner? DevonPaneRef     -- Alias for anchor
---@field owner_win? integer      -- Alias for anchor
---@field cancel_on? DevonCancelToken
---@field bind? { widget: table, id: string, cancel_on_hidden?: boolean } -- Track each loss synchronously, even before paint
---@field preview? DevonReviewPreview
---@field arm_delay_ms? integer
---@field on_regenerate? fun(handle: DevonConfirmHandle, token: integer)
---@field enabled? boolean
---@field reason? string
---@field client? string

---@class DevonNotifyOpts
---@field key? string            -- Process-wide progress key, include a client prefix
---@field done? boolean
---@field status? "running" | "success" | "failed" | "cancel"
---@field percent? integer       -- nil unknown, 0..100 does not determine completion
---@field title? string
---@field source? string
---@field clear_after_ms? integer

---@class DevonStatusOpts
---@field max_width? integer
---@field escape_statusline? boolean

---@class DevonStatusItem
---@field key string
---@field text string
---@field level integer
---@field done boolean
---@field updated_at integer      -- Publication time in monotonic integer milliseconds
---@field status? "running" | "success" | "failed" | "cancel" -- Neovim 0.12-aligned
---@field percent? integer        -- 0..100 when determinate
---@field title? string
---@field source? string

---@class DevonKvOpts
---@field width? integer
---@field indent? integer

---@class DevonKvItem
---@field label string
---@field value string | DevonFragment[]
---@field badge? { text: string, hl?: DevonHl } -- Dual-encoded badge, e.g., { text = "[stale]", hl = "DevonStale" }

---@class DevonSelectItem
---@field id string
---@field label string | DevonFragment[]
---@field desc? string
---@field disabled? boolean

return {}
