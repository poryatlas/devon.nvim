local guard = require("devon.guard")
local render = require("devon.render")
local text = require("devon.text")

local M = {}

local stack_highlights = render._highlight_stack

local function formatted_label(node, formatter, depth, expanded, context)
  if not formatter then
    return { { node.label, node.hl } }
  end
  local result = formatter(node, {
    depth = depth,
    expanded = expanded,
    marked = false,
    width = context.width,
    icons = context.icons,
  })
  if type(result) == "string" then
    return { { result, node.hl } }
  end
  assert(vim.islist(result), "tree format_node must return a string or a fragment list")
  if not node.hl then
    return result
  end
  local fragments = {}
  for i, fragment in ipairs(result) do
    if type(fragment) == "string" then
      fragments[i] = { fragment, node.hl }
    else
      local styled = vim.tbl_extend("force", {}, fragment)
      styled[2] = stack_highlights(node.hl, fragment[2])
      fragments[i] = styled
    end
  end
  return fragments
end

local function indent_guide(context, indent)
  local guide = context.icons.indent_guide
  local width = text.display_width(guide)
  indent = math.min(indent or width, context.width)
  if width > indent then
    guide = text.fit({ guide }, indent, { truncate = "" })[1] or ""
    width = text.display_width(guide)
  end
  return guide .. string.rep(" ", indent - width), indent
end

local function allocate(dataset, context, columns, separator)
  if not columns then
    return { visible = {}, widths = { [1] = context.width }, hidden_count = 0 }
  end
  local widths, titles = {}, {}
  for i = 2, #columns do
    local column = columns[i]
    local id = column.id
    titles[id] = text.display_width(text.normalize(column.title))
    if not column.width then
      local widest = 0
      for node_id in pairs(dataset.visible_ids) do
        local values = dataset.items_by_id[node_id].columns
        local cell = values and values[id]
        if cell then
          local value = type(cell) == "string" and cell or cell.text
          widest = math.max(widest, text.display_width(text.normalize(value)))
        end
      end
      widths[id] = widest
    end
  end
  return render.allocate_columns(columns, widths, context.width, {
    gap = text.display_width(separator),
    title_widths = titles,
  })
end

local function tree_document(opts, columns, requests)
  local formatter, indent = opts.format_node, opts.indent
  return function(dataset, context)
    local icons = context.icons
    local guide, guide_width = indent_guide(context, indent)
    local separator = " " .. icons.separator .. " "
    local layout = allocate(dataset, context, columns, separator)
    local width = layout.widths[1] or 0
    local lines = {}
    local function append(nodes, depth)
      local narrow = depth * guide_width * 5 > 2 * context.width
      local step = narrow and " " or guide
      local indentation = string.rep(step, guide_width > 0 and math.min(depth, width) or 0)
      for _, node in ipairs(nodes) do
        local branch = (node.children and #node.children > 0) or (requests and node.has_children)
        local expanded = dataset.expanded_by_id[node.id]
        local twistie = branch and (expanded and icons.expanded or icons.collapsed) or icons.leaf
        local prefix = indentation .. twistie .. " "
        if text.display_width(prefix) >= width then
          prefix = text.fit({ prefix }, math.max(width - 1, 0), { truncate = "" })[1] or ""
        end
        local prefix_hl = stack_highlights(node.hl, "DevonDim")
        local fragments = { { prefix, prefix_hl } }
        local request = requests and requests[node.id]
        if request and request.failed then
          fragments[#fragments + 1] = { "[error] ", stack_highlights(node.hl, "DevonError") }
        end
        vim.list_extend(fragments, formatted_label(node, formatter, depth, expanded, context))
        local fitted = text.fit(fragments, width, { icons = icons, truncate_hl = prefix_hl })
        if #layout.visible > 1 then
          local padding = width - text.display_width(text.compile(fitted).text)
          if padding > 0 then
            fitted[#fitted + 1] = { string.rep(" ", padding), node.hl }
          end
          for i = 2, #layout.visible do
            local column = layout.visible[i]
            fitted[#fitted + 1] = { separator, prefix_hl }
            render._append_cell(
              fitted,
              node.columns and node.columns[column.id],
              layout.widths[column.id],
              column.align or "right",
              node.hl,
              icons,
              i < #layout.visible
            )
          end
        end
        local line = text.compile(fitted, { id = node.id, depth = depth })
        line.text = line.text:gsub(" +$", "")
        for i = #line.spans, 1, -1 do
          local span = line.spans[i]
          if span[1] < #line.text then
            span[2] = math.min(span[2], #line.text)
            break
          end
          line.spans[i] = nil
        end
        lines[#lines + 1] = line
        if node.children and expanded then
          append(node.children, depth + 1)
        end
      end
    end
    append(dataset.ordered_inputs, 0)
    return { lines = lines }, layout.hidden_count
  end
end

local function validate_cells(cells, declared)
  vim.validate("tree columns", cells, "table")
  for id, cell in pairs(cells) do
    assert(declared[id], "unknown tree column id: " .. tostring(id))
    render._validate_cell(cell, "tree")
  end
end

local function install_patch(widget, declared)
  local allowed = { label = true, columns = true, hl = true, data = true }
  function widget:update_node(id, patch)
    local current = assert(self:get(id), "unknown tree node id: " .. tostring(id))
    vim.validate("tree patch", patch, "table")
    for key in pairs(patch) do
      assert(allowed[key], "invalid tree patch field: " .. tostring(key))
    end
    local next_node = vim.tbl_extend("force", {}, current, patch)
    if patch.columns ~= nil then
      validate_cells(patch.columns, declared)
      next_node.columns = vim.tbl_extend("force", {}, current.columns or {}, patch.columns)
    end
    local dataset = self:_prepare_node(next_node)
    if dataset then
      self:_accept(dataset)
    elseif type(patch.data) == "table" then
      self:_refresh_payload()
    end
  end
end

-- A live branch owns its guard and at most one deferred start or reply.
-- Retiring it drops the guard too, even if backend IDs keep changing.
local function install_loader(widget, requests, load)
  local function needed(dataset, id)
    local node = dataset.items_by_id[id]
    return node
      and node.has_children
      and not node.children
      and dataset.expanded_by_id[id]
      and dataset.visible_ids[id]
  end

  local function start(id)
    local request = requests[id] or { instance = widget.dataset.instances[id], guard = guard.new() }
    local token = request.guard:next()
    request.failed, request.settled = nil, nil
    requests[id] = request
    request.delivery = guard._outside_textlock(function(work)
      if request.guard:is_current(token) then
        work()
      end
    end)
    local function done(children)
      if request.settled or not request.guard:is_current(token) then
        return
      end
      request.settled = true
      if children ~= nil then
        local ok, snapshot = pcall(widget._snapshot_children, widget, id, children)
        children = ok and snapshot or nil
      end
      if not request.guard:is_current(token) then
        return
      end
      request.delivery.run(function()
        local current = widget.dataset
        if
          requests[id] ~= request
          or request.instance ~= current.instances[id]
          or not needed(current, id)
        then
          return
        end
        local ok, dataset
        if children ~= nil then
          ok, dataset = pcall(widget._prepare_node, widget, current.items_by_id[id], children)
        end
        if not request.guard:is_current(token) then
          return
        end
        if not ok or not dataset or current ~= widget.dataset then
          request.failed = true
          widget:_request_paint()
          return
        end
        request.guard:cancel()
        requests[id] = nil
        widget:_accept(dataset)
      end)
    end
    request.delivery.run(function()
      local ok = pcall(load, id, done)
      if not ok then
        done(nil)
      end
    end)
  end

  -- Revoke before observers can re-expand a just-collapsed branch.
  widget.adapter.invalidate_requests = function(current)
    for id, request in pairs(requests) do
      if request.instance ~= current.instances[id] or not needed(current, id) then
        request.guard:cancel()
        request.delivery.cancel()
        requests[id] = nil
      end
    end
  end

  local scanning = false
  widget:_on_model_change(function()
    -- Drain iteratively so synchronous replies cannot exhaust the Lua stack.
    local current
    if scanning then
      return
    end
    scanning = true
    repeat
      current = widget.dataset
      for id in pairs(current.visible_ids) do
        if current ~= widget.dataset then
          break
        end
        if not requests[id] and needed(current, id) then
          start(id)
        end
      end
    until current == widget.dataset
    scanning = false
  end)

  return function(id)
    if requests[id] and requests[id].failed then
      widget:_request_paint()
      start(id)
    end
  end
end

---@param opts? DevonTreeOpts
---@return DevonTree
function M.new(opts)
  vim.validate("tree options", opts, "table", true)
  opts = opts or {}
  vim.validate("tree format_node", opts.format_node, "function", true)
  vim.validate("tree on_cursor", opts.on_cursor, "function", true)
  local indent = opts.indent
  assert(
    indent == nil or (type(indent) == "number" and indent >= 0 and indent % 1 == 0),
    "tree indent must be a nonnegative integer"
  )
  local columns, declared, requests
  vim.validate("tree on_expand", opts.on_expand, "function", true)
  if opts.on_expand then
    requests = {}
  end
  if opts.columns ~= nil then
    columns = vim.deepcopy(opts.columns)
    declared = render._validate_columns(columns, "tree")
    -- String column IDs cannot collide with the allocator's numeric key.
    table.insert(columns, 1, { min_width = 1, flex = 1 })
  end
  local widget = render._new_row_engine({
    kind = "tree",
    opts = opts,
    lazy = requests ~= nil,
    validate_item = function(node)
      vim.validate("tree node label", node.label, "string")
      assert(render._valid_utf8(node.label), "invalid tree label")
      if node.hl ~= nil then
        render._check_highlight(node.hl)
      end
      if declared and node.columns ~= nil then
        validate_cells(node.columns, declared)
      end
      if requests then
        vim.validate("tree has_children", node.has_children, "boolean", true)
        assert(
          node.load_key == nil or (type(node.load_key) == "string" and node.load_key ~= ""),
          "tree load_key must be a nonempty string"
        )
      end
    end,
    build_doc = tree_document(opts, columns, requests),
    raw_chrome = columns and function(winid, bufnr, owner)
      return require("devon.chrome")._bind_right(winid, bufnr, owner, opts)
    end,
  })
  install_patch(widget, declared or {})
  local retry = requests and install_loader(widget, requests, opts.on_expand)

  function widget:toggle(id)
    self:_set_expanded(id)
  end

  function widget:expand(id)
    if id == nil then
      id = self:current_id()
    end
    if retry and self.dataset.expanded_by_id[id] then
      retry(id)
      return
    end
    self:_set_expanded(id, true)
  end

  function widget:collapse(id)
    self:_set_expanded(id, false)
  end

  return widget
end

return M
