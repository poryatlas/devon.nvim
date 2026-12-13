local M = {}

local zindex_offsets = { prompt = 10, composer = 15, confirm = 20, select = 20, help = 30 }

local popup_widths = {
  panel = { ratio = 0.85, min = 60, max = 180 },
  prompt = { ratio = 0.5, min = 30, max = 80 },
  confirm = { min = 40, max = 80 },
  select = { min = 30, max = 72 },
  help = { max = 100 },
}
local popup_heights = {
  panel = { ratio = 0.85, min = 16, max = 60 },
  prompt = 1,
  select = { ratio = 0.6 },
}
local split_width = { ratio = 0.3, min = 30, max = 60 }
local split_height = { ratio = 0.3 }

local ui_win_opts = {
  number = false,
  relativenumber = false,
  cursorline = false,
  cursorcolumn = false,
  signcolumn = "no",
  foldcolumn = "0",
  colorcolumn = "",
  statuscolumn = "",
  list = false,
  spell = false,
  wrap = false,
  winfixbuf = true,
}

function M._validate_fragments(name, value, optional)
  vim.validate(name, value, { "string", "table" }, optional)
  if type(value) ~= "table" then
    return
  end
  assert(vim.islist(value), name .. " must be a list of fragments")
  for _, fragment in ipairs(value) do
    if type(fragment) ~= "string" then
      assert(
        type(fragment) == "table" and type(fragment[1]) == "string",
        "invalid " .. name .. " fragment"
      )
      local hl = fragment[2]
      if type(hl) == "table" then
        assert(vim.islist(hl), "invalid " .. name .. " highlight list")
        for _, group in ipairs(hl) do
          vim.validate(name .. " highlight", group, "string")
        end
      else
        vim.validate(name .. " highlight", hl, "string", true)
      end
    end
  end
end

local function validate_size(name, size)
  if size == nil or size == "auto" then
    return
  end
  local function validate_number(value, whole)
    assert(
      type(value) == "number" and value >= 0 and value < math.huge and (not whole or value % 1 == 0),
      "invalid " .. name
    )
  end
  if type(size) == "table" then
    for _, key in ipairs({ "cells", "min", "max", "ratio" }) do
      if size[key] ~= nil then
        validate_number(size[key], key ~= "ratio")
      end
    end
  else
    validate_number(size, false)
  end
end

local function resolve_owner(value)
  local winid = value
  if type(value) == "table" then
    assert(
      type(value.layout) == "table" and type(value.layout.winid) == "function",
      "invalid modal owner layout"
    )
    vim.validate("owner pane", value.pane, "string")
    winid = value.layout:winid(value.pane)
  end
  if winid == 0 or value == nil then
    winid = vim.api.nvim_get_current_win()
  end
  assert(
    type(winid) == "number"
      and winid % 1 == 0
      and vim.api.nvim_win_is_valid(winid)
      and not vim.api.nvim_win_get_config(winid).hide,
    "modal owner must be an open, visible window"
  )
  return winid
end

function M._modal_window_opts(opts, role)
  M._validate_fragments("title", opts.title, role ~= "confirm")
  local pos = opts.title_pos
  assert(pos == nil or pos == "left" or pos == "center" or pos == "right", "invalid title_pos")
  validate_size("width", opts.width)
  validate_size("height", opts.height)
  for _, name in ipairs({ "padding", "zindex_base" }) do
    local value = opts[name]
    assert(
      value == nil
        or (type(value) == "number" and value % 1 == 0 and (name ~= "padding" or value >= 0)),
      "invalid " .. name
    )
  end
  vim.validate("border", opts.border, { "string", "table" }, true)
  vim.validate("icons", opts.icons, { "string", "table" }, true)
  vim.validate("highlights", opts.highlights, "table", true)
  vim.validate("client", opts.client, "string", true)
  vim.validate("setup_opts", opts.setup_opts, "table", true)
  local owner = opts.anchor
  if owner == nil then
    owner = opts.owner
  end
  if owner == nil then
    owner = opts.owner_win
  end
  return {
    role = role,
    title = opts.title,
    title_pos = pos or "center",
    border = opts.border,
    width = opts.width,
    height = opts.height,
    padding = opts.padding,
    icons = opts.icons,
    highlights = opts.highlights,
    zindex_base = opts.zindex_base,
    setup_opts = opts.setup_opts,
    owner_win = resolve_owner(owner),
    help_key = false,
  }
end

---@param opts? table
---@param setup_opts? table
---@param is_structural? boolean
---@return string | table
function M.resolve_border(opts, setup_opts, is_structural)
  if is_structural == true then
    return "none"
  end
  if opts and opts.border ~= nil then
    return opts.border
  end
  if setup_opts and setup_opts.border ~= nil then
    return setup_opts.border
  end
  local winborder = vim.o.winborder
  return type(winborder) == "string" and winborder ~= "" and winborder or "rounded"
end

-- Neovim 0.12 accepts a comma list in 'winborder'. Pass that list as an explicit API array.
local function native_border(border)
  if type(border) == "string" and border:find(",", 1, true) then
    local slots = vim.split((border:gsub("\\,", "\0")), ",", { plain = true })
    if #slots == 8 then
      for i, slot in ipairs(slots) do
        slots[i] = slot:gsub("%z", ",")
      end
      return slots
    end
  end
  return border
end

local function edge_cells(border, slot, is_side)
  local entry = border[(slot - 1) % #border + 1]
  local char = type(entry) == "table" and entry[1] or entry
  if char == "" then
    return 0
  end
  return is_side and math.max(1, vim.fn.strdisplaywidth(char)) or 1
end

---@param border string | table
---@return { top: integer, right: integer, bottom: integer, left: integer }
function M.border_edges(border)
  border = native_border(border)
  if type(border) == "table" and #border > 0 then
    return {
      top = edge_cells(border, 2, false),
      right = edge_cells(border, 4, true),
      bottom = edge_cells(border, 6, false),
      left = edge_cells(border, 8, true),
    }
  end
  if border == "shadow" then
    return { top = 0, right = 1, bottom = 1, left = 0 }
  end
  local cells = type(border) == "string" and border ~= "none" and border ~= "" and 1 or 0
  return { top = cells, right = cells, bottom = cells, left = cells }
end

---@param size? DevonSize
---@param avail? number
---@param role_default? DevonSize
---@return integer
function M.resolve_size(size, avail, role_default)
  avail = math.max(0, math.floor(avail or 0))
  if avail == 0 then
    return 0
  end
  if size == nil or size == "auto" then
    size, role_default = role_default, nil
  end

  local cells = avail
  if type(size) == "number" then
    cells = size
  elseif type(size) == "table" then
    if size.cells ~= nil then
      cells = size.cells
    elseif size.ratio ~= nil then
      cells = math.floor(avail * size.ratio)
    else
      cells = M.resolve_size(role_default, avail)
    end
    if size.max ~= nil then
      cells = math.min(cells, size.max)
    end
    if size.min ~= nil then
      cells = math.max(cells, math.min(size.min, avail))
    end
  end
  return math.max(1, math.min(avail, math.floor(cells)))
end

---@param role? string
---@param opts? table
---@param setup_opts? table
---@param owner_zindex? integer
---@return integer
function M.resolve_zindex(role, opts, setup_opts, owner_zindex)
  local base = (opts and opts.zindex_base) or (setup_opts and setup_opts.zindex_base) or 50
  local zindex = base + (zindex_offsets[role] or 0)
  if owner_zindex ~= nil then
    zindex = math.max(zindex, owner_zindex + 1)
  end
  return math.max(1, math.min(99, math.floor(zindex)))
end

local function resolve_win_opts(role, overrides)
  if overrides == "inherit" or (role == "code" and overrides == nil) then
    return "inherit"
  end
  local win_opts = vim.tbl_extend("force", role == "code" and {} or ui_win_opts, overrides or {})
  win_opts.winblend = nil
  if role == "code" then
    win_opts.winfixbuf = nil
  end
  return win_opts
end

local function target_window(opts)
  local win = opts.win or opts.owner_win or opts.anchor or opts.owner
  if type(win) == "number" then
    return win
  end
end

-- The API command wrappers consume their arguments before running Lua.
-- Check the bottom ordinary frame, including its winbar and status row,
-- before trusting the foreground option in an otherwise opaque call.
function M._mismatched_height()
  local frame = vim.fn.winlayout()
  local status = vim.o.laststatus
  local rows = (status >= 2 or (status == 1 and frame[1] ~= "leaf")) and 1 or 0
  while frame[1] ~= "leaf" do
    frame = frame[2][#frame[2]]
  end
  local bottom = vim.api.nvim_win_get_position(frame[2])[1] + vim.api.nvim_win_get_height(frame[2])
  return bottom + rows + vim.o.cmdheight ~= vim.o.lines
end

local function is_borrowed_call(frame, level, thread, watch_commands)
  if frame.func == vim.call then
    -- vim.fn.win_execute and vim.fn.call tail-call vim.call.
    local _, name
    if thread then
      _, name = debug.getlocal(thread, level, 1)
      if name == "call" then
        _, name = debug.getlocal(thread, level, 2)
      end
    else
      _, name = debug.getlocal(level + 1, 1)
      if name == "call" then
        _, name = debug.getlocal(level + 1, 2)
      end
    end
    return name == "win_execute"
  end
  local api = vim.api
  if
    frame.func == api.nvim_call_function
    or frame.func == api.nvim_exec2
    or frame.func == api.nvim_command
    or frame.func == api.nvim_cmd
    or frame.func == api.nvim_eval
  then
    return watch_commands or M._mismatched_height()
  end
  return frame.func == vim.api.nvim_win_call
end

-- win_call runs its callback on the main Lua thread. A suspended caller
-- can be reached through a chain of resume arguments or wrap upvalues.
-- Only follow active C frames, never arbitrary suspended host coroutines.
local function borrowed_caller(level, frame, watch_commands)
  local thread
  while frame and frame.what == "C" do
    local _, next_thread
    if frame.func == coroutine.resume then
      if thread then
        _, next_thread = debug.getlocal(thread, 0, 1)
      else
        _, next_thread = debug.getlocal(level + 1, 1)
      end
    else
      _, next_thread = debug.getupvalue(frame.func, 1)
    end
    if type(next_thread) ~= "thread" or coroutine.status(next_thread) ~= "normal" then
      return
    end
    thread = next_thread
    frame = debug.getinfo(thread, 0, "Sf")
    if frame and is_borrowed_call(frame, 0, thread, watch_commands) then
      return thread
    end
  end
end

-- With multiple tabs, 0.12 cannot distinguish a same-tab win_call from a
-- borrowed context. Even a correctly configured float can be clamped to
-- the foreground height. Defer an unsampled open until outside that call.
-- The resize helper's return hook passes skip to count remaining
-- boundaries on its own stack, without inspecting other threads.
function M._win_call_thread(skip, watch_commands)
  if not skip and vim.fn.tabpagenr("$") == 1 then
    return false
  end
  -- The resize helper reloads the actual foreground after the outermost
  -- borrow returns. A nested call can finish in an inner coroutine.
  local borrowed, caller, native = false, nil, false
  local depth = 0
  local level = 2 + (skip or 0)
  while true do
    local frame = debug.getinfo(level, "Sf")
    if not frame then
      if skip then
        return depth
      end
      if coroutine.running() then
        -- A new coroutine resumed inside the callback sees only its own stack.
        vim.fn.luaeval("_A()", function()
          local outer, thread, command = M._win_call_thread(nil, watch_commands)
          if outer then
            borrowed, caller, native = true, thread, command
          end
        end)
      end
      return borrowed, caller, native
    end
    -- Vimscript can enter through :lua, luaeval() or a v:lua function
    -- defined in any source file. No outer Lua return hook sees the exit
    -- from win_execute in these cases.
    if
      not skip
      and not borrowed
      and (frame.source == ":lua" or frame.source == "luaeval()" or frame.what == "Lua")
      and not debug.getinfo(level + 1, "S")
    then
      borrowed, native = watch_commands or M._mismatched_height(), true
    elseif is_borrowed_call(frame, level, nil, skip or watch_commands) then
      borrowed, caller = true, coroutine.running()
      depth = depth + 1
    elseif not skip and frame.what == "C" then
      local thread = borrowed_caller(level, frame, watch_commands)
      if thread then
        borrowed, caller = true, thread
      end
    end
    level = level + 1
  end
end

function M._tabline_rows()
  local tabs = vim.o.showtabline
  return (tabs == 2 or (tabs == 1 and vim.fn.tabpagenr("$") > 1)) and 1 or 0
end

function M._status_rows(tab)
  local status = vim.o.laststatus
  if status == 1 and vim.api.nvim_tabpage_is_valid(tab) then
    local layout = vim.fn.winlayout(vim.api.nvim_tabpage_get_number(tab))
    return layout[1] == "leaf" and 0 or 1
  end
  return status >= 2 and 1 or 0
end

-- Older releases expose the foreground cmdheight even inside a background
-- nvim_win_call. Retain only its last trustworthy sample, never the screen size.
function M._editor_rect(tab, previous, watcher)
  local api = vim.api
  local current = api.nvim_get_current_tabpage()
  tab = tab or current
  local cmdheight
  if api.nvim_get_option_info2("cmdheight", {}).scope == "tab" then
    cmdheight = api.nvim_get_option_value("cmdheight", { tab = tab })
  elseif watcher and vim.fn.tabpagenr("$") > 1 then
    cmdheight = watcher.cmdheight
  elseif current == tab and not M._win_call_thread() then
    cmdheight = vim.o.cmdheight
  elseif previous and previous.tab == tab then
    cmdheight = previous.cmdheight
  end
  local row = M._tabline_rows()
  local reserved = cmdheight and cmdheight + row + M._status_rows(tab)
  return {
    tab = tab,
    cmdheight = cmdheight,
    reserved = reserved,
    row = row,
    width = vim.o.columns,
    height = reserved and math.max(0, vim.o.lines - reserved),
  }
end

local function available_area(opts, win)
  local width, height = opts.avail_width, opts.avail_height
  local row = opts.avail_row
  if win and win >= 0 then
    width = width or (vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_width(win) or 0)
    height = height or (vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_height(win) or 0)
  else
    width = width or vim.o.columns
    if not row or not height then
      local rect = M._editor_rect(opts.tabpage)
      row = row or rect.row
      height = height or rect.height or 0
    end
  end
  return math.max(0, math.floor(width)),
    math.max(0, math.floor(height)),
    row or 0,
    opts.avail_col or 0
end

---@param opts? table
---@param setup_opts? table
---@return table
function M.popup_opts(opts, setup_opts)
  opts = opts or {}
  local role = opts.role or "panel"
  local relative = opts.relative or "editor"
  local target = target_window(opts)
  local win = relative == "win" and (target or 0) or nil
  local avail_width, avail_height, avail_row, avail_col = available_area(opts, win)
  local border = native_border(M.resolve_border(opts, setup_opts, opts.is_structural))
  local edges = M.border_edges(border)
  local width_budget = avail_width - edges.left - edges.right
  local height_budget = avail_height - edges.top - edges.bottom
  local fits = avail_width > 0 and avail_height > 0
  local degraded_border = fits and (width_budget < 1 or height_budget < 1)
  if degraded_border then
    border = "none"
    width_budget, height_budget = avail_width, avail_height
  end

  local width, height = 0, 0
  if fits then
    width = M.resolve_size(opts.width, width_budget, popup_widths[role] or popup_widths.panel)
    height = M.resolve_size(opts.height, height_budget, popup_heights[role] or popup_heights.panel)
  end

  local row = avail_row + math.floor(math.max(0, height_budget - height) / 2)
  local col = avail_col + math.floor(math.max(0, width_budget - width) / 2)
  if relative == "cursor" then
    row, col = opts.avail_row or 1, avail_col
  end

  local owner_zindex = opts.owner_zindex
  local owner = opts.owner_win or target or win or (relative == "cursor" and 0)
  if owner_zindex == nil and owner and vim.api.nvim_win_is_valid(owner) then
    owner_zindex = vim.api.nvim_win_get_config(owner).zindex
  end
  local zindex = M.resolve_zindex(role, opts, setup_opts, owner_zindex)
  local win_opts = resolve_win_opts(role, opts.win_opts)

  return {
    config = {
      relative = relative,
      win = win,
      row = opts.row or row,
      col = opts.col or col,
      width = width,
      height = height,
      border = border,
      zindex = zindex,
      style = role ~= "code" and win_opts ~= "inherit" and "minimal" or nil,
      focusable = opts.focusable ~= false,
      noautocmd = opts.noautocmd,
    },
    fits = fits,
    degraded_border = degraded_border,
    border = border,
    inner_width = width,
    inner_height = height,
    zindex = zindex,
    role = role,
    padding = opts.padding or (role == "code" and 0 or 1),
    win_opts = win_opts,
  }
end

local function is_ordinary_win(win)
  if type(win) ~= "number" or win <= 0 or not vim.api.nvim_win_is_valid(win) then
    return false
  end
  local cfg = vim.api.nvim_win_get_config(win)
  return cfg.relative == "" and not cfg.external
end

local function edge_window(node, trailing)
  while node[1] ~= "leaf" do
    local children = node[2]
    node = children[trailing and #children or 1]
  end
  return node[2]
end

-- The second result is the space reserved along the path to the split target.
-- Frames sharing a dimension can reuse that space, while adjacent frames add to it.
local function layout_axis_size(node, axis, window_size, target)
  local kind = node[1]
  if kind == "leaf" then
    local win = node[2]
    local size = window_size(win)
    return size, win == target and size or nil
  end
  local children = node[2]
  local adjacent = kind == axis
  local total = adjacent and #children - 1 or 0
  local reserved, target_frame_size
  for _, child in ipairs(children) do
    local size, child_reserved = layout_axis_size(child, axis, window_size, target)
    total = adjacent and total + size or math.max(total, size)
    if child_reserved then
      reserved, target_frame_size = child_reserved, size
    end
  end
  if reserved and adjacent then
    reserved = reserved + total - target_frame_size
  end
  return total, reserved
end

---@param opts? table
---@param _setup_opts? table
---@return table
function M.split_opts(opts, _setup_opts)
  opts = opts or {}
  local role = opts.role or "panel"
  local position = opts.position or "below"
  local side = position == "left" or position == "right"
  assert(side or position == "above" or position == "below", "invalid split position")

  local api = vim.api
  local current = api.nvim_get_current_win()
  local target = target_window(opts) or 0
  local win = target == 0 and current or target
  local ordinary = is_ordinary_win(win)
  local tab = ordinary and api.nvim_win_get_tabpage(win) or api.nvim_get_current_tabpage()
  local tree = vim.fn.winlayout(api.nvim_tabpage_get_number(tab))
  if target == 0 and not ordinary then
    -- An implicit split from a float uses the last ordinary window in layout order.
    win = edge_window(tree, true)
    ordinary = true
  end
  local target_ok = target == -1 or ordinary

  local width, height
  if ordinary then
    width = math.max(0, math.floor(opts.avail_width or api.nvim_win_get_width(win)))
    height = math.max(0, math.floor(opts.avail_height or api.nvim_win_get_height(win)))
  else
    width, height = available_area(opts)
  end

  -- The first split under laststatus=1 adds a bottom statusline to the tab.
  if vim.o.laststatus == 1 and tree[1] == "leaf" then
    height = math.max(0, height - 1)
  end

  local axis = side and "row" or "col"
  local dimension = side and "width" or "height"
  local has_avail_axis = opts["avail_" .. dimension] ~= nil
  local available = side and width or height
  local minimum = side and vim.o.winminwidth or vim.o.winminheight
  local function minimum_size(winid)
    return minimum + (not side and vim.wo[winid].winbar ~= "" and 1 or 0)
  end

  local native_minimum = math.max(1, minimum)
  local new_minimum, sibling_minimum = native_minimum, minimum
  if target_ok and not side then
    -- The room check uses the affected frame. Top-level and implicit splits copy
    -- window options from the current window, which can be a different window.
    local frame = target == -1 and edge_window(tree, position == "below") or win
    local source = target <= 0 and current or win
    sibling_minimum = minimum_size(frame)
    native_minimum = native_minimum + sibling_minimum - minimum
    new_minimum = new_minimum + minimum_size(source) - minimum
  end
  if target == -1 then
    sibling_minimum = layout_axis_size(tree, axis, minimum_size)
  end

  -- Neovim puts a separator between the panes even under laststatus=0 or 3.
  local maximum = available - 1 - sibling_minimum
  if ordinary and not has_avail_axis and tree[1] ~= "leaf" and vim.o.equalalways then
    local direction = vim.o.eadirection
    local equalizes_axis = direction == "both" or direction == (side and "hor" or "ver")
    -- When the target alone cannot fit, Neovim can equalize the split axis to make room.
    if equalizes_axis or maximum < native_minimum then
      local _, reserved = layout_axis_size(tree, axis, minimum_size, win)
      local window_size = side and api.nvim_win_get_width or api.nvim_win_get_height
      local total = layout_axis_size(tree, axis, window_size)
      available = math.max(available, total - reserved + sibling_minimum)
      maximum = available - 1 - sibling_minimum
    end
  end

  local size = 0
  if target_ok and maximum >= native_minimum then
    local desired = M.resolve_size(opts[dimension], available, side and split_width or split_height)
    size = math.min(maximum, math.max(native_minimum, new_minimum, desired))
  end
  width, height = side and size or width, side and height or size
  return {
    position = position,
    width = side and width or nil,
    height = not side and height or nil,
    fits = target_ok and width > 0 and height > 0,
    inner_width = width,
    inner_height = height,
    role = role,
    padding = opts.padding or 0,
    win_opts = resolve_win_opts(role, opts.win_opts),
  }
end

return M
