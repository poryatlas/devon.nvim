local chrome = require("devon.chrome")
local render = require("devon.render")
local text = require("devon.text")

local M = {}

local function validate_columns(columns)
  assert(vim.islist(columns) and #columns > 0, "table columns must be a non-empty list")
  local by_id = {}
  for _, column in ipairs(columns) do
    assert(type(column) == "table" and type(column.id) == "string", "column id must be a string")
    assert(not by_id[column.id], "duplicate table column id: " .. column.id)
    vim.validate("column title", column.title, "string")
    for _, key in ipairs({ "width", "min_width", "max_width" }) do
      local value = column[key]
      assert(
        value == nil or (type(value) == "number" and value >= 0 and value % 1 == 0),
        "table column " .. key .. " must be a nonnegative integer"
      )
    end
    local priority, flex = column.priority, column.flex
    assert(
      priority == nil or (type(priority) == "number" and priority % 1 == 0),
      "table column priority must be an integer"
    )
    assert(
      flex == nil or (type(flex) == "number" and flex >= 0 and flex < math.huge),
      "table column flex must be a finite nonnegative number"
    )
    assert(
      column.align == nil or column.align == "left" or column.align == "right",
      "table column align must be left or right"
    )
    by_id[column.id] = column
  end
  return by_id
end

local function validate_row(row)
  vim.validate("table row cells", row.cells, "table")
  for id, cell in pairs(row.cells) do
    vim.validate("table cell column id", id, "string")
    if type(cell) ~= "string" then
      assert(type(cell) == "table" and type(cell.text) == "string", "table cell must contain text")
      assert(
        cell.align == nil or cell.align == "left" or cell.align == "right",
        "table cell align must be left or right"
      )
    end
  end
end

local function cell_text(cell)
  if type(cell) == "table" then
    return cell.text
  end
  return cell or ""
end

local function cell_alignment(cell, column_align)
  return (type(cell) == "table" and cell.align) or column_align or "left"
end

local function highlight_stack(base, cell, semantic)
  local groups = {}
  for _, hl in ipairs({ base or false, cell or false, semantic or false }) do
    if type(hl) == "table" then
      vim.list_extend(groups, hl)
    elseif hl then
      groups[#groups + 1] = hl
    end
  end
  if #groups > 1 then
    return groups
  end
  return groups[1]
end

local function measure_columns(columns, rows, show_header)
  local raw_widths, title_widths = {}, {}
  for _, column in ipairs(columns) do
    local title_width = text.display_width(text.normalize(column.title))
    local widest = show_header and title_width or 0
    if not column.width then
      for _, row in ipairs(rows) do
        local value = text.normalize(cell_text(row.cells[column.id]))
        widest = math.max(widest, text.display_width(value))
      end
    end
    raw_widths[column.id], title_widths[column.id] = widest, title_width
  end
  return raw_widths, title_widths
end

local function append_cell(fragments, cell, width, column_align, base, icons, has_next)
  local align = cell_alignment(cell, column_align)
  local hl = type(cell) == "table" and cell.hl or nil
  local fitted = text.fit({ { cell_text(cell), highlight_stack(base, hl) } }, width, {
    icons = icons,
    truncate_hl = highlight_stack(base, hl, "DevonDim"),
  })
  local parts = {}
  for i, fragment in ipairs(fitted) do
    parts[i] = fragment[1]
  end
  local padding = width - text.display_width(table.concat(parts))
  if padding > 0 and align == "right" then
    fragments[#fragments + 1] = { string.rep(" ", padding), base }
  end
  vim.list_extend(fragments, fitted)
  if padding > 0 and align ~= "right" and has_next then
    fragments[#fragments + 1] = { string.rep(" ", padding), base }
  end
end

local function compile_row(layout, row, separator, icons)
  local fragments = {}
  local base = row and row.hl
  if not row then
    base = "DevonHeader"
  end
  local separator_hl = row and highlight_stack(base, nil, "DevonDim") or base
  for i, column in ipairs(layout.visible) do
    if i > 1 then
      fragments[#fragments + 1] = { separator, separator_hl }
    end
    local value = column.title
    if row then
      value = row.cells[column.id]
    end
    append_cell(
      fragments,
      value,
      layout.widths[column.id],
      column.align,
      base,
      icons,
      i < #layout.visible
    )
  end
  for i = #fragments, 1, -1 do
    local trimmed = fragments[i][1]:gsub(" +$", "")
    if trimmed ~= "" then
      fragments[i][1] = trimmed
      break
    end
    fragments[i] = nil
  end
  return text.compile(fragments, { id = row and row.id })
end

local function same_row_layout(columns, rows, previous)
  if #rows ~= #previous then
    return false
  end
  for i, row in ipairs(rows) do
    local old = previous[i]
    if row.id ~= old.id then
      return false
    end
    for _, column in ipairs(columns) do
      local cell, old_cell = row.cells[column.id], old.cells[column.id]
      if
        cell_text(cell) ~= cell_text(old_cell)
        or cell_alignment(cell, column.align) ~= cell_alignment(old_cell, column.align)
      then
        return false
      end
    end
  end
  return true
end

local function table_document(columns, show_header)
  local layout, previous
  return function(dataset, context)
    if #dataset.ordered_inputs == 0 then
      previous = nil
      return { lines = {} }, 0
    end
    local separator = " " .. context.icons.separator .. " "
    local gap = text.display_width(separator)
    local ambiwidth, cellwidths = vim.o.ambiwidth, vim.fn.getcellwidths()
    -- Single-cell edits retain visible_ids. They and highlight-only renders
    -- reuse the current fit so neighboring rows and marks stay in place.
    if
      not previous
      or context.width ~= previous.width
      or gap ~= previous.gap
      or ambiwidth ~= previous.ambiwidth
      or not vim.deep_equal(cellwidths, previous.cellwidths)
      or (
        dataset.visible_ids ~= previous.visible_ids
        and not same_row_layout(columns, dataset.ordered_inputs, previous.rows)
      )
    then
      local widths, titles = measure_columns(columns, dataset.ordered_inputs, show_header)
      layout = render.allocate_columns(
        columns,
        widths,
        context.width,
        { gap = gap, title_widths = titles }
      )
    end
    previous = {
      visible_ids = dataset.visible_ids,
      rows = dataset.ordered_inputs,
      width = context.width,
      gap = gap,
      ambiwidth = ambiwidth,
      cellwidths = cellwidths,
    }
    local lines = {}
    if show_header then
      lines[1] = compile_row(layout, nil, separator, context.icons)
    end
    for _, row in ipairs(dataset.ordered_inputs) do
      lines[#lines + 1] = compile_row(layout, row, separator, context.icons)
    end
    return { lines = lines }, layout.hidden_count
  end
end

---@param opts DevonTableOpts
---@return DevonTable
function M.new(opts)
  vim.validate("table options", opts, "table")
  vim.validate("table show_header", opts.show_header, "boolean", true)
  vim.validate("table on_cursor", opts.on_cursor, "function", true)
  local columns = vim.deepcopy(opts.columns)
  local columns_by_id = validate_columns(columns)
  local raw_opts =
    { icons = opts.icons, highlights = opts.highlights, setup_opts = opts.setup_opts }
  local widget = render._new_row_engine({
    kind = "table",
    opts = opts,
    validate_item = validate_row,
    build_doc = table_document(columns, opts.show_header ~= false),
    raw_chrome = function(winid, bufnr, owner)
      return chrome._bind_right(winid, bufnr, owner, raw_opts)
    end,
  })

  function widget:update_cell(id, col_id, cell)
    assert(columns_by_id[col_id], "unknown table column id: " .. tostring(col_id))
    local row = assert(self:get(id), "unknown table row id: " .. tostring(id))
    assert(cell ~= nil, "table cell must contain text")
    local cells = vim.tbl_extend("force", {}, row.cells, { [col_id] = cell })
    self:_replace_row(vim.tbl_extend("force", {}, row, { cells = cells }))
  end

  return widget
end

return M
