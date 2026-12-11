local render = require("devon.render")
local text = require("devon.text")

local M = {}

local function stack_highlights(base, override)
  if not base or not override then
    return override or base
  end
  local groups = vim.list_extend({}, type(base) == "table" and base or { base })
  return vim.list_extend(groups, type(override) == "table" and override or { override })
end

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

local function tree_document(formatter, indent)
  return function(dataset, context)
    local icons = context.icons
    local guide, guide_width = indent_guide(context, indent)
    local max_guides = guide_width > 0 and math.ceil(context.width / guide_width) or 0
    local lines = {}
    local function append(nodes, depth)
      for _, node in ipairs(nodes) do
        local branch = node.children and #node.children > 0
        local expanded = dataset.expanded_by_id[node.id]
        local twistie = branch and (expanded and icons.expanded or icons.collapsed) or icons.leaf
        local prefix = string.rep(guide, math.min(depth, max_guides)) .. twistie .. " "
        local prefix_hl = stack_highlights(node.hl, "DevonDim")
        local fragments = { { prefix, prefix_hl } }
        vim.list_extend(fragments, formatted_label(node, formatter, depth, expanded, context))
        local fitted =
          text.fit(fragments, context.width, { icons = icons, truncate_hl = prefix_hl })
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
        if branch and expanded then
          append(node.children, depth + 1)
        end
      end
    end
    append(dataset.ordered_inputs, 0)
    return { lines = lines }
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
  local widget = render._new_row_engine({
    kind = "tree",
    opts = opts,
    validate_item = function(node)
      vim.validate("tree node label", node.label, "string")
    end,
    build_doc = tree_document(opts.format_node, indent),
  })

  function widget:toggle(id)
    self:_set_expanded(id)
  end

  function widget:expand(id)
    self:_set_expanded(id, true)
  end

  function widget:collapse(id)
    self:_set_expanded(id, false)
  end

  return widget
end

return M
