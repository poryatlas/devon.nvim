local buf = require("devon.buf")
local chrome = require("devon.chrome")
local guard = require("devon.guard")
local style = require("devon.style")
local theme = require("devon.theme")
local win = require("devon.win")

local api, fn = vim.api, vim.fn
local M = {}

---@class DevonLayoutHandle: DevonLayout
local Layout = {}
Layout.__index = Layout

---@class DevonPaneHandle: DevonPane
local Pane = {}
Pane.__index = Pane

local Lease = {}
Lease.__index = Lease

local orientations = { horizontal = 1, vertical = 2, single = 3 }
local positions = { left = "width", right = "width", above = "height", below = "height" }
local attachments = {
  owned_display = true,
  owned_editable = true,
  lent_display = true,
  borrowed_readonly = true,
}
local style_fields = {
  "border",
  "width",
  "height",
  "padding",
  "title",
  "title_pos",
  "center",
  "footer",
  "footer_pos",
  "icons",
  "highlights",
  "zindex_base",
  "win_opts",
  "help_key",
  "focusable",
}

local function valid_win(id)
  return id ~= nil and api.nvim_win_is_valid(id)
end

local function ordinary(id)
  local config = api.nvim_win_get_config(id)
  return config.relative == "" and not config.external
end

local function ordinary_windows(tab)
  return vim.tbl_filter(ordinary, api.nvim_tabpage_list_wins(tab))
end

local function member(self, id)
  if id == nil then
    return
  end
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    if pane.winid == id then
      return pane
    end
  end
end

local function live_window(pane)
  local id = pane.win and pane.win:winid()
  if
    id
    and id == pane.winid
    and pane.win:is_open()
    and api.nvim_win_get_tabpage(id) == pane.public._layout.tabpage
  then
    return id
  end
end

local function optional(value, expected, name)
  vim.validate(name, value, expected, true)
end

local function integer(value, minimum)
  return type(value) == "number" and value % 1 == 0 and value >= minimum
end

local function validate_size(size)
  if size == nil or size == "auto" then
    return
  end
  if type(size) == "table" then
    for _, key in ipairs({ "min", "max", "cells" }) do
      assert(size[key] == nil or integer(size[key], 0), "invalid pane size." .. key)
    end
    local ratio = size.ratio
    assert(
      ratio == nil or (type(ratio) == "number" and ratio >= 0 and ratio < math.huge),
      "invalid pane size.ratio"
    )
  else
    assert(type(size) == "number" and size >= 0 and size < math.huge, "invalid pane size")
  end
end

local function validate_widget(widget)
  if widget ~= nil then
    vim.validate("widget", widget, "table")
    for _, method in ipairs({ "attach", "detach", "destroy" }) do
      vim.validate("widget." .. method, widget[method], "function")
    end
    optional(widget.on_resize, "function", "widget.on_resize")
    optional(widget.selection_source, "function", "widget.selection_source")
    optional(widget._can_attach, "function", "widget._can_attach")
  end
end

-- Normalize boxes without copying widget instances or retaining caller-owned lists.
local function normalize_root(root)
  local panes, seen = {}, {}
  local function visit(node, depth)
    assert(type(node) == "table" and not seen[node], "invalid or repeated layout node")
    seen[node] = true
    if depth > 0 and node.children == nil and node.direction == nil then
      assert(type(node.name) == "string", "missing layout pane name")
      panes[#panes + 1] = node
      return node.name
    end
    assert(depth < 2 and node.name == nil, "invalid layout box")
    assert(node.direction == "vertical" or node.direction == "horizontal", "invalid box direction")
    assert(
      vim.islist(node.children) and #node.children >= 2 and #node.children <= 3,
      "invalid box children"
    )
    local box = { direction = node.direction, children = {} }
    for i, child in ipairs(node.children) do
      box.children[i] = visit(child, depth + 1)
    end
    return box
  end
  local box = visit(root, 0)
  return box, panes
end

local function validate_spec(spec)
  vim.validate("layout spec", spec, "table")
  local root, panes = nil, spec.panes
  if spec.root ~= nil then
    assert(panes == nil, "supply either root or panes")
    root, panes = normalize_root(spec.root)
  end
  assert(spec.mode == nil or spec.mode == "float" or spec.mode == "split", "invalid layout mode")
  assert(
    spec.orientation == nil or spec.orientation == "auto" or orientations[spec.orientation],
    "invalid layout orientation"
  )
  assert(spec.position == nil or positions[spec.position], "invalid layout position")
  assert(spec.hysteresis == nil or integer(spec.hysteresis, 0), "invalid layout hysteresis")
  optional(spec.client, "string", "layout client")
  optional(spec.on_pane_rebind, "function", "layout on_pane_rebind")
  optional(spec.on_close, "function", "layout on_close")
  optional(spec.setup_opts, "table", "layout setup_opts")
  optional(spec.breakpoints, "table", "layout breakpoints")
  for orientation, axes in pairs(spec.breakpoints or {}) do
    assert(
      (orientation == "horizontal" or orientation == "vertical") and type(axes) == "table",
      "invalid layout breakpoint"
    )
    for axis, value in pairs(axes) do
      assert(
        (axis == "cols" or axis == "lines") and integer(value, 0),
        "invalid layout breakpoint " .. axis
      )
    end
  end

  local keys = spec.close_keys
  if keys ~= nil and keys ~= false then
    assert(vim.islist(keys), "layout close_keys must be a list or false")
    local seen = {}
    for _, key in ipairs(keys) do
      assert(type(key) == "string" and key ~= "", "layout close keys must be non-empty strings")
      assert(key ~= "?" and not key:lower():find("<leader>", 1, true), "invalid layout close key")
      local lhs = api.nvim_replace_termcodes(key, true, true, true)
      assert(not seen[lhs], "duplicate layout close key " .. key)
      seen[lhs] = true
    end
  end

  assert(vim.islist(panes) and #panes >= 1 and #panes <= 3, "layout requires one to three panes")
  local names = {}
  for _, pane in ipairs(panes) do
    assert(
      type(pane) == "table" and type(pane.name) == "string" and pane.name ~= "",
      "layout pane requires a non-empty name"
    )
    assert(not names[pane.name], "duplicate layout pane " .. pane.name)
    names[pane.name] = true
    optional(pane.role, "string", "pane role")
    optional(pane.filetype, "string", "pane filetype")
    validate_size(pane.size)
    validate_widget(pane.widget)
    assert(pane.actions == nil or vim.islist(pane.actions), "pane actions must be a list")
    assert(pane.attachment == nil or attachments[pane.attachment], "invalid pane attachment")
    if pane.bufnr ~= nil then
      assert(
        integer(pane.bufnr, 0) and api.nvim_buf_is_valid(pane.bufnr),
        "invalid pane buffer number"
      )
    else
      assert(
        pane.attachment == nil
          or pane.attachment == "owned_display"
          or pane.attachment == "owned_editable",
        "pane scratch buffer requires an owned attachment"
      )
    end
  end
  return panes, root
end

local function pane_role(pane)
  return pane.attachment == "borrowed_readonly" and "code"
    or (pane.win and pane.win.role)
    or pane.opts.role
end

local function split_anchor(self)
  local origin = self.origin
  if
    valid_win(origin.anchor)
    and ordinary(origin.anchor)
    and not self.retiring_winids[origin.anchor]
    and api.nvim_win_get_tabpage(origin.anchor) == self.tabpage
  then
    return origin.anchor
  end
  local fallback
  for _, id in ipairs(ordinary_windows(self.tabpage)) do
    if not member(self, id) and not self.retiring_winids[id] then
      return id
    end
    fallback = fallback or id
  end
  return fallback
end

local function available_rect(self)
  local rect = style._editor_rect(self.tabpage, self.editor_rect, self.resize_update)
  if self.mode == "float" or not rect.height then
    return rect
  end
  local anchor = split_anchor(self)
  if not anchor then
    rect.width, rect.height = 0, 0
    return rect
  end
  rect.anchor = anchor

  -- Include space already occupied by our splits so resizing them does not shrink
  -- the basis for the next orientation calculation.
  local top, left, bottom, right = math.huge, math.huge, 0, 0
  local whole_tab = true
  for _, id in ipairs(ordinary_windows(self.tabpage)) do
    -- Reopening may precede retirement of the previous generation. Its
    -- pending close must not make the new pair collapse and rebuild.
    if id == anchor or member(self, id) or self.retiring_winids[id] then
      local pos = api.nvim_win_get_position(id)
      top, left = math.min(top, pos[1]), math.min(left, pos[2])
      bottom = math.max(
        bottom,
        pos[1] + api.nvim_win_get_height(id) + (vim.wo[id].winbar ~= "" and 1 or 0)
      )
      right = math.max(right, pos[2] + api.nvim_win_get_width(id))
    else
      whole_tab = false
    end
  end
  if not whole_tab then
    rect.width = math.min(rect.width, right - left)
    rect.height = math.min(rect.height, bottom - top)
  end
  return rect
end

local function explicit_min(size)
  if type(size) == "number" then
    return size
  end
  if type(size) == "table" then
    return size.min or size.cells
  end
end

local function border_edges(self, pane)
  return style.border_edges(style.resolve_border(pane.opts, self.setup_opts))
end

local function split_chrome_rows(pane)
  return next(pane.slots) and 1 or 0
end

local function resolve_orientation(self, rect, restore)
  if #self.pane_order == 1 then
    return "single"
  end
  if self.orientation_req ~= "auto" then
    return self.orientation_req
  end

  local first, second = self.panes[self.pane_order[1]], self.panes[self.pane_order[2]]
  local m1, m2 = explicit_min(first.size), explicit_min(second.size)
  local horiz_cols, vert_lines = 96, 20
  local usable_lines = rect.height
  if self.mode == "split" and vim.o.laststatus == 1 and #ordinary_windows(self.tabpage) == 1 then
    usable_lines = usable_lines - 1
  end
  if m1 and m2 then
    if self.mode == "float" then
      local a, b = border_edges(self, first), border_edges(self, second)
      horiz_cols = m1 + m2 + a.left + a.right + b.left + b.right
      vert_lines = m1 + m2 + a.top + a.bottom + b.top + b.bottom
    else
      horiz_cols = m1 + m2 + 1
      vert_lines = m1 + m2 + 1 + split_chrome_rows(first) + split_chrome_rows(second)
    end
  end

  local function fits(orientation, cols, lines)
    local overrides = self.breakpoints[orientation] or {}
    local wider = not restore
      and self.orientation_actual
      and orientations[orientation] < orientations[self.orientation_actual]
    local margin = wider and self.hysteresis or 0
    local min_lines = overrides.lines or lines
    return rect.width >= (overrides.cols or cols) + margin
      and (min_lines == nil or usable_lines >= min_lines + margin)
  end

  if restore and restore.orientation == "vertical" and fits("vertical", 60, vert_lines) then
    return "vertical"
  end
  if fits("horizontal", horiz_cols) then
    return "horizontal"
  end
  return fits("vertical", 60, vert_lines) and "vertical" or "single"
end

local function share(total, first, second, minimum, first_min, second_min)
  if first + second <= total then
    return first, second
  end
  if first_min + second_min > total then
    first_min, second_min = minimum, minimum
  end
  first =
    math.max(first_min, math.min(total - second_min, math.floor(total * first / (first + second))))
  return first, total - first
end

local function popup_plan(self, rect, panes, orientation)
  local axis = orientation == "horizontal" and "width" or "height"
  local budgets, edges = {}, {}
  if #panes == 2 then
    local defaults = { ratio = 0.5, max = axis == "width" and 90 or 30 }
    for i, pane in ipairs(panes) do
      local edge = border_edges(self, pane)
      edges[i] = axis == "width" and edge.left + edge.right or edge.top + edge.bottom
    end
    local available = rect[axis] - edges[1] - edges[2]
    if available >= 2 then
      local first = style.resolve_size(panes[1].size or panes[1].opts[axis], available, defaults)
      local second = style.resolve_size(panes[2].size or panes[2].opts[axis], available, defaults)
      local min1 = math.min(first, math.max(1, math.ceil(explicit_min(panes[1].size) or 1)))
      local min2 = math.min(second, math.max(1, math.ceil(explicit_min(panes[2].size) or 1)))
      budgets[1], budgets[2] = share(available, first, second, 1, min1, min2)
      budgets[1], budgets[2] = budgets[1] + edges[1], budgets[2] + edges[2]
    else
      budgets[1] = math.floor(rect[axis] / 2)
      budgets[2] = rect[axis] - budgets[1]
    end
  end

  local plan, extent = {}, 0
  local origin = axis == "width" and 0 or rect.row
  for i, pane in ipairs(panes) do
    local opts = {
      tabpage = self.tabpage,
      enter = false,
      avail_width = rect.width,
      avail_height = rect.height,
      avail_row = rect.row,
    }
    -- Discard old pair allocations on rotation or collapse. A single-pane
    -- layout never receives one and can have an independent prompt width.
    if #self.pane_order > 1 then
      opts.width = pane.opts.width or "auto"
      opts.height = pane.opts.height or "auto"
    end
    if self.zoom then
      -- A zoomed leaf uses the full box budget, including the cross axis.
      opts.width, opts.height = math.min(rect.width, 180), math.min(rect.height, 60)
    end
    if budgets[i] then
      opts["avail_" .. axis] = budgets[i]
      -- The allocation already resolved the split-axis DevonSize.
      opts[axis] = budgets[i]
    end
    local geo = style.popup_opts(
      vim.tbl_extend("force", pane.opts, opts, { role = pane_role(pane) }),
      self.setup_opts
    )
    if not geo.fits then
      return nil
    end
    local edge = style.border_edges(geo.border)
    local size = axis == "width" and geo.inner_width + edge.left + edge.right
      or geo.inner_height + edge.top + edge.bottom
    plan[i] = { pane = pane, opts = opts, config = geo.config, size = size }
    extent = extent + size
  end

  if #panes == 2 then
    local offset = origin + math.floor(math.max(0, rect[axis] - extent) / 2)
    local coord = axis == "width" and "col" or "row"
    for _, entry in ipairs(plan) do
      entry.opts.row, entry.opts.col = entry.config.row, entry.config.col
      entry.opts[coord] = offset
      offset = offset + entry.size
    end
  else
    plan[1].opts.row, plan[1].opts.col = plan[1].config.row, plan[1].config.col
  end
  return plan
end

local function split_plan(self, rect, panes, orientation)
  local axis = orientation == "horizontal" and "width" or "height"
  if orientation == "single" then
    -- Once the siblings close the remaining split borders the host on
    -- the root axis, even for a leaf in a perpendicular nested box.
    local root = self.zoom and self.zoom.orientation
    axis = (root == "horizontal" and "width")
      or (root == "vertical" and "height")
      or panes[1].split_axis
      or positions[self.position]
      or "height"
  end
  local after = axis == "width" and "right" or "below"
  local position = positions[self.position] == axis and self.position or after
  local plan = {}
  local function resolve(pane, opts)
    return style.split_opts(
      vim.tbl_extend("force", pane.opts, opts, { role = pane_role(pane) }),
      self.setup_opts
    )
  end

  for i, pane in ipairs(panes) do
    local opts = {
      avail_width = rect.width,
      avail_height = rect.height,
      position = i == 1 and position or after,
      win = rect.anchor,
      [axis] = self.zoom and { ratio = 0.75 } or pane.size or pane.opts[axis],
    }
    local geo = resolve(pane, opts)
    if not geo.fits then
      return nil
    end
    opts[axis] = geo[axis]
    plan[i] = { pane = pane, opts = opts, axis = axis }
  end

  if #panes == 2 then
    local first, second = plan[1], plan[2]
    local maximum =
      resolve(first.pane, vim.tbl_extend("force", first.opts, { [axis] = rect[axis] }))[axis]
    local chrome_rows = axis == "height"
        and split_chrome_rows(first.pane) + split_chrome_rows(second.pane)
      or 0
    local minimum = math.max(1, axis == "width" and vim.o.winminwidth or vim.o.winminheight)
    local budget = maximum - 1 - chrome_rows
    if budget < 2 * minimum then
      return nil
    end
    local min1 = math.max(minimum, math.ceil(explicit_min(first.pane.size) or minimum))
    local min2 = math.max(minimum, math.ceil(explicit_min(second.pane.size) or minimum))
    first.opts[axis], second.opts[axis] =
      share(budget, first.opts[axis], second.opts[axis], minimum, min1, min2)
    first.group_size = first.opts[axis] + second.opts[axis] + 1 + chrome_rows
    second.group_size = first.group_size
  end
  return plan
end

local function preflight(self, orientation, rect, active)
  local panes = orientation == "single" and { self.panes[active] }
    or { self.panes[self.pane_order[1]], self.panes[self.pane_order[2]] }
  local resolve = self.mode == "float" and popup_plan or split_plan
  return resolve(self, rect, panes, orientation)
end

local function box_axis(box)
  return box.direction == "horizontal" and "width" or "height"
end

-- Minima are outer dimensions. A leaf's size belongs to the axis of its
-- immediate parent, while a box shares the cross axis among all children.
local function measure_box(self, node, parent_axis, strict)
  if type(node) == "string" then
    local pane = self.panes[node]
    local minimum = strict and explicit_min(pane.size)
    local width, height, x, y = 1, 1, 0, 0
    if self.mode == "float" then
      if strict then
        local edge = border_edges(self, pane)
        x, y = edge.left + edge.right, edge.top + edge.bottom
      end
    else
      width, height = math.max(1, vim.o.winminwidth), math.max(1, vim.o.winminheight)
      y = split_chrome_rows(pane)
    end
    local leaf = { pane = pane, width = width, height = height, explicit = minimum ~= nil }
    leaf[parent_axis] = math.max(leaf[parent_axis], math.ceil(minimum or 1))
    leaf.width, leaf.height = leaf.width + x, leaf.height + y
    leaf.overhead = parent_axis == "width" and x or y
    return leaf
  end
  local axis = box_axis(node)
  local other = axis == "width" and "height" or "width"
  local gap = self.mode == "split" and 1 or 0
  local box = { axis = axis, children = {}, width = 0, height = 0, explicit = true, gap = gap }
  for i, child in ipairs(node.children) do
    local branch = measure_box(self, child, axis, strict)
    box.children[i] = branch
    box.explicit = box.explicit and branch.explicit
    box[axis] = box[axis] + branch[axis] + (i > 1 and gap or 0)
    box[other] = math.max(box[other], branch[other])
    -- Expand the surviving split in place. Opening another full group
    -- beside it first can steal the host's entire frame with noequalalways.
    if not box.pane or (self.last_plan and self.last_plan[1].pane == branch.pane) then
      box.pane = branch.pane
    end
  end
  return box
end

-- Give explicit sizes their requested allocation where possible, distributing
-- the rest between automatic children. Under pressure only shrink the portion
-- above each child's minimum.
local function allocate_box(box, rect)
  local axis = box.axis
  local coord = axis == "width" and "col" or "row"
  local extra, requested, flexible = rect[axis] - box[axis], 0, 0
  for _, child in ipairs(box.children) do
    local size = not child.children and (child.pane.size or child.pane.opts[axis])
    if
      size
      and size ~= "auto"
      and (type(size) == "number" or size.cells or size.ratio or size.max)
    then
      local amount = style.resolve_size(
        size,
        rect[axis] - child.overhead,
        math.floor(rect[axis] / #box.children) - child.overhead
      )
      child.request = math.max(0, amount + child.overhead - child[axis])
      requested = requested + child.request
    else
      flexible = flexible + 1
    end
  end
  local surplus = math.max(0, extra - requested)
  local available = extra - surplus
  local offset = rect[coord]
  local count = flexible > 0 and flexible or #box.children
  for _, branch in ipairs(box.children) do
    local span = branch[axis]
    if branch.request and requested > 0 then
      local grant = math.floor(available * branch.request / requested)
      span = span + grant
      available, requested = available - grant, requested - branch.request
    end
    if not branch.request or flexible == 0 then
      local grant = math.floor(surplus / count)
      span = span + grant
      surplus, count = surplus - grant, count - 1
    end
    branch.rect = vim.tbl_extend("force", rect, { [coord] = offset, [axis] = span })
    if branch.children then
      allocate_box(branch, branch.rect)
    end
    offset = offset + span + box.gap
  end
end

local function popup_box(plan, box, self)
  for _, child in ipairs(box.children) do
    if child.children then
      popup_box(plan, child, self)
    else
      local pane, r = child.pane, child.rect
      local opts = {
        tabpage = self.tabpage,
        enter = false,
        avail_width = r.width,
        avail_height = r.height,
        avail_row = r.row,
        avail_col = r.col,
        row = r.row,
        col = r.col,
        width = r.width,
        height = r.height,
      }
      local geo = style.popup_opts(
        vim.tbl_extend("force", pane.opts, opts, { role = pane_role(pane) }),
        self.setup_opts
      )
      plan[#plan + 1] = { pane = pane, opts = opts, config = geo.config }
    end
  end
end

-- Open a representative leaf for each sibling first. Splitting that leaf on
-- the second axis afterwards keeps the nested pair inside its own frame.
local function split_box(plan, box, rect, host, position)
  local axis = box.axis
  local after = axis == "width" and "right" or "below"
  local before = axis == "width" and "left" or "above"
  local function add(child, direction, relative_to)
    local opts = {
      win = host,
      position = direction,
      avail_width = rect.width,
      avail_height = rect.height,
      [axis] = relative_to and child.rect[axis] or rect[axis],
    }
    plan[#plan + 1] = {
      pane = child.pane,
      opts = opts,
      axis = axis,
      relative_to = relative_to,
      span = child.rect[axis],
    }
  end
  local pivot
  for i, child in ipairs(box.children) do
    if child.pane == box.pane then
      pivot = i
      if host then
        add(child, position)
      end
      break
    end
  end
  for i = 1, pivot - 1 do
    add(box.children[i], before, box.pane)
  end
  for i = #box.children, pivot + 1, -1 do
    add(box.children[i], after, box.pane)
  end
  for _, child in ipairs(box.children) do
    if child.children then
      split_box(plan, child, child.rect)
    end
  end
end

local function box_plan(self, rect, root, fixed, expanding)
  local axis = box_axis(root)
  local size = { row = rect.row or 0, col = 0, width = rect.width, height = rect.height }
  local position = positions[self.position] == axis and self.position
    or (axis == "width" and "right" or "below")
  if self.mode == "split" then
    local geo = style.split_opts({
      win = rect.anchor,
      position = position,
      avail_width = rect.width,
      avail_height = rect.height,
      [axis] = rect[axis],
    })
    if not geo.fits then
      return
    end
    size[axis] = geo[axis]
    if axis == "width" and vim.o.laststatus == 1 and #ordinary_windows(self.tabpage) == 1 then
      size.height = size.height - 1
    end
  end
  local box = measure_box(self, root, nil, true)
  local function fits()
    return size.width >= box.width and size.height >= box.height
  end
  if fixed and not fits() then
    box = measure_box(self, root, nil, false)
  end
  if not fits() then
    return
  end
  if not fixed then
    local overrides = self.breakpoints[root.direction] or {}
    local margin = expanding and self.hysteresis or 0
    local cols = overrides.cols or (axis == "height" and 60 or box.explicit and box.width or 96)
    local lines = overrides.lines or (axis == "height" and (box.explicit and box.height or 20))
    if rect.width < cols + margin or (lines and rect.height < lines + margin) then
      return
    end
  end
  local plan = {}
  if self.mode == "float" then
    for _, key in ipairs({ "width", "height" }) do
      local coord = key == "width" and "col" or "row"
      local span = math.min(size[key], math.max(box[key], key == "width" and 180 or 60))
      size[coord] = size[coord] + math.floor((size[key] - span) / 2)
      size[key] = span
    end
    allocate_box(box, size)
    popup_box(plan, box, self)
  else
    size[axis] = math.max(box[axis], math.floor(size[axis] * 0.75))
    allocate_box(box, size)
    split_box(plan, box, size, rect.anchor, position)
    plan[1].opts["avail_" .. axis] = rect[axis]
  end
  return plan
end

local function choose_plan(self, rect, active, restore)
  local requested = self.orientation_req
  if self.zoom or requested == "single" or (not self.root and #self.pane_order < 3) then
    local orientation = self.zoom and "single" or resolve_orientation(self, rect, restore)
    return orientation, preflight(self, orientation, rect, active)
  end
  local function flat(direction)
    return { direction = direction, children = self.pane_order }
  end
  local root = self.root or flat("horizontal")
  if requested ~= "auto" then
    local fixed = requested == root.direction and root or flat(requested)
    return requested, box_plan(self, rect, fixed, true), fixed
  end
  local alternatives = { root, flat(root.direction == "horizontal" and "vertical" or "horizontal") }
  if #root.children < #self.pane_order then
    alternatives[3] = flat(root.direction)
  end
  if restore and restore.topology then
    table.insert(alternatives, 1, restore.topology)
  end
  local expanding = not restore and self.orientation_actual ~= nil
  for _, shape in ipairs(alternatives) do
    if vim.deep_equal(shape, self.topology) then
      expanding = false
    end
    local plan = box_plan(self, rect, shape, false, expanding)
    if plan then
      return shape.direction, plan, shape
    end
  end
  return "single", preflight(self, "single", rect, active)
end

local function save_view(pane, resizing)
  local id = pane.winid
  if valid_win(id) and api.nvim_win_get_buf(id) == pane.bufnr then
    local previous = pane.views[pane.bufnr]
    local view = api.nvim_win_call(id, fn.winsaveview)
    -- Neovim can scroll both splits and floats before VimResized reaches us.
    local height = api.nvim_win_get_height(id)
    if
      resizing
      and previous
      and previous.lnum == view.lnum
      and pane.last_height
      and height ~= pane.last_height
    then
      view.topline = previous.topline
    end
    pane.views[pane.bufnr] = view
  end
end

local function restore_view(pane)
  local view = pane.views[pane.bufnr]
  if view and valid_win(pane.winid) then
    api.nvim_win_call(pane.winid, function()
      fn.winrestview(view)
    end)
  end
end

-- Keep tearing down other resources if a client callback fails.
local function attempt(errors, work, ...)
  local ok, result = pcall(work, ...)
  if not ok then
    errors[1] = errors[1] or result
  end
end

local function right_chrome(pane)
  local base = pane.slots.right
  local extra = pane.binding and pane.binding.right
  if not extra or #extra == 0 then
    return base
  end
  if type(base) == "string" then
    base = base == "" and {} or { base }
  end
  if not base or #base == 0 then
    return extra
  end
  local fragments = vim.list_extend({}, base)
  fragments[#fragments + 1] = { theme._measure_icons(pane.opts.icons).hint_sep, "DevonDim" }
  return vim.list_extend(fragments, extra)
end

local function context_is_live(pane, ctx)
  local id = live_window(pane)
  return id ~= nil
    and id == ctx.winid
    and api.nvim_win_get_buf(id) == ctx.bufnr
    and pane.win.attachment == ctx.attachment
    and pane.win.role == ctx.role
end

local function update_right(pane, binding)
  if context_is_live(pane, binding.ctx) then
    binding.right_applied = binding.right ~= nil and #binding.right > 0
    local right = right_chrome(pane)
    if pane.right_dirty then
      pane.right_dirty = nil
      pane.win:set_chrome("right", right)
    else
      chrome._update_slot(pane.win, "right", right)
    end
  end
end

local function sync_display(pane, acquired)
  local current = pane.bufnr
  if pane.lease and current == pane.lease.temp_bufnr then
    current = pane.lease.orig_bufnr
  end
  local had = pane.display_holds ~= nil
  buf._sync_displays(pane, current, pane.binding and pane.binding.ctx.bufnr)
  if acquired or had ~= (pane.display_holds ~= nil) then
    local layout = pane.public._layout
    layout.owned_scratch = false
    for _, other in pairs(layout.panes) do
      if other.owned_bufnr or other.display_holds then
        layout.owned_scratch = true
        break
      end
    end
    guard._set_owned_scratch(layout.registry_id, layout.owned_scratch)
  end
end

local function set_pane_buffer(pane, bufnr, attachment)
  local changed = pane.bufnr ~= bufnr
  pane.bufnr, pane.attachment = bufnr, attachment
  if changed then
    sync_display(pane)
  end
end

local function detach(pane, errors, binding)
  binding = binding or pane.binding
  if not binding or not rawequal(pane.binding, binding) then
    return
  end
  pane.binding = nil
  if binding.right_applied and pane.win then
    if context_is_live(pane, binding.ctx) then
      attempt(errors, chrome._update_slot, pane.win, "right", pane.slots.right)
    else
      -- The next managed binding starts with base chrome. Leave the native
      -- successor's current chrome alone.
      pane.win.chrome_slots.right = pane.slots.right
      pane.right_dirty = true
    end
  end
  if binding.actions then
    attempt(errors, binding.actions.detach, binding.actions)
  end
  -- Replacement must release the writer promised during mount preflight,
  -- even if closing this view alone would keep a standalone writer live.
  if binding.widget ~= pane.widget then
    binding.ctx._replacing_widget = true
  end
  attempt(errors, binding.dispose.cancel, binding.dispose)
  if binding.widget then
    attempt(errors, binding.widget.detach, binding.widget, binding.ctx)
  end
  if pane.display_holds and binding.ctx.bufnr ~= pane.bufnr then
    attempt(errors, sync_display, pane)
  end
end

local function sync_live_buffer(pane, check_attachment)
  if not pane.winid then
    return true
  end
  local id = live_window(pane)
  if not id then
    return false
  end

  local handle = pane.win
  handle:_sync_buffer(check_attachment)
  if pane.win ~= handle or live_window(pane) ~= id or api.nvim_win_get_buf(id) ~= handle._bufnr then
    return false
  end
  set_pane_buffer(pane, handle._bufnr, handle.attachment)
  return true
end

local function attachment_info(pane)
  local id = live_window(pane)
  if id then
    local actual = api.nvim_win_get_buf(id)
    local record = buf.record(actual)
    if actual ~= pane.win._bufnr or (record and record.mode == "borrowed_readonly") then
      return { bufnr = actual, attachment = "borrowed_readonly", role = "code" }
    end
    return { bufnr = actual, attachment = pane.win.attachment, role = pane.win.role }
  end
  return { bufnr = pane.bufnr, attachment = pane.attachment, role = pane_role(pane) }
end

local function can_attach(widget, info, releasing_writer)
  if widget and widget._can_attach then
    if releasing_writer then
      return widget._can_attach(info, releasing_writer)
    end
    return widget._can_attach(info)
  end
  return true
end

local function is_display(attachment)
  return attachment == "owned_display" or attachment == "lent_display"
end

local function takeover_window(layout, pane, allow_hidden)
  local id = live_window(pane)
  if
    layout.state == "open"
    and not layout.plan_closed
    and not layout.destroy_requested
    and id
    and (allow_hidden or not api.nvim_win_get_config(id).hide)
  then
    return id
  end
end

local function lease_is_live(lease)
  local layout, pane = lease.layout, lease.pane
  return rawequal(pane.lease, lease)
    and pane.win == lease.window
    and takeover_window(layout, pane, lease.hidden_at_release) == lease.winid
end

local function lease_has_binding(lease, bufnr, attachment)
  local pane = lease.pane
  return lease_is_live(lease)
    and sync_live_buffer(pane, true)
    and lease_is_live(lease)
    and pane.bufnr == bufnr
    and pane.attachment == attachment
    and pane_role(pane) ~= "code"
end

local function can_restore_widget(lease, binding)
  local widget = lease.orig_widget
  if not widget then
    return true
  end
  local compatible, token = can_attach(widget, attachment_info(lease.pane))
  if compatible == false then
    return false
  end
  local record = buf.record(lease.orig_bufnr)
  if lease.orig_attachment == "owned_display" then
    if not record or not record.owned or record.mode ~= "owned_display" then
      return false
    end
  elseif record and (record.owned or (record.mode and record.mode ~= "lent_display")) then
    return false
  end
  if binding then
    token = binding.writer_token
  end
  local writer = record and record.writer_token
  return (not record or next(record.borrow_tokens) == nil)
    and ((not binding and not writer) or rawequal(writer, token)),
    writer
end

local function dispose_lease(lease, errors)
  if lease.disposed then
    return
  end
  lease.disposed = true
  if api.nvim_buf_is_valid(lease.temp_bufnr) then
    attempt(errors, buf.destroy, lease.temp_bufnr)
  end
  if not lease.release_result and lease.on_lost then
    attempt(errors, lease.on_lost)
  end
end

local function settle_lease(lease, restored, errors, pending, keep_widget)
  if lease.released then
    return
  end
  lease.released, lease.release_result = true, restored
  local pane = lease.pane
  if rawequal(pane.lease, lease) then
    local binding = pane.binding
    pane.lease = nil
    pane.views[lease.temp_bufnr] = nil
    if restored or keep_widget then
      pane.views[lease.orig_bufnr] = lease.orig_view
      if pane.suspended_widget == lease.orig_widget then
        pane.suspended_widget = nil
      end
      pane.binding_suspended = lease.was_suspended
      if binding and rawequal(binding.lease, lease) then
        binding.lease, binding.writer_token = nil, nil
      end
    else
      pane.binding_suspended = true
      if lease.orig_widget then
        lease.layout.suspended_widgets[lease.orig_widget] = true
      end
      if lease.phase == "restoring" and pane.widget == lease.orig_widget then
        pane.widget = nil
      end
      if binding and rawequal(binding.lease, lease) then
        detach(pane, errors, binding)
      end
    end
  end

  if pending then
    pending[#pending + 1] = lease
  else
    dispose_lease(lease, errors)
  end
end

local function finish_losses(pending, errors)
  for _, lease in ipairs(pending) do
    dispose_lease(lease, errors)
  end
end

local function binding_matches(pane, binding)
  return binding
    and binding.ctx.bufnr == pane.bufnr
    and binding.ctx.winid == pane.winid
    and binding.ctx.attachment == pane.attachment
    and binding.ctx.role == pane_role(pane)
    and binding.widget == pane.widget
end

local function attach(self, pane, lease, retained_writer)
  pane.attachment_gen = pane.attachment_gen + 1
  local dispose = guard.token()
  local widget = pane.widget
  local binding = { dispose = dispose, lease = lease }

  pane.selection_binding = pane.selection_binding or {}
  local ctx = {
    _selection_binding = pane.selection_binding,
    pane = pane.name,
    bufnr = pane.bufnr,
    winid = pane.winid,
    attachment = pane.attachment,
    role = pane_role(pane),
    generation = pane.attachment_gen,
    _layout_managed = true,
    on_dispose = function(callback)
      return dispose:on_cancel(callback)
    end,
    _set_right_chrome = function(fragments)
      if rawequal(pane.binding, binding) then
        binding.right = fragments
        if not binding.attaching and not binding.lease then
          update_right(pane, binding)
        end
      end
    end,
  }
  binding.ctx = ctx
  pane.binding = binding

  if pane.attachment == "borrowed_readonly" then
    local token = buf._attach_borrow(ctx.bufnr, { role = "code", client = self.client })
    if token then
      ctx.on_dispose(function()
        buf.detach(ctx.bufnr, token)
      end)
    end
  end

  if widget then
    binding.widget = widget
    binding.attaching = true
    local ok, err, writer = buf._attach_widget(widget, ctx, lease and not retained_writer)
    binding.attaching = nil
    if not ok then
      error(err, 0)
    end
    if lease then
      binding.writer_token = retained_writer or writer
    end
  end

  local function can_finish()
    if not rawequal(pane.binding, binding) or self.plan_closed or self.destroy_requested then
      return false
    end
    if lease then
      return lease_has_binding(lease, ctx.bufnr, ctx.attachment) and rawequal(pane.binding, binding)
    end
    return sync_live_buffer(pane) and rawequal(pane.binding, binding)
  end

  local function binding_is_eligible()
    return binding_matches(pane, binding) and (not lease or can_restore_widget(lease, binding))
  end

  if not can_finish() then
    return lease == nil
  end
  if not binding_is_eligible() then
    return false
  end

  local borrowed = ctx.role == "code" or ctx.attachment == "borrowed_readonly"
  local close_specs = self.default_close and borrowed and {} or self.close_specs
  local explicit_help = pane.opts.help_key and pane.opts.help_key ~= ""
  local has_actions = ctx.winid
    and (#close_specs > 0 or #pane.actions > 0 or explicit_help or not borrowed)
  local source
  if has_actions and widget and widget.selection_source then
    source = widget:selection_source()
    if not can_finish() then
      return lease == nil
    end
    if not binding_is_eligible() then
      return false
    end
  end

  -- Keep actions suspended until the restoration callback returns and the
  -- original widget's writer eligibility has been verified again.
  if lease and self.on_pane_rebind then
    self.on_pane_rebind(pane.name, ctx.winid)
    if not can_finish() or not binding_is_eligible() then
      return false
    end
  end

  if has_actions then
    local specs = vim.list_extend(vim.list_extend({}, close_specs), pane.actions)
    -- Window IDs change across collapse, reflow and prompt takeover. Keep
    -- the mapping history with the pane and its original buffer instead.
    for bufnr in pairs(pane.mapping_states) do
      if not api.nvim_buf_is_valid(bufnr) then
        pane.mapping_states[bufnr] = nil
      end
    end
    pane.mapping_states[ctx.bufnr] = pane.mapping_states[ctx.bufnr] or {}
    binding.actions = require("devon.actions").attach(ctx.bufnr, specs, {
      winid = ctx.winid,
      pane = pane.name,
      widget = widget,
      layout = self,
      source = source,
      role = ctx.role,
      help_key = pane.opts.help_key,
      _mapping_state = pane.mapping_states[ctx.bufnr],
      _active = function()
        return pane.binding == binding and context_is_live(pane, ctx)
      end,
      setup_opts = self.setup_opts,
      client = self.client,
      icons = pane.opts.icons,
      highlights = pane.opts.highlights,
    })
  end
  if not lease and self.on_pane_rebind then
    self.on_pane_rebind(pane.name, ctx.winid)
  end
  if
    not lease
    and (binding.right or (pane.right_dirty and ctx.role ~= "code"))
    and rawequal(pane.binding, binding)
  then
    update_right(pane, binding)
  end
  return true
end

local function rebind(self, pane, resized)
  local lease = pane.lease
  if lease then
    if lease.phase == "active" then
      local ok, current = pcall(lease_has_binding, lease, lease.temp_bufnr, "owned_editable")
      if not ok or not current then
        local errors = ok and {} or { current }
        settle_lease(lease, false, errors)
        if errors[1] then
          error(errors[1], 0)
        end
      end
    end
    return
  end
  if pane.binding_suspended then
    return
  end
  local binding = pane.binding
  if (binding and binding.attaching) or not sync_live_buffer(pane) then
    return
  end
  if binding_matches(pane, binding) then
    if not resized or not pane.winid then
      return
    end
    restore_view(pane)
    if not pane.widget or not pane.widget.on_resize then
      return
    end
    pane.widget:on_resize(binding.ctx)
    if self.plan_closed or self.destroy_requested or not sync_live_buffer(pane) then
      return
    end
    if pane.binding ~= binding or binding_matches(pane, binding) then
      return
    end
  end
  local generation = self.relayout_gen
  local attempted = {}
  while not self.plan_closed and not self.destroy_requested do
    local errors = {}
    detach(pane, errors)
    if errors[1] then
      error(errors[1], 0)
    end
    if
      self.relayout_gen ~= generation
      or self.plan_closed
      or self.destroy_requested
      or pane.lease
      or pane.binding_suspended
      or pane.binding
      or not sync_live_buffer(pane)
    then
      return
    end

    -- Let attach finish before disposing a context superseded by set_buf().
    local widget = pane.widget or pane
    local key = pane.bufnr .. ":" .. pane.attachment
    local bindings = attempted[widget] or {}
    assert(not bindings[key], "widget repeatedly changes its pane binding")
    bindings[key], attempted[widget] = true, bindings
    if attach(self, pane) then
      if
        self.relayout_gen == generation
        and not pane.lease
        and not pane.binding_suspended
        and binding_matches(pane, pane.binding)
      then
        restore_view(pane)
      end
      return
    end
  end
end

local function make_window(self, pane, replacement, attachment)
  if pane.win then
    return pane.win
  end
  local handle = win.new(
    self.mode,
    vim.tbl_extend("force", pane.opts, {
      bufnr = replacement or pane.bufnr,
      attachment = attachment or pane.attachment,
      setup_opts = self.setup_opts,
      client = self.client,
      enter = false,
      _layout_managed = true,
      on_buf_change = function(changed)
        if pane.win ~= changed or not live_window(pane) then
          return
        end
        set_pane_buffer(pane, changed:bufnr(), changed.attachment)
        local generation = self.relayout_gen
        local function refresh()
          if
            self.state == "open"
            and self.plan_closed == nil
            and not self.destroy_requested
            and self.relayout_gen == generation
            and pane.win == changed
            and live_window(pane)
          then
            rebind(self, pane, false)
          end
        end
        if
          self.plan_closed ~= nil
          or (not pane.binding and not pane.lease)
          or (pane.binding and pane.binding.attaching)
        then
          -- The current layout transition finishes disposing or attaching the widget.
          vim.schedule(refresh)
        else
          refresh()
        end
      end,
    })
  )
  handle:set_chrome("left", pane.slots.left)
  handle:set_chrome("center", pane.slots.center)
  handle:set_chrome("right", pane.slots.right)
  -- The layout registry entry owns these window handles and their buffers.
  guard.unregister_instance(handle.registry_id)
  handle.registry_id = nil
  pane.win = handle
  return handle
end

local function left_chrome(self, pane, orientation)
  local left = pane.slots.left
  if orientation == "single" and #self.pane_order > 1 and pane_role(pane) ~= "code" then
    local title = type(left) == "string" and { left } or vim.list_extend({}, left or { pane.name })
    title[#title + 1] = { (" %d/%d"):format(pane.index, #self.pane_order), "DevonDim" }
    return title
  end
  return left
end

local function take_close_snapshot(pane)
  local lease = pane.lease
  if not lease then
    return
  end
  local id = live_window(pane)
  if lease.phase ~= "active" or pane.winid ~= lease.winid or pane.win ~= lease.window then
    return lease, false
  end
  if not id then
    -- A non-nested host close can suppress WinClosed. The native window is
    -- already gone, but the same pane still records its last managed binding.
    return lease,
      not valid_win(lease.winid)
        and pane.bufnr == lease.temp_bufnr
        and pane.attachment == "owned_editable"
  end
  local current = attachment_info(pane)
  set_pane_buffer(pane, current.bufnr, current.attachment)
  return lease, current.bufnr == lease.temp_bufnr and current.attachment == "owned_editable"
end

local function close_lease(lease, keep, errors, pending)
  if not lease or not rawequal(lease.pane.lease, lease) then
    return
  end
  local pane = lease.pane
  if pane.bufnr == lease.temp_bufnr then
    set_pane_buffer(pane, lease.orig_bufnr, lease.orig_attachment)
  end
  if keep and not pane.widget then
    pane.widget = lease.orig_widget
  end
  settle_lease(lease, false, errors, pending, keep)
end

-- The 0.12 setters move the right/bottom edge first. To move a left/top
-- edge instead, adjust the frame that touches it on the other side.
local function resize_neighbor(tab, id, axis, target, after)
  local side = axis == 2
  if api.nvim_win_resize then
    local edge = side and (after and "right" or "left") or (after and "bottom" or "top")
    return api.nvim_win_resize(id, side and target or -1, side and -1 or target, { anchor = edge })
  end
  local set = side and api.nvim_win_set_width or api.nvim_win_set_height
  if not after then
    return set(id, target)
  end
  local size = side and api.nvim_win_get_width or api.nvim_win_get_height
  local corner = api.nvim_win_get_position(id)
  local cross = 3 - axis
  for _, prior in ipairs(ordinary_windows(tab)) do
    local start = api.nvim_win_get_position(prior)
    local span = side and api.nvim_win_get_height(prior) or api.nvim_win_get_width(prior)
    if
      start[axis] + size(prior) + 1 == corner[axis]
      and start[cross] <= corner[cross]
      and start[cross] + span > corner[cross]
    then
      -- A width/height setter clamps at the adjacent window's minimum.
      -- Move the divider itself so the next frame can contribute too.
      -- These functions operate on the current tab only.
      local move = side and fn.win_move_separator or fn.win_move_statusline
      local delta = size(id) - target
      return api.nvim_win_call(prior, function()
        return move(prior, delta)
      end)
    end
  end
end

-- Closing a split can donate cells to a neighbor, or equalize the whole
-- row/column. Restore dividers from the outside in so each correction
-- transfers cells toward the layout and never past another restored edge.
local function restore_axis(tab, saved, pos, axis)
  local size = axis == 2 and api.nvim_win_get_width or api.nvim_win_get_height
  table.sort(saved, function(a, b)
    return math.abs(a.pos[axis] - pos[axis]) > math.abs(b.pos[axis] - pos[axis])
  end)
  for _, old in ipairs(saved) do
    if size(old.id) ~= old.size[axis] then
      resize_neighbor(tab, old.id, axis, old.size[axis], old.pos[axis] > pos[axis])
    end
  end
end

local function preserve_neighbors(self, id)
  if self.mode ~= "split" or not valid_win(id) or not valid_win(self.origin.anchor) then
    return
  end
  local saved, remaining = {}, {}
  for _, other in ipairs(ordinary_windows(self.tabpage)) do
    if other ~= id then
      remaining[#remaining + 1] = other
    end
    if other ~= self.origin.anchor and not member(self, other) then
      saved[#saved + 1] = {
        id = other,
        pos = api.nvim_win_get_position(other),
        size = { api.nvim_win_get_height(other), api.nvim_win_get_width(other) },
      }
    end
  end
  if #saved == 0 then
    return
  end
  local pos = api.nvim_win_get_position(id)
  return function()
    -- A host callback may have changed the topology during close.
    if
      not api.nvim_tabpage_is_valid(self.tabpage)
      or not vim.deep_equal(remaining, ordinary_windows(self.tabpage))
    then
      return
    end
    restore_axis(self.tabpage, saved, pos, 2)
    restore_axis(self.tabpage, saved, pos, 1)
  end
end

local function close_native(self, pane, errors, pending, restore)
  local handle = pane.win
  local generation = self.relayout_gen
  local lease, keep = take_close_snapshot(pane)
  if handle then
    local id = handle:winid()
    if id then
      self.expected_winids[id] = true
    end
    restore = restore or preserve_neighbors(self, id)
    attempt(errors, handle.close, handle)
    if restore and self.relayout_gen == generation and not valid_win(id) then
      attempt(errors, restore)
    end
    if id then
      self.expected_winids[id] = nil
    end
  end
  if pane.win ~= handle or self.relayout_gen ~= generation then
    return
  end
  pane.winid, pane.is_visible, pane.geometry = nil, false, nil
  if lease and handle and not handle:winid() then
    pane.win = nil
    attempt(errors, handle.destroy, handle)
  end
  close_lease(lease, keep, errors, pending)
end

local function apply_plan(self, plan, orientation, rebuild, losses, rollback)
  local errors = {}
  local generation = self.relayout_gen
  local function retire_pane(pane, restore)
    local handle, id = pane.win, pane.winid
    detach(pane, errors)
    -- A widget can transfer its window to the host during detach. Abort
    -- the plan so close_layout can hand it back instead of closing it.
    if
      self.relayout_gen ~= generation
      or self.plan_closed
      or self.destroy_requested
      or pane.win ~= handle
      or live_window(pane) ~= id
    then
      return false
    end
    close_native(self, pane, errors, losses, restore)
    return true
  end
  local wanted = {}
  for _, entry in ipairs(plan) do
    wanted[entry.pane.name] = true
  end
  if not rollback then
    for _, name in ipairs(self.pane_order) do
      save_view(self.panes[name], true)
    end
  end
  -- Expanding an existing single split can reuse it as the anchor for
  -- either half of a legacy pair, including after a change of axis.
  local expanding_pair = rebuild
    and plan[1].group_size
    and self.orientation_actual == "single"
    and self.last_plan[1].pane
  if expanding_pair and expanding_pair.winid and expanding_pair.split_axis ~= plan[1].axis then
    api.nvim_win_set_config(expanding_pair.winid, {
      win = plan[1].opts.win,
      split = plan[1].opts.position,
      [plan[1].axis] = plan[1].group_size,
    })
  end
  for i = #self.pane_order, 1, -1 do
    local pane = self.panes[self.pane_order[i]]
    if
      pane.winid
      and rebuild
      and not expanding_pair
      and not plan[1].span
      and pane.winid ~= plan[1].opts.win
    then
      if not retire_pane(pane) then
        return false
      end
    end
    if self.relayout_gen ~= generation or self.plan_closed or self.destroy_requested then
      return false
    end
  end
  if errors[1] then
    error(errors[1], 0)
  end

  local lead = plan[1]
  local anchor_pane = member(self, lead.opts.win)
  local pair = lead.group_size and not anchor_pane
  anchor_pane = anchor_pane or expanding_pair
  for i, entry in ipairs(plan) do
    local pane, opts = entry.pane, entry.opts
    local handle = make_window(self, pane)
    local opening = not handle:is_open()
    if entry.relative_to then
      opts = vim.tbl_extend("force", opts, { win = entry.relative_to.winid })
    end
    if entry.span and not opening then
      -- A surviving split already facing its host only needs a resize.
      local in_place = self.orientation_actual == "single" and pane.split_axis == entry.axis
      if rebuild and not in_place and pane.winid ~= opts.win then
        api.nvim_win_set_config(
          pane.winid,
          { split = opts.position, win = opts.win, [entry.axis] = opts[entry.axis] }
        )
      elseif not rebuild then
        opts = vim.tbl_extend("force", opts, { [entry.axis] = entry.span })
      end
    end
    if
      opening
      and self.mode == "split"
      and orientation == "single"
      and self.orientation_actual == "single"
    then
      -- The old leaf still occupies most of the host frame. Open the
      -- replacement at minimum size until the old leaf has retired.
      opts = vim.tbl_extend("force", opts, { [entry.axis] = 1 })
    end
    if entry.group_size and anchor_pane and pane ~= anchor_pane then
      local before = entry.axis == "width" and "left" or "above"
      opts = vim.tbl_extend(
        "force",
        opts,
        { win = anchor_pane.winid, position = i == 1 and before or opts.position }
      )
      if not opening and pane.split_axis ~= entry.axis then
        api.nvim_win_set_config(pane.winid, {
          win = anchor_pane.winid,
          split = opts.position,
          [entry.axis] = opts[entry.axis],
        })
      end
    elseif opening and entry.group_size then
      opts = vim.tbl_extend(
        "force",
        opts,
        i == 1 and { [entry.axis] = entry.group_size }
          or { win = lead.pane.winid, ["avail_" .. entry.axis] = entry.group_size }
      )
      if i == 2 and not lead.opened then
        lead.pane.win:_resize({ [entry.axis] = entry.group_size })
      end
    end
    local id
    if opening and self.state == "open" then
      -- BufWinEnter may close a provisional window before nvim_open_win
      -- returns its ID. A non-nested callback also suppresses WinClosed.
      local pending = { handle = handle }
      self.pending_open = pending
      local ok, result = pcall(handle.open, handle, opts)
      self.pending_open = nil
      if not ok then
        if pending.id and not valid_win(pending.id) and self.relayout_gen == generation then
          self.plan_closed = true
        end
        error(result, 0)
      end
      id = result
    elseif opening then
      id = handle:open(opts)
    else
      -- On returning to a tab the configured height can be correct while
      -- the actual float is still clamped to the foreground command area.
      if
        pane ~= anchor_pane
        and not pair
        and (
          not vim.deep_equal(pane.geometry, opts)
          or (
            self.mode == "float"
            and (
              api.nvim_win_get_height(pane.winid) ~= entry.config.height
              or api.nvim_win_get_width(pane.winid) ~= entry.config.width
            )
          )
        )
      then
        handle:_resize(opts)
      end
      id = handle:winid()
    end
    if not id then
      return false
    end
    if self.relayout_gen ~= generation then
      if pane.win ~= handle then
        pcall(handle.destroy, handle)
      elseif pane.winid ~= id then
        pcall(handle.close, handle)
      end
      return false
    end
    entry.opened = opening
    pane.winid, pane.is_visible, pane.split_axis = id, true, entry.axis
    if self.plan_closed or self.destroy_requested then
      return false
    end
    set_pane_buffer(pane, handle:bufnr(), handle.attachment)
    pane.geometry = entry.span and opts or entry.opts
    if opening then
      handle:set_chrome("left", left_chrome(self, pane, orientation))
    elseif orientation ~= self.orientation_actual then
      local lease, left = pane.lease, left_chrome(self, pane, orientation)
      if
        lease
        and lease.title_override
        and rawequal(handle.chrome_slots.left, lease.title_override)
      then
        -- Keep the prompt title until release, including across changes to the pane hint.
        lease.prior_title = left
      else
        chrome._update_slot(handle, "left", left)
      end
    end
  end

  if pair then
    local axis, other = lead.axis, plan[2]
    win._resize_pair(
      lead.opts.win,
      axis,
      lead.pane.win,
      other.pane.win,
      lead.opts[axis],
      other.opts[axis]
    )
  end

  -- Transfer focus before retiring a focused leaf. Once its window is gone
  -- we cannot distinguish native fallback focus from a host redirection.
  local focused = member(self, api.nvim_get_current_win())
  local restore_neighbors
  if orientation == "single" and focused and not wanted[focused.name] then
    -- Entering the new split can claim 'winwidth' or 'winheight' from
    -- beyond the host before the outgoing split gives its space back.
    if self.orientation_actual == "single" then
      restore_neighbors = preserve_neighbors(self, focused.winid)
    end
    self:focus(lead.pane.name)
    if self.relayout_gen ~= generation or self.plan_closed or self.destroy_requested then
      return false
    end
  end
  -- Keep the old single pane alive until its replacement fits and opens.
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    if pane.winid and not wanted[name] then
      if not retire_pane(pane, pane == focused and restore_neighbors or nil) then
        return false
      end
    end
    if self.relayout_gen ~= generation or self.plan_closed or self.destroy_requested then
      return false
    end
  end
  -- Closing siblings can donate their entire frame to the remaining split.
  -- Return the excess to the host before the next expansion or pane switch.
  if orientation == "single" and self.mode == "split" and not anchor_pane then
    if rollback then
      -- A failed expansion can leave the surviving leaf on a different
      -- axis even if it failed before updating the pane metadata.
      api.nvim_win_set_config(lead.pane.winid, {
        win = lead.opts.win,
        split = lead.opts.position,
        [lead.axis] = lead.opts[lead.axis],
      })
    end
    lead.pane.win:_resize(lead.opts)
  end
  if errors[1] then
    error(errors[1], 0)
  end
  return true
end

local function plan_is_live(self, plan)
  if self.plan_closed or not api.nvim_tabpage_is_valid(self.tabpage) then
    return false
  end
  for _, entry in ipairs(plan) do
    local id = live_window(entry.pane)
    if not id or api.nvim_win_get_tabpage(id) ~= self.tabpage then
      return false
    end
  end
  return true
end

local function emit_orientation(self, previous)
  local orientation = self.orientation_actual
  if orientation ~= previous then
    for _, listener in ipairs(vim.list_extend({}, self.listeners.orientation or {})) do
      if listener.fn then
        listener.fn(orientation, previous)
      end
    end
  end
end

local function update_bindings(self, resized)
  local generation = self.relayout_gen
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    rebind(self, pane, resized)
    if self.relayout_gen ~= generation or self.plan_closed or self.destroy_requested then
      return
    end
  end
end

local function remember_geometry(self, rect)
  self.editor_rect = rect
  self.applied_rect = rect
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    local id = live_window(pane)
    if id then
      pane.last_width, pane.last_height = api.nvim_win_get_width(id), api.nvim_win_get_height(id)
    end
  end
end

local function needs_resize(self, rect, measure)
  local old = self.applied_rect
  if rect.reserved ~= old.reserved or rect.row ~= old.row then
    return true
  end
  if not measure and self.mode == "float" then
    return false
  end
  if rect.width ~= old.width or rect.height ~= old.height or rect.anchor ~= old.anchor then
    return true
  end
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    local id = live_window(pane)
    -- A background float's last measured size can itself be clamped. On
    -- return compare the live inner size with its configured size as well.
    if id and self.mode == "float" and self.tabpage == api.nvim_get_current_tabpage() then
      local cfg = api.nvim_win_get_config(id)
      if cfg.width ~= api.nvim_win_get_width(id) or cfg.height ~= api.nvim_win_get_height(id) then
        return true
      end
    end
    if
      id
      and (
        api.nvim_win_get_width(id) ~= pane.last_width
        or api.nvim_win_get_height(id) ~= pane.last_height
      )
    then
      return true
    end
  end
  return false
end

local function recover_plan(self, snapshot, rebuild, losses)
  for pane, prior in pairs(snapshot.panes) do
    -- A callback may have closed or moved the old window, or replaced its
    -- binding. Never resurrect it or write a stale view into its successor.
    if
      pane.winid and (not live_window(pane) or api.nvim_win_get_buf(pane.winid) ~= prior.bufnr)
    then
      return false
    end
    if pane.bufnr ~= prior.bufnr or pane.selection_binding ~= prior.binding then
      return false
    end
    pane.views[prior.bufnr] = prior.view
  end
  local reposition = rebuild and snapshot.orientation ~= "single"
  if not apply_plan(self, self.last_plan, snapshot.orientation, reposition, losses, true) then
    return false
  end
  self.orientation_actual, self.focused_pane = snapshot.orientation, snapshot.focus
  update_bindings(self, false)
  for _, entry in ipairs(self.last_plan) do
    restore_view(entry.pane)
  end
  if
    snapshot.window
    and not valid_win(snapshot.window)
    and api.nvim_get_current_tabpage() == self.tabpage
  then
    self:focus(snapshot.focus)
  end
  return plan_is_live(self, self.last_plan)
end

local function relayout(self, active, resized, rect, restore)
  if self.plan_closed ~= nil then
    return false
  end
  if not api.nvim_tabpage_is_valid(self.tabpage) then
    self:close()
    return false
  end
  rect = rect or available_rect(self)
  if not rect.height then
    return false
  end
  local orientation, plan, topology = choose_plan(self, rect, active, restore)
  if not plan then
    return false
  end

  local current = api.nvim_get_current_win()
  local was_focused = member(self, current) ~= nil
  local generation = self.relayout_gen
  local previous = self.orientation_actual
  local snapshot = {
    orientation = previous,
    focus = self.focused_pane,
    window = was_focused and current or nil,
    panes = {},
  }
  for _, entry in ipairs(self.last_plan) do
    local pane = entry.pane
    save_view(pane, true)
    snapshot.panes[pane] =
      { bufnr = pane.bufnr, binding = pane.selection_binding, view = pane.views[pane.bufnr] }
  end
  local rebuild = self.mode == "split"
    and orientation ~= "single"
    and (orientation ~= self.orientation_actual or not vim.deep_equal(topology, self.topology))
    and not member(self, rect.anchor)
  self.plan_closed = false
  local losses, errors = {}, {}
  local ok, applied = pcall(function()
    if not apply_plan(self, plan, orientation, rebuild, losses) or not plan_is_live(self, plan) then
      return false
    end
    self.orientation_actual = orientation
    self.focused_pane = active
    update_bindings(self, resized)
    if self.state ~= "open" or self.destroy_requested or not plan_is_live(self, plan) then
      return false
    end
    if
      was_focused
      and (not member(self, current) or restore)
      and ((orientation ~= "single" and not valid_win(current)) or api.nvim_get_current_win() == current)
      and api.nvim_get_current_tabpage() == self.tabpage
    then
      self:focus(active)
      update_bindings(self, false)
    end
    return self.state == "open" and not self.destroy_requested and plan_is_live(self, plan)
  end)
  local committed = self.state == "open" and self.relayout_gen == generation and ok and applied
  if self.state == "open" and self.relayout_gen == generation then
    if committed then
      self.plan_closed = nil
      self.topology, self.last_plan = topology, plan
      remember_geometry(self, rect)
    else
      local restored = false
      if not ok and not self.plan_closed and not self.destroy_requested then
        errors[1] = applied
        -- Restore only a live generation. Reapply the last complete plan to
        -- undo partial native resizes and retire any newly opened windows.
        self.orientation_actual = orientation
        local rolled_back, live = pcall(recover_plan, self, snapshot, rebuild, losses)
        restored = rolled_back and live
      end
      self.orientation_actual = previous
      if restored then
        self.plan_closed = nil
      elseif self.relayout_gen == generation then
        attempt(errors, self.close, self)
      end
    end
  end
  finish_losses(losses, errors)
  if errors[1] then
    error(errors[1], 0)
  end
  if not committed or self.state ~= "open" or self.relayout_gen ~= generation then
    return false
  end
  emit_orientation(self, previous)
  return self.state == "open" and self.relayout_gen == generation
end

local function stop_watching(self)
  if self.resize_augroup then
    pcall(api.nvim_del_augroup_by_id, self.resize_augroup)
    self.resize_augroup = nil
  end
  if self.resize_update then
    self.resize_update.cancel()
    self.focus_update.cancel()
    self.resize_update, self.focus_update = nil, nil
  end
end

local function close_bindings(self, errors)
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    attempt(errors, save_view, pane)
    detach(pane, errors)
  end
  stop_watching(self)
end

local function retain_buffer(bufnr, action, ...)
  local hidden = vim.bo[bufnr].bufhidden
  local retain = hidden ~= "" and hidden ~= "hide"
  if retain then
    vim.bo[bufnr].bufhidden = "hide"
  end
  local ok, err = pcall(action, ...)
  if retain and api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].bufhidden == "hide" then
    vim.bo[bufnr].bufhidden = hidden
  end
  return ok, err
end

local function hand_back_entry(self, pane, id)
  return {
    winid = id,
    handle = pane.win,
    tabpage = self.tabpage,
    retiring_bufnr = pane.bufnr,
    host_buf = self.origin and self.origin.bufnr,
    is_borrowed_code = pane_role(pane) == "code",
  }
end

local function hand_back(entry)
  local id = entry.winid
  local function can_replace()
    return valid_win(id)
      and api.nvim_win_get_buf(id) == entry.retiring_bufnr
      and not vim.wo[id].winfixbuf
  end
  entry.handle:_release_window()
  if entry.is_borrowed_code or not can_replace() then
    return
  end
  local host = api.nvim_win_get_tabpage(id) == entry.tabpage and entry.host_buf
  local host_valid = host and api.nvim_buf_is_valid(host) and not (buf.record(host) or {}).owned
  if host_valid and host == entry.retiring_bufnr then
    return
  end
  local blank
  if not host_valid then
    blank = api.nvim_create_buf(true, false)
    host = blank
  end
  if can_replace() then
    retain_buffer(entry.retiring_bufnr, api.nvim_win_set_buf, id, host)
    if can_replace() and api.nvim_buf_is_valid(host) then
      retain_buffer(entry.retiring_bufnr, api.nvim_win_call, id, function()
        vim.cmd("noautocmd keepalt buffer " .. host)
      end)
    end
  end
  if blank and #fn.win_findbuf(blank) == 0 then
    pcall(api.nvim_buf_delete, blank, { force = true })
  end
end

local function retire(self, entry)
  local id = entry.winid
  if self.retiring_winids[id] ~= entry.generation then
    return
  end
  self.retiring_winids[id] = nil
  self.retiring_windows[id] = nil
  if valid_win(id) then
    local tab = api.nvim_win_get_tabpage(id)
    -- The host may have moved the surviving split since WinClosed.
    if tab ~= entry.tabpage or (ordinary(id) and #ordinary_windows(tab) == 1) then
      pcall(hand_back, entry)
    else
      retain_buffer(api.nvim_win_get_buf(id), api.nvim_win_close, id, true)
    end
  end
  pcall(entry.handle.destroy, entry.handle)
end

local function external_close(self, closed)
  if self.expected_winids[closed] or not member(self, closed) then
    return
  end
  -- WinClosed still sees the old window. Let the active transition roll its
  -- plan back after the native call or widget hook returns.
  if self.plan_closed ~= nil then
    self.plan_closed = true
    return
  end
  if self.state ~= "open" then
    return
  end
  self.state = "closing"
  self.in_win_closed = true
  self.relayout_gen = self.relayout_gen + 1
  local closing_gen = self.relayout_gen
  local errors, retiring, handles, losses = {}, {}, {}, {}
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    local lease, keep = take_close_snapshot(pane)
    local id, handle = pane.winid, pane.win
    if valid_win(id) and api.nvim_win_get_tabpage(id) ~= self.tabpage then
      -- A moved window is now owned by the destination tab.
      attempt(errors, hand_back, hand_back_entry(self, pane, id))
      handles[#handles + 1] = handle
    elseif id and id ~= closed and valid_win(id) then
      local entry = hand_back_entry(self, pane, id)
      entry.generation = closing_gen
      handle.retiring = true
      self.retiring_winids[id] = closing_gen
      self.retiring_windows[id] = entry
      retiring[#retiring + 1] = entry
    elseif handle then
      handles[#handles + 1] = handle
    end
    close_lease(lease, keep, errors, losses)
  end
  close_bindings(self, errors)
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    pane.win, pane.winid, pane.is_visible, pane.geometry = nil, nil, false, nil
  end
  self.expected_winids = {}
  self.state = "closed"
  self.zoom = nil
  if self.on_close then
    attempt(errors, self.on_close)
  end
  self.in_win_closed = nil
  vim.schedule(function()
    local loss_errors = {}
    for _, entry in ipairs(retiring) do
      retire(self, entry)
    end
    -- Neovim still reports the closing window valid during WinClosed.
    for _, handle in ipairs(handles) do
      pcall(handle.destroy, handle)
    end
    finish_losses(losses, loss_errors)
    if self.destroy_requested then
      attempt(loss_errors, self.destroy, self)
    end
    if loss_errors[1] then
      error(loss_errors[1], 0)
    end
  end)
  if errors[1] then
    error(errors[1], 0)
  end
end

local function reconcile_close(self)
  if self.state == "open" and self.plan_closed == nil then
    for _, name in ipairs(self.pane_order) do
      local id = self.panes[name].winid
      if
        id
        and not self.expected_winids[id]
        and (not valid_win(id) or api.nvim_win_get_tabpage(id) ~= self.tabpage)
      then
        external_close(self, id)
        return true
      end
    end
  end
  return false
end

local function watch_layout(self)
  local group = api.nvim_create_augroup("DevonLayout_" .. self.registry_id, { clear = true })
  self.resize_augroup = group
  local generation = self.relayout_gen
  win._watch_close(group, function()
    if self.relayout_gen == generation then
      reconcile_close(self)
    end
  end)
  self.resize_update = win._watch_geometry(group, self.tabpage, function(id)
    return member(self, id)
      or (
        self.mode == "split"
        and valid_win(id)
        and ordinary(id)
        and api.nvim_win_get_tabpage(id) == self.tabpage
      )
  end, function(force, measure)
    if self.state == "open" and self.relayout_gen == generation and not reconcile_close(self) then
      local rect = available_rect(self)
      if rect.height and (force or needs_resize(self, rect, measure)) then
        relayout(self, self.focused_pane, true, rect)
      end
    end
  end)
  self.focus_update = guard.coalesce(function()
    if self.state == "open" and self.relayout_gen == generation then
      local active = api.nvim_get_current_win()
      for _, name in ipairs(self.pane_order) do
        local pane = self.panes[name]
        if
          pane_role(pane) ~= "code"
          and live_window(pane)
          and api.nvim_win_get_buf(pane.winid) == pane.bufnr
        then
          chrome.set_focus(pane.win, pane.winid == active)
        end
      end
    end
  end)
  api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = function()
      local pending = self.pending_open
      if pending and not pending.id and pending.handle.opening then
        pending.id = api.nvim_get_current_win()
      end
    end,
  })
  api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      local pane = member(self, api.nvim_get_current_win())
      if pane then
        self.focused_pane = pane.name
      end
      self.focus_update.trigger()
    end,
  })
  api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
      if self.state ~= "open" or self.plan_closed ~= nil or self.relayout_gen ~= generation then
        return
      end
      for _, name in ipairs(self.pane_order) do
        local pane = self.panes[name]
        local id = live_window(pane)
        if id and vim.v.event[tostring(id)] and api.nvim_win_get_height(id) == pane.last_height then
          save_view(pane)
        end
      end
    end,
  })
  api.nvim_create_autocmd("WinLeave", {
    group = group,
    callback = function()
      local pane = member(self, api.nvim_get_current_win())
      if pane then
        save_view(pane)
      end
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = group,
    nested = true, -- Keep OptionSet observable during caller teardown hooks.
    callback = function(ev)
      local id = tonumber(ev.match)
      local pending = self.pending_open
      if pending and pending.id == id and not pending.handle.opening then
        -- The window engine closed a successfully created window while
        -- unwinding an internal initialization error. Keep it recoverable.
        pending.id = nil
      end
      external_close(self, id)
    end,
  })
end

local function close_layout(self, notify)
  local errors, losses = {}, {}
  local external = self.plan_closed == true
  self.state = "closing"
  self.plan_closed = nil
  self.relayout_gen = self.relayout_gen + 1
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    local id = pane.winid
    if id then
      self.expected_winids[id] = true
    end
  end
  close_bindings(self, errors)
  for i = #self.pane_order, 1, -1 do
    local pane = self.panes[self.pane_order[i]]
    local handle = pane.win
    local id = handle and handle:winid()
    if
      id
      and valid_win(id)
      and (
        api.nvim_win_get_tabpage(id) ~= self.tabpage
        or (external and ordinary(id) and #ordinary_windows(self.tabpage) == 1)
      )
    then
      local lease, keep = take_close_snapshot(pane)
      attempt(errors, hand_back, hand_back_entry(self, pane, id))
      pcall(handle.destroy, handle)
      pane.win = nil
      pane.winid, pane.is_visible, pane.geometry = nil, false, nil
      close_lease(lease, keep, errors, losses)
    else
      close_native(self, pane, errors, losses)
    end
  end
  self.expected_winids = {}
  self.state = "closed"
  self.zoom = nil
  finish_losses(losses, errors)
  if notify and self.on_close then
    attempt(errors, self.on_close)
  end
  if self.destroy_requested then
    attempt(errors, self.destroy, self)
  end
  return errors[1]
end

function Layout:open()
  reconcile_close(self)
  assert(self.state ~= "destroyed", "cannot open destroyed DevonLayout")
  if self.destroying or self.destroy_requested then
    return false
  end
  if self.state ~= "closed" then
    return self.state == "open"
  end
  local id = api.nvim_get_current_win()
  self.tabpage = api.nvim_get_current_tabpage()
  self.origin = { anchor = ordinary(id) and id or nil }
  if self.mode == "split" then
    self.origin.anchor = split_anchor(self)
  end
  self.origin.bufnr = api.nvim_win_get_buf(self.origin.anchor or id)
  local rect = available_rect(self)
  if not rect.height then
    return false
  end
  local orientation, plan, topology = choose_plan(self, rect, self.focused_pane)
  if not plan then
    return false
  end

  self.state = "opening"
  self.relayout_gen = self.relayout_gen + 1
  local generation = self.relayout_gen
  local previous = self.orientation_actual
  self.plan_closed = false
  local ok, opened = pcall(function()
    watch_layout(self)
    if not apply_plan(self, plan, orientation, false) or not plan_is_live(self, plan) then
      return false
    end
    self.orientation_actual = orientation
    update_bindings(self, false)
    if self.destroy_requested or not plan_is_live(self, plan) then
      return false
    end
    self:focus(self.focused_pane)
    update_bindings(self, false)
    return not self.destroy_requested and plan_is_live(self, plan)
  end)
  if self.relayout_gen ~= generation then
    return false
  end
  local pane_closed = self.plan_closed
  if not ok or not opened then
    self.orientation_actual = previous
    local err = close_layout(self, false)
    if not ok and not pane_closed then
      error(opened, 0)
    end
    if err then
      error(err, 0)
    end
    return false
  end
  self.plan_closed = nil
  self.state = "open"
  self.topology, self.last_plan = topology, plan
  remember_geometry(self, rect)
  emit_orientation(self, previous)
  return self.state == "open"
end

function Layout:close()
  if self.state == "open" then
    local err = close_layout(self, true)
    if err then
      error(err, 0)
    end
  end
end

function Layout:destroy()
  if self.state == "destroyed" or self.destroying then
    return
  end
  if
    self.state == "opening"
    or self.state == "closing"
    or self.plan_closed ~= nil
    or self.in_win_closed
  then
    self.destroy_requested = true
    return
  end
  self.destroying = true
  self.destroy_requested = nil
  local errors = {}
  if self.state == "open" then
    errors[1] = close_layout(self, true)
  end
  self.state = "disposing"
  for _, entry in pairs(self.retiring_windows) do
    retire(self, entry)
  end
  local function destroy_widget(widget)
    if widget and not self.widget_destroyed[widget] then
      self.widget_destroyed[widget] = true
      attempt(errors, widget.destroy, widget)
    end
  end
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    detach(pane, errors)
    if pane.win then
      attempt(errors, pane.win.destroy, pane.win)
      pane.win = nil
    end
    pane.mapping_states = {}
    destroy_widget(pane.widget)
    destroy_widget(pane.suspended_widget)
    pane.widget, pane.suspended_widget, pane.winid, pane.is_visible = nil, nil, nil, false
  end
  for widget in pairs(self.suspended_widgets) do
    destroy_widget(widget)
  end
  self.suspended_widgets = {}
  local deletion_error, remaining
  for _, name in ipairs(self.pane_order) do
    local pane = self.panes[name]
    if pane.display_holds then
      local ok, err = pcall(buf._sync_displays, pane, nil)
      if not ok then
        remaining, deletion_error = true, deletion_error or err
      end
    end
    if pane.owned_bufnr then
      local ok, err = pcall(buf._release_owned, pane.owned_bufnr, pane)
      if ok then
        pane.owned_bufnr = nil
      else
        remaining, deletion_error = true, deletion_error or err
      end
    end
  end
  stop_watching(self)
  if not remaining then
    guard.unregister_instance(self.registry_id)
    self.registry_id = nil
    self.state = "destroyed"
    self.widget_destroyed = nil
  end
  self.listeners = {}
  self.destroying = nil
  if deletion_error or errors[1] then
    error(deletion_error or errors[1], 0)
  end
end

function Layout:is_open()
  return self.state == "open"
end

function Layout:pane(name)
  local pane = self.panes[name]
  return pane and pane.public
end

function Layout:winid(name)
  local pane = self:pane(name)
  return pane and pane:winid()
end

function Layout:focus(name)
  local pane = self.panes[name]
  if pane and pane.is_visible and live_window(pane) and pane.win:focus() then
    self.focused_pane = name
    return true
  end
  return false
end

function Layout:orientation()
  return self.orientation_actual
    or (
      self.orientation_req ~= "auto" and #self.pane_order > 1 and self.orientation_req or "single"
    )
end

local function toggle_zoom(self, name)
  if
    self.state ~= "open"
    or self.plan_closed ~= nil
    or reconcile_close(self)
    or (name ~= nil and not self.panes[name])
  then
    return false
  end
  local previous, active = self.zoom, name or self.focused_pane
  local plan, generation = self.last_plan, self.relayout_gen
  local restore
  if previous and (name == nil or name == self.focused_pane) then
    restore, active, self.zoom = previous, previous.active, nil
  elseif not previous then
    self.zoom = {
      active = self.focused_pane,
      orientation = self.orientation_actual,
      topology = self.topology,
    }
  end
  local ok, result = pcall(relayout, self, active, true, nil, restore)
  -- Listeners run after commit and may throw or close and reopen the layout.
  -- Revert only an uncommitted transition in this generation.
  if
    (not ok or not result)
    and self.state == "open"
    and self.last_plan == plan
    and self.relayout_gen == generation
  then
    self.zoom = previous
  end
  if not ok then
    error(result, 0)
  end
  return result
end

function Layout:switch_pane(name)
  if not self.panes[name] or self.state ~= "open" or reconcile_close(self) then
    return false
  end
  if self.orientation_actual == "single" and not self.panes[name].is_visible then
    if not relayout(self, name, false) then
      return false
    end
  end
  return self:focus(name)
end

function Layout:cycle_pane(step)
  step = step or 1
  assert(type(step) == "number" and step % 1 == 0, "layout pane step must be an integer")
  local index = self.panes[self.focused_pane].index
  return self:switch_pane(self.pane_order[(index - 1 + step) % #self.pane_order + 1])
end

function Layout:on(event, callback)
  vim.validate("event", event, "string")
  vim.validate("listener", callback, "function")
  assert(
    self.state ~= "destroyed" and self.state ~= "disposing",
    "cannot subscribe to destroyed DevonLayout"
  )
  local listeners = self.listeners[event] or {}
  self.listeners[event] = listeners
  local listener = { fn = callback }
  listeners[#listeners + 1] = listener
  return function()
    listener.fn = nil
    for i, registered in ipairs(listeners) do
      if registered == listener then
        table.remove(listeners, i)
        break
      end
    end
  end
end

function Pane:bufnr()
  local pane = self._pane
  if not vim.in_fast_event() and live_window(pane) then
    return pane.win:bufnr()
  end
  return pane.bufnr
end

function Pane:winid()
  return live_window(self._pane)
end

function Pane:is_visible()
  return self:winid() ~= nil
end

local function restore_original(lease)
  local layout, pane = lease.layout, lease.pane
  local function original_is_live()
    return lease_has_binding(lease, lease.orig_bufnr, lease.orig_attachment)
  end
  if not original_is_live() then
    return false
  end
  local eligible, retained_writer = can_restore_widget(lease)
  if not eligible then
    return false
  end
  if pane.binding or pane.widget or not original_is_live() then
    return false
  end

  local binding
  if not lease.was_suspended then
    pane.widget = lease.orig_widget
    if not attach(layout, pane, lease, retained_writer) then
      return false
    end
    binding = pane.binding
    if
      not binding
      or not rawequal(binding.lease, lease)
      or not original_is_live()
      or not rawequal(pane.binding, binding)
      or not binding_matches(pane, binding)
    then
      return false
    end
    if binding.right then
      update_right(pane, binding)
    end
  end
  if
    not original_is_live()
    or not rawequal(pane.binding, binding)
    or (binding and not binding_matches(pane, binding))
    or not can_restore_widget(lease, binding)
  then
    return false
  end
  api.nvim_win_call(lease.winid, function()
    fn.winrestview(lease.orig_view)
  end)
  return true
end

local function finish_takeover(lease, try_restore, errors)
  if not lease.released then
    local restored = false
    if try_restore then
      lease.phase = "restoring"
      local ok, result = pcall(restore_original, lease)
      restored = ok and result
    end
    settle_lease(lease, restored and not lease.hidden_at_release, errors, nil, restored)
  elseif not lease.disposed and not lease.layout.in_win_closed then
    -- A WinClosed nested in the swap may have queued retirement of this pane
    -- if its sibling closed. Finish that teardown before delivering the loss.
    local entry = lease.layout.retiring_windows[lease.winid]
    if entry and entry.handle == lease.window then
      attempt(errors, retire, lease.layout, entry)
    end
    if not valid_win(lease.winid) or api.nvim_win_get_buf(lease.winid) ~= lease.temp_bufnr then
      dispose_lease(lease, errors)
    end
  end
  return lease.release_result
end

function Lease:release()
  if self.released then
    return self.release_result
  end
  if self.phase ~= "active" then
    return false
  end
  local errors = {}
  local owned = false
  if valid_win(self.winid) then
    self.phase = "releasing"
    -- Restore a hidden pane in place but report the prompt's loss of visibility.
    self.hidden_at_release = api.nvim_win_get_config(self.winid).hide
    local ok, current = pcall(lease_has_binding, self, self.temp_bufnr, "owned_editable")
    owned = ok and current
    if owned then
      -- Even a refusal or error can leave the verified original displayed.
      pcall(
        self.window.set_buf,
        self.window,
        self.orig_bufnr,
        { attachment = self.orig_attachment, _preserve_chrome = true }
      )
    end
  elseif rawequal(self.pane.lease, self) then
    attempt(errors, external_close, self.layout, self.winid)
  end
  local restored = finish_takeover(self, owned, errors)
  if errors[1] then
    error(errors[1], 0)
  end
  return restored
end

-- Safe for the prompt to query while validating pending input.
function Lease:is_current()
  return self.phase == "active"
    and lease_is_live(self)
    and self.window.attachment == "owned_editable"
    and self.window.role ~= "code"
    and api.nvim_win_get_buf(self.winid) == self.temp_bufnr
end

-- make_binding() returns a fresh owned_editable scratch bufnr and an optional
-- reservation for this window. The lease owns disposal once the factory returns.
function Pane:_takeover(make_binding, on_lost)
  vim.validate("make_binding", make_binding, "function")
  optional(on_lost, "function", "on_lost")
  local layout, pane = self._layout, self._pane
  local id = assert(takeover_window(layout, pane), "pane takeover requires an open, visible pane")
  assert(not pane.lease, "pane already has a takeover lease")
  local info = attachment_info(pane)
  assert(
    is_display(info.attachment) and info.role ~= "code",
    "pane takeover requires a display pane"
  )

  local binding = pane.binding
  local lease = setmetatable({
    lease_id = {},
    layout = layout,
    pane = pane,
    window = pane.win,
    winid = id,
    orig_bufnr = info.bufnr,
    orig_attachment = info.attachment,
    orig_widget = pane.widget,
    orig_view = api.nvim_win_call(id, fn.winsaveview),
    orig_focus = { tabpage = api.nvim_get_current_tabpage(), winid = api.nvim_get_current_win() },
    on_lost = on_lost,
    was_suspended = pane.binding_suspended,
    released = false,
    phase = "starting",
  }, Lease)
  local temp, reservation = make_binding()
  lease.temp_bufnr = temp
  local record = type(temp) == "number" and temp > 0 and temp % 1 == 0 and buf.record(temp)
  assert(
    record and record.owned and record.mode == "owned_editable" and #fn.win_findbuf(temp) == 0,
    "takeover requires an owned_editable scratch buffer"
  )

  local errors = {}
  local current = attachment_info(pane)
  if
    pane.lease
    or pane.win ~= lease.window
    or takeover_window(layout, pane) ~= id
    or not rawequal(pane.binding, binding)
    or pane.widget ~= lease.orig_widget
    or current.bufnr ~= info.bufnr
    or current.attachment ~= info.attachment
    or current.role ~= info.role
  then
    settle_lease(lease, false, errors)
    error(errors[1] or "pane binding changed while creating the takeover buffer", 0)
  end

  pane.lease = lease
  if lease.orig_widget then
    pane.suspended_widget = lease.orig_widget
  end
  pane.widget = nil
  detach(pane, errors, binding)
  local ok, entered = pcall(function()
    if
      errors[1]
      or pane.binding
      or pane.widget
      or not lease_has_binding(lease, lease.orig_bufnr, lease.orig_attachment)
    then
      return false
    end
    return lease.window:set_buf(temp, {
      attachment = "owned_editable",
      _preserve_chrome = true,
      _prompt_reservation = reservation,
    }) and lease_has_binding(lease, temp, "owned_editable")
  end)
  if ok and entered then
    lease.phase = "active"
    return lease
  end
  if not ok then
    errors[1] = errors[1] or entered
  end
  finish_takeover(lease, true, errors)
  error(errors[1] or "could not take over the pane buffer", 0)
end

local function set_pane_display(self, bufnr, opts)
  local layout, pane = self._layout, self._pane
  if
    layout.destroying
    or (pane.winid and not live_window(pane))
    or layout.state == "destroyed"
    or layout.state == "disposing"
    or layout.state == "closing"
  then
    return false
  end
  optional(opts, "table", "pane buffer options")
  assert(
    not opts or opts.attachment == nil or attachments[opts.attachment],
    "invalid pane attachment"
  )
  save_view(pane)
  -- A wiped loan can leave a closed pane without a native window handle.
  -- Validate its replacement directly instead of reopening the dead buffer.
  local replacing = not pane.win and not api.nvim_buf_is_valid(pane.bufnr)
  local handle =
    make_window(layout, pane, replacing and bufnr, replacing and opts and opts.attachment)
  local old_bufnr, old_attachment, old_role = pane.bufnr, pane.attachment, pane_role(pane)
  local lease = pane.lease
  local ok, swapped = pcall(handle.set_buf, handle, bufnr, opts)
  if not ok then
    if lease and pane.win == handle and rawequal(pane.lease, lease) then
      pcall(rebind, layout, pane, false)
    end
    error(swapped, 0)
  end
  if pane.win ~= handle or not rawequal(pane.lease, lease) then
    return false
  end
  if pane.winid then
    if not sync_live_buffer(pane, lease ~= nil) or not rawequal(pane.lease, lease) then
      return false
    end
  else
    set_pane_buffer(pane, handle._bufnr, handle.attachment)
  end
  if swapped and not lease then
    pane.binding_suspended = nil
  end
  if layout.state == "open" or (layout.state == "opening" and pane.binding) then
    if
      lease
      or swapped
      or old_bufnr ~= pane.bufnr
      or old_attachment ~= pane.attachment
      or old_role ~= pane_role(pane)
    then
      rebind(layout, pane, false)
    end
    if swapped and not lease and not pane.lease and pane.win == handle and pane.is_visible then
      handle:set_chrome("left", left_chrome(layout, pane, layout.orientation_actual))
    end
  end
  return swapped
end

function Pane:set_buf(bufnr, opts)
  local pane = self._pane
  local target = bufnr == 0 and api.nvim_get_current_buf() or bufnr
  if not pane.winid or not buf._reserve_display(pane, target) then
    return set_pane_display(self, bufnr, opts)
  end
  local ok, result = pcall(set_pane_display, self, target, opts)
  -- A nested redirect or destroy may already have released this hold.
  if pane.display_holds and pane.display_holds[target] then
    if ok then
      sync_display(pane, true)
    else
      pcall(sync_display, pane, true)
    end
  end
  if not ok then
    error(result, 0)
  end
  return result
end

function Pane:mount(widget)
  local layout, pane = self._layout, self._pane
  assert(
    layout.state ~= "destroyed" and layout.state ~= "disposing",
    "cannot mount on destroyed DevonLayout"
  )
  validate_widget(widget)
  if widget == pane.widget and not pane.binding_suspended then
    return
  end
  local info = attachment_info(pane)
  local binding = pane.binding
  local outgoing = binding and binding.widget
  -- Pass an exact grant only when disposing this binding will release it.
  local releasing_writer = widget
    and widget._can_attach
    and outgoing
    and outgoing._writer_released_on_detach
    and outgoing:_writer_released_on_detach(binding.ctx)
  assert(can_attach(widget, info, releasing_writer) ~= false, "widget cannot attach to this pane")
  if not pane.lease then
    pane.binding_suspended = nil
  end
  pane.selection_binding = nil
  pane.widget = widget
  if layout.state == "open" or (layout.state == "opening" and pane.binding) then
    rebind(layout, pane, false)
  end
end

function Pane:focus()
  return self._layout:focus(self.name)
end

function Pane:scroll(delta)
  if live_window(self._pane) then
    self._pane.win:scroll(delta)
  end
end

function Pane:set_chrome(slot, fragments)
  assert(slot == "left" or slot == "center" or slot == "right", "invalid chrome slot")
  local pane = self._pane
  if pane.winid and not live_window(pane) then
    return
  end
  pane.slots[slot] = fragments
  if pane.win then
    if slot == "left" then
      fragments = left_chrome(self._layout, pane, self._layout.orientation_actual)
    elseif slot == "right" and not pane.lease then
      fragments = right_chrome(pane)
    end
    pane.win:set_chrome(slot, fragments)
  end
end

---@param spec DevonLayoutSpec
---@return DevonLayout
function M.new(spec)
  local panes, root = validate_spec(spec)
  local self = setmetatable({
    state = "closed",
    mode = spec.mode or "float",
    position = spec.position,
    client = spec.client,
    setup_opts = spec.setup_opts,
    orientation_req = spec.orientation or "auto",
    breakpoints = vim.deepcopy(spec.breakpoints or {}),
    hysteresis = spec.hysteresis or 4,
    panes = {},
    pane_order = {},
    focused_pane = panes[1].name,
    root = root,
    toggle_zoom = toggle_zoom,
    relayout_gen = 0,
    expected_winids = {},
    retiring_winids = {},
    retiring_windows = {},
    default_close = spec.close_keys == nil,
    close_specs = {},
    listeners = {},
    widget_destroyed = {},
    suspended_widgets = {},
    on_pane_rebind = spec.on_pane_rebind,
    on_close = spec.on_close,
    owned_scratch = false,
  }, Layout)

  local close_keys = spec.close_keys
  if close_keys == nil then
    close_keys = { "q" }
  end
  for _, key in ipairs(close_keys or {}) do
    self.close_specs[#self.close_specs + 1] = {
      key = key,
      desc = "Close layout",
      nowait = false,
      fn = function()
        self:close()
      end,
    }
  end

  win._construct(self, function(scratch)
    for index, pane_spec in ipairs(panes) do
      local opts = { role = pane_spec.role or "panel" }
      for _, key in ipairs(style_fields) do
        opts[key] = pane_spec[key]
        if opts[key] == nil then
          opts[key] = spec[key]
        end
      end
      local pane = {
        name = pane_spec.name,
        index = index,
        opts = opts,
        size = pane_spec.size,
        attachment_gen = 0,
        is_visible = false,
        pending_widget = pane_spec.widget,
        actions = pane_spec.actions or {},
        slots = { left = opts.title, center = opts.center, right = opts.footer },
        views = {},
        mapping_states = {},
      }
      local bufnr, attachment, owned_bufnr = pane_spec.bufnr, pane_spec.attachment
      if bufnr == nil then
        attachment = attachment or "owned_display"
        bufnr = scratch({
          _owner = pane,
          role = opts.role,
          client = self.client,
          attachment = attachment,
          filetype = pane_spec.filetype,
        })
        owned_bufnr, self.owned_scratch = bufnr, true
      else
        bufnr = bufnr == 0 and api.nvim_get_current_buf() or bufnr
        local record = buf.record(bufnr)
        attachment = (record and record.mode == "borrowed_readonly" and record.mode)
          or attachment
          or (opts.role == "code" and "borrowed_readonly")
          or (record and record.mode)
          or "lent_display"
      end
      pane.bufnr, pane.owned_bufnr, pane.attachment = bufnr, owned_bufnr, attachment
      -- A closed layout can reopen this standalone display without
      -- keeping a writer (or even a window) attached in the meantime.
      if not owned_bufnr then
        buf._sync_displays(pane, bufnr)
        if pane.display_holds then
          self.owned_scratch = true
        end
      end
      pane.public = setmetatable({ name = pane.name, _pane = pane, _layout = self }, Pane)
      self.panes[pane.name], self.pane_order[index] = pane, pane.name
      if self.destroy_requested then
        return
      end
    end
  end)
  -- A failed constructor never takes ownership of caller widgets.
  for _, pane in pairs(self.panes) do
    pane.widget, pane.pending_widget = pane.pending_widget, nil
  end
  return self
end

return M
