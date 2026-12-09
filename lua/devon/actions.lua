local buf = require("devon.buf")
local render = require("devon.render")
local style = require("devon.style")
local text = require("devon.text")
local theme = require("devon.theme")
local win = require("devon.win")

local api = vim.api
local M = {}

---@class DevonActionBindingSpec: DevonActionSpec
---@field fn? fun(ctx: DevonActionCtx)
---@field run? fun(ctx: DevonActionCtx)
---@field hidden? boolean

---@class DevonActionHelpOpts: DevonStyle
---@field setup_opts? table
---@field client? string
---@field owner_win? integer
---@field owner_zindex? integer
---@field avail_width? integer
---@field avail_height? integer

---@class DevonActionAttachOpts: DevonActionHelpOpts
---@field winid? integer
---@field source? DevonSelectionSource
---@field pane? string
---@field widget? DevonWidget
---@field layout? DevonLayout
---@field help_key? string | false
---@field role? string

---@class DevonActionEntry
---@field winid integer
---@field source? DevonSelectionSource
---@field pane? string
---@field widget? DevonWidget
---@field layout? DevonLayout
---@field specs DevonActionBindingSpec[]
---@field spec_by_slot table<ActionSlot, DevonActionBindingSpec>

---@class ActionSlot
---@field key string
---@field lhs string
---@field nowait boolean
---@field saved? table
---@field saved_primary? table
---@field alias? { key: string, saved?: table, primary?: table }
---@field dispatcher fun()
---@field subscribers table<integer, DevonActionEntry>

---@type table<integer, table<string, table<string, ActionSlot>>>
local slots = {}
local wipeouts = {}

-- Expand combined native modes so overlapping bindings share the same slots.
local combined_modes = { [""] = { "n", "x", "s", "o" }, v = { "x", "s" }, ["!"] = { "i", "c" } }
local mode_bits = { n = 1, x = 2, o = 4, c = 8, i = 16, l = 32, s = 64, t = 128 }

local function positive_integer(value)
  return type(value) == "number" and value > 0 and value % 1 == 0
end

local function literal_notation(key)
  return (key:gsub("[<\\\22]", { ["<"] = "<lt>", ["\\"] = "<Bslash>", ["\22"] = "<Char-22>" }))
end

local function expand_local_leader(key)
  if not key:lower():find("<localleader>", 1, true) then
    return key
  end
  -- Neovim supplies the literal leader bytes, including the default backslash.
  local leader = literal_notation(api.nvim_replace_termcodes("<LocalLeader>", true, true, true))
  -- A raw CTRL-V, or a backslash without 'cpoptions' B, quotes the following byte.
  local escapes = vim.o.cpoptions:find("B", 1, true) and "\22" or "\\\22"
  local pattern = "([" .. escapes .. "]*)(<%a+>)"
  local expanded = key:gsub(pattern, function(prefix, token)
    if #prefix % 2 == 0 and token:lower() == "<localleader>" then
      return prefix .. leader
    end
  end)
  return expanded
end

local function normalize_lhs(key)
  assert(type(key) == "string" and key ~= "" and not key:find("%z"), "invalid action key")
  local lower = key:lower()
  assert(not lower:find("<leader>", 1, true), "action keys cannot use <leader>")
  assert(not lower:find("<sid>", 1, true), "action keys cannot use a script-local <SID>")
  key = expand_local_leader(key)
  local lhs = api.nvim_replace_termcodes(key, true, true, true)
  assert(lhs ~= "" and #lhs <= 50, "invalid action key length")
  return lhs, key
end

local function key_notation(lhs)
  return (vim.fn.keytrans(lhs):gsub("\\", "<Bslash>"))
end

local function resolve_help_key(bufnr, opts)
  if opts.help_key ~= nil then
    return opts.help_key
  end
  local record = buf.record(bufnr)
  if
    opts.role == "code"
    or (record and record.mode == "borrowed_readonly" and vim.bo[bufnr].modifiable)
  then
    return false
  end
  local default = opts.setup_opts and opts.setup_opts.help_key
  if default ~= nil then
    return default
  end
  return "g?"
end

local function normalize_bindings(specs, help_key, show_help)
  local bindings, seen = {}, {}
  local function add(spec, mode, lhs, key)
    assert(
      lhs ~= "?" or (mode ~= "n" and mode ~= "x" and mode ~= "o"),
      "? is reserved for reverse search"
    )
    seen[mode] = seen[mode] or {}
    assert(not seen[mode][lhs], ("duplicate action for mode %q and key %q"):format(mode, spec.key))
    seen[mode][lhs] = true
    bindings[#bindings + 1] =
      { mode = mode, lhs = lhs, key = key, spec = spec, nowait = spec.nowait == true }
  end

  for _, spec in ipairs(specs) do
    assert(type(spec) == "table", "action spec must be a table")
    assert(spec.desc == nil or type(spec.desc) == "string", "action description must be a string")
    local run = spec.run or spec.fn
    assert(run == nil or type(run) == "function", "action callback must be a function")
    local lhs, key = normalize_lhs(spec.key)
    local modes = spec.mode
    if modes == nil or type(modes) == "string" then
      modes = { modes or "n" }
    end
    assert(vim.islist(modes) and #modes > 0, "action mode must be a string or a list of modes")
    for _, mode in ipairs(modes) do
      assert(mode_bits[mode] or combined_modes[mode], "invalid action mode")
      for _, native_mode in ipairs(combined_modes[mode] or { mode }) do
        add(spec, native_mode, lhs, key)
      end
    end
  end

  if help_key ~= false and help_key ~= "" then
    local lhs, key = normalize_lhs(help_key)
    if not (seen.n and seen.n[lhs]) then
      add({ key = help_key, desc = "Show action help", run = show_help }, "n", lhs, key)
    end
  end
  return bindings
end

local function dispatch(bufnr, slot)
  local winid = api.nvim_get_current_win()
  local entry = slot.subscribers[winid] or slot.subscribers[0]
  local spec = entry and entry.spec_by_slot[slot]
  local run = spec and (spec.run or spec.fn)
  if not run then
    return
  end

  local row = api.nvim_win_get_cursor(winid)[1]
  local count = vim.v.count
  local source, widget = entry.source, entry.widget
  if not source and widget and widget.selection_source then
    source = widget:selection_source()
  end
  run({
    id = source and source.id_at and source.id_at(row),
    item = source and source.item_at and source.item_at(row),
    count = count,
    pane = entry.pane,
    bufnr = bufnr,
    winid = winid,
    widget = widget,
    layout = entry.layout,
  })
end

local function local_mapping(key, mode)
  local mapping = vim.fn.maparg(key, mode, false, true)
  return mapping.buffer == 1 and mapping or nil
end

local function snapshot_mapping(key, mode)
  local saved = local_mapping(key, mode)
  if not saved or saved.lhsrawalt or not saved.lhsraw:find("[%c\128]") then
    return saved
  end

  -- maparg(<NL>) can return the simplified half of a native <C-j> mapping.
  -- Keep both dictionaries so detach can also restore either half independently.
  local primary
  for _, map in ipairs(vim.fn.maplist()) do
    if map.buffer == 1 and bit.band(map.mode_bits, mode_bits[mode]) ~= 0 then
      if map.lhsraw == saved.lhsraw then
        return saved
      end
      if map.lhsrawalt == saved.lhsraw then
        primary = map
      end
    end
  end
  return saved, primary
end

local function restore_key(bufnr, mode, key, saved, paired)
  if not saved then
    pcall(api.nvim_buf_del_keymap, bufnr, mode, key)
    return
  end
  -- mapset uses the textual lhs to remove the current mapping.
  local restored = vim.tbl_extend("force", saved, { lhs = key })
  if not paired then
    restored.lhsrawalt = nil
  end
  vim.fn.mapset(mode, false, restored)
end

local function restore_mapping(bufnr, mode, slot)
  if not api.nvim_buf_is_valid(bufnr) then
    return
  end
  api.nvim_buf_call(bufnr, function()
    local live = local_mapping(slot.key, mode)
    local owns_key = live and live.callback == slot.dispatcher
    local alias = slot.alias
    if alias then
      local live_alias = local_mapping(alias.key, mode)
      local owns_alias = live_alias and live_alias.callback == slot.dispatcher
      if owns_key then
        local paired = owns_alias
          and slot.saved
          and alias.primary
          and alias.primary.lhsraw == slot.saved.lhsraw
        restore_key(bufnr, mode, slot.key, slot.saved, paired)
        if paired then
          return
        end
      end
      if owns_alias then
        restore_key(bufnr, mode, alias.key, alias.saved)
      end
      return
    end
    if not owns_key then
      return
    end
    local primary = slot.saved_primary
    if primary then
      local key = key_notation(primary.lhsraw)
      if vim.deep_equal(local_mapping(key, mode), primary) then
        restore_key(bufnr, mode, slot.key)
        restore_key(bufnr, mode, key, primary, true)
        return
      end
    end
    restore_key(bufnr, mode, slot.key, slot.saved)
  end)
end

local function clear_slots(bufnr)
  local autocmd = wipeouts[bufnr]
  slots[bufnr], wipeouts[bufnr] = nil, nil
  pcall(api.nvim_del_autocmd, autocmd)
end

local function watch_wipeout(bufnr, buffer_slots)
  wipeouts[bufnr] = api.nvim_create_autocmd("BufWipeout", {
    buffer = bufnr,
    desc = "Clear Devon action slots",
    callback = function()
      local function verify()
        if slots[bufnr] ~= buffer_slots then
          return
        end
        if not api.nvim_buf_is_valid(bufnr) then
          clear_slots(bufnr)
          return
        end
        -- A later handler can run scheduled work before the wipeout finishes.
        if vim.fn.state("x") ~= "" then
          local check = vim.uv.new_check()
          if check then
            check:start(function()
              check:close()
              vim.schedule(verify)
            end)
          end
          return
        end
        for _, autocmd in ipairs(api.nvim_get_autocmds({ event = "BufWipeout", buffer = bufnr })) do
          if autocmd.id == wipeouts[bufnr] then
            return
          end
        end
        -- A veto can leave the buffer valid after removing its local autocmds.
        watch_wipeout(bufnr, buffer_slots)
      end
      vim.schedule(verify)
    end,
  })
end

local function key_fragments(spec)
  local fragments = { { text.normalize(spec.key), "DevonKey" } }
  if spec.desc and spec.desc ~= "" then
    fragments[2] = { " " .. text.normalize(spec.desc), "DevonMuted" }
  end
  return fragments
end

---@param specs DevonActionBindingSpec[]
---@param opts? { max?: integer, icons?: DevonIconsSpec }
---@return DevonFragment[]
function M.hints(specs, opts)
  opts = opts or {}
  local icons = theme.resolve_icons(opts.icons)
  local fragments, count = {}, 0
  for _, spec in ipairs(specs) do
    if opts.max and count >= opts.max then
      break
    end
    if spec.hidden ~= true and spec.visible ~= false and spec.desc and spec.desc ~= "" then
      if count > 0 then
        fragments[#fragments + 1] = { icons.hint_sep, "DevonDim" }
      end
      vim.list_extend(fragments, key_fragments(spec))
      count = count + 1
    end
  end
  return fragments
end

local function help_document(specs, width, icons)
  local entries = {}
  for _, spec in ipairs(specs) do
    if spec.hidden ~= true then
      entries[#entries + 1] = key_fragments(spec)
    end
  end
  if #entries == 0 then
    entries[1] = { { "No actions", "DevonMuted" } }
  end

  local gap = 3
  local columns = width >= 60 and #entries > 1 and 2 or 1
  local cell_width = math.floor((width - (columns - 1) * gap) / columns)
  local rows = math.ceil(#entries / columns)
  local fit_opts = { icons = icons, truncate_hl = "DevonDim" }
  local lines = {}
  for row = 1, rows do
    local fragments = text.fit(entries[row], cell_width, fit_opts)
    if entries[row + rows] then
      local used = text.display_width(text.compile(fragments).text)
      fragments[#fragments + 1] = string.rep(" ", cell_width + gap - used)
      vim.list_extend(fragments, text.fit(entries[row + rows], cell_width, fit_opts))
    end
    lines[row] = text.compile(fragments)
  end
  return { lines = lines }
end

local function open_help(specs, opts, transient)
  local window_opts = {
    role = "help",
    title = opts.title or "Actions",
    title_pos = opts.title_pos or "center",
    width = { max = 100 },
    height = opts.height,
    border = opts.border,
    padding = opts.padding,
    icons = opts.icons,
    highlights = opts.highlights,
    client = opts.client,
    zindex_base = opts.zindex_base,
    owner_win = opts.owner_win,
    owner_zindex = opts.owner_zindex,
    avail_width = opts.avail_width,
    avail_height = opts.avail_height,
    help_key = false,
    setup_opts = opts.setup_opts,
  }
  local geometry = style.popup_opts(window_opts, opts.setup_opts)
  if not geometry.fits then
    return nil
  end
  local width = style.resolve_size(opts.width, geometry.inner_width)
  window_opts.width.cells = width
  local padding = math.min(geometry.padding, math.floor((width - 1) / 2))
  local doc = help_document(specs, width - 2 * padding, theme.resolve_icons(opts.icons))
  local edges = style.border_edges(geometry.border)
  local winbar_rows = edges.top == 0 and edges.bottom == 0 and #window_opts.title > 0 and 1 or 0
  window_opts.height = math.min(#doc.lines + winbar_rows, geometry.inner_height)

  local help, writer
  if transient then
    window_opts.on_close = function()
      vim.schedule(function()
        if writer and not help:winid() then
          help:destroy()
        end
      end)
    end
  end
  help = win.new("float", window_opts)
  local bufnr = help:bufnr()
  local destroy = help.destroy
  function help:destroy()
    self:close()
    if writer then
      buf.detach(bufnr, writer)
      writer = nil
    end
    destroy(self)
  end

  local ok, winid = pcall(function()
    local ns = api.nvim_create_namespace("devon.actions.help")
    writer = buf.attach(bufnr, "owned_display", { ns = ns })
    render.apply(bufnr, ns, doc, { padding = padding, highlights = opts.highlights })
    for _, key in ipairs({ "q", "<Esc>" }) do
      vim.keymap.set("n", key, function()
        help:destroy()
      end, { buffer = bufnr, silent = true, desc = "Close action help" })
    end
    local opened = help:open()
    return opened and api.nvim_win_get_buf(opened) == bufnr and opened or nil
  end)
  if not ok or not winid then
    pcall(help.destroy, help)
    if not ok then
      error(winid, 0)
    end
    return nil
  end
  return help
end

---@param specs DevonActionBindingSpec[]
---@param opts? DevonActionHelpOpts
---@return DevonWin?
function M.open_help(specs, opts)
  return open_help(specs, opts or {}, false)
end

---@param bufnr integer
---@param specs DevonActionBindingSpec[]
---@param opts? DevonActionAttachOpts
---@return DevonActionsHandle
function M.attach(bufnr, specs, opts)
  if bufnr == 0 then
    bufnr = api.nvim_get_current_buf()
  end
  assert(positive_integer(bufnr) and api.nvim_buf_is_valid(bufnr), "invalid action buffer")
  assert(vim.islist(specs), "action specs must be a list")
  assert(opts == nil or type(opts) == "table", "action options must be a table")
  opts = opts or {}
  assert(
    opts.winid == nil or positive_integer(opts.winid),
    "action winid must be a positive integer"
  )
  local sub_key = opts.winid or 0
  local help_opts = vim.tbl_extend("force", {}, opts)
  local bindings = normalize_bindings(specs, resolve_help_key(bufnr, opts), function()
    open_help(specs, help_opts, true)
  end)
  local buffer_slots = slots[bufnr] or {}
  for _, binding in ipairs(bindings) do
    local mode_slots = buffer_slots[binding.mode]
    local slot = mode_slots and mode_slots[binding.lhs]
    if slot then
      assert(not slot.subscribers[sub_key], "duplicate action subscriber for " .. binding.spec.key)
      assert(slot.nowait == binding.nowait, "conflicting nowait for action " .. binding.spec.key)
      binding.slot = slot
    end
  end

  local entry = {
    winid = sub_key,
    source = opts.source,
    pane = opts.pane,
    widget = opts.widget,
    layout = opts.layout,
    specs = specs,
    spec_by_slot = {},
  }
  local installed = {}
  local ok, err = pcall(function()
    for _, binding in ipairs(bindings) do
      if not binding.slot then
        local key, mode = binding.key, binding.mode
        local slot = {
          key = key,
          lhs = binding.lhs,
          nowait = binding.nowait,
          subscribers = {},
        }
        slot.dispatcher = function()
          dispatch(bufnr, slot)
        end
        binding.slot = slot
        installed[#installed + 1] = binding
        api.nvim_buf_call(bufnr, function()
          slot.saved, slot.saved_primary = snapshot_mapping(key, mode)
          local alias
          if slot.lhs:find("[%c\128]") then
            local lhs = slot.lhs
            local alias_key = lhs:find("\128", 1, true) and key_notation(lhs)
              or literal_notation(lhs)
            local saved, primary = snapshot_mapping(alias_key, mode)
            alias = { key = alias_key, saved = saved, primary = primary }
          end
          -- Keep control-key notation so Neovim creates its native aliases.
          vim.keymap.set(mode, key, slot.dispatcher, {
            buffer = bufnr,
            silent = true,
            nowait = slot.nowait,
            desc = binding.spec.desc,
          })
          if alias and vim.fn.maparg(key, mode, false, true).lhsrawalt then
            slot.alias = alias
          end
        end)
      end
    end
    if #bindings > 0 and not slots[bufnr] then
      watch_wipeout(bufnr, buffer_slots)
      slots[bufnr] = buffer_slots
    end
  end)
  if not ok then
    for i = #installed, 1, -1 do
      local binding = installed[i]
      pcall(restore_mapping, bufnr, binding.mode, binding.slot)
    end
    error(err, 0)
  end

  for _, binding in ipairs(bindings) do
    local slot, mode = binding.slot, binding.mode
    buffer_slots[mode] = buffer_slots[mode] or {}
    buffer_slots[mode][binding.lhs] = slot
    slot.subscribers[entry.winid] = entry
    entry.spec_by_slot[slot] = binding.spec
  end

  return {
    detach = function()
      if slots[bufnr] ~= buffer_slots then
        return
      end
      for _, binding in ipairs(bindings) do
        local slot, mode = binding.slot, binding.mode
        if slot.subscribers[sub_key] == entry then
          if next(slot.subscribers) == sub_key and next(slot.subscribers, sub_key) == nil then
            restore_mapping(bufnr, mode, slot)
            buffer_slots[mode][binding.lhs] = nil
            if next(buffer_slots[mode]) == nil then
              buffer_slots[mode] = nil
            end
          end
          slot.subscribers[sub_key] = nil
          entry.spec_by_slot[slot] = nil
        end
      end
      if next(buffer_slots) == nil then
        clear_slots(bufnr)
      end
    end,
    open_help = function()
      return M.open_help(entry.specs, help_opts)
    end,
  }
end

return M
