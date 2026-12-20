local api, fn = vim.api, vim.fn
if arg[1] then
  vim.o.runtimepath = assert(arg[2], "child runtimepath required")
end
local devon = require("devon")
local table_widget = require("devon.table")
local tree_widget = require("devon.tree")
local buf, render = devon.buf, devon.render
local cases = {}

local function expect(expected, actual, label)
  if not vim.deep_equal(expected, actual) then
    error(
      ("%s\nexpected %s\nactual   %s"):format(label, vim.inspect(expected), vim.inspect(actual)),
      2
    )
  end
end

local function expect_error(work, reason)
  local ok, err = pcall(work)
  assert(not ok and tostring(err):find(reason, 1, true), tostring(err))
end

local function with_apply(replace, work)
  local original = render._apply_internal
  render._apply_internal = replace(original)
  local ok, err = xpcall(work, debug.traceback)
  render._apply_internal = original
  if not ok then
    error(err, 0)
  end
end

local function checkpoint()
  local reached = false
  vim.schedule(function()
    reached = true
  end)
  assert(
    vim.wait(1000, function()
      return reached
    end, 1),
    "scheduled checkpoint did not run"
  )
end

local function drain(widget)
  assert(
    vim.wait(1000, function()
      return not (widget.paint_pending or widget.pending_recovery or widget.cursor_pending)
    end, 1),
    "row widget work did not drain"
  )
  checkpoint()
end

local function lines(bufnr)
  return api.nvim_buf_get_lines(bufnr, 0, -1, true)
end

local function tick(bufnr)
  return api.nvim_buf_get_changedtick(bufnr)
end

local function caller_buffer(contents)
  local bufnr = api.nvim_create_buf(false, false)
  api.nvim_buf_set_lines(bufnr, 0, -1, true, contents or { "caller text" })
  return bufnr
end

local function window(bufnr, width, row, extra)
  return api.nvim_open_win(
    bufnr,
    false,
    vim.tbl_extend("force", {
      relative = "editor",
      row = row,
      col = 0,
      width = width,
      height = 8,
      border = "none",
    }, extra or {})
  )
end

local function view(winid, row, top)
  return api.nvim_win_call(winid, function()
    if row then
      fn.winrestview({ lnum = row, topline = top, col = 0 })
    end
    return fn.winsaveview()
  end)
end

local function offset(winid)
  local saved = view(winid)
  return saved.lnum - saved.topline
end

local function context(bufnr, winid, set_right_chrome)
  local dispose = devon.guard.token()
  return {
    pane = "rows",
    bufnr = bufnr,
    winid = winid,
    role = "panel",
    attachment = "lent_display",
    generation = 1,
    on_dispose = function(callback)
      return dispose:on_cancel(callback)
    end,
    _set_right_chrome = set_right_chrome,
  },
    dispose
end

local function row(id, label, data)
  return { id = id, cells = { label = label }, data = data }
end

local function small_table(opts)
  return table_widget.new(vim.tbl_extend("force", {
    show_header = false,
    columns = { { id = "label", title = "Label" } },
  }, opts or {}))
end

local function marks(bufnr, ns)
  return api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
end

local function footer_text(winid)
  local parts = {}
  for i, chunk in ipairs(api.nvim_win_get_config(winid).footer or {}) do
    parts[i] = chunk[1]
  end
  return table.concat(parts)
end

dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/follow.lua")(cases, "selection")

function cases.table_rejects_invalid_cell_before_acceptance()
  local widget = small_table()
  widget:render({ row("valid", "unchanged") })
  for _, cell in ipairs({ string.char(255), { text = "bad", hl = "bad name" } }) do
    assert(not pcall(widget.update_cell, widget, "valid", "label", cell))
    assert(not pcall(widget.render, widget, { row("valid", cell) }))
    expect("unchanged", widget:get("valid").cells.label, "invalid cell cannot replace model")
  end
  widget:destroy()
end

function cases.table_edits_preserve_unrelated_lines_and_marks()
  local widget = table_widget.new({
    columns = {
      { id = "label", title = "Label", width = 14 },
      { id = "status", title = "Status", max_width = 24 },
      { id = "detail", title = "Detail", flex = 1 },
    },
  })
  local rows = {}
  for i = 1, 500 do
    rows[i] =
      { id = tostring(i), cells = { label = "条目 " .. i, status = "ok", detail = "note" } }
  end
  widget:render(rows)
  widget:mount(api.nvim_get_current_win())
  local bufnr = api.nvim_get_current_buf()
  drain(widget)
  local before, before_tick = lines(bufnr), tick(bufnr)
  expect(501, #before, "500 real rows and one header")
  expect(false, vim.bo[bufnr].modifiable, "owned data buffers remain read-only")
  local source = widget:selection_source()
  expect(nil, source.id_at(1), "header has no selectable ID")
  expect(nil, source.item_at(1), "header has no selectable item")
  expect("DevonHeader", marks(bufnr, widget.ns)[1][4].hl_group, "header uses the semantic token")

  api.nvim_buf_set_mark(bufnr, "a", 10, 1, {})
  local external = api.nvim_create_namespace("")
  api.nvim_buf_set_extmark(bufnr, external, 9, 0, { end_col = 3, hl_group = "Comment" })
  local external_marks = marks(bufnr, external)
  local writes = {}
  api.nvim_buf_attach(bufnr, false, {
    on_lines = function(_, _, _, first, last, new_last)
      writes[#writes + 1] = { first, last, new_last }
    end,
  })
  widget:render(vim.deepcopy(rows))
  drain(widget)
  expect(before_tick, tick(bufnr), "500-row no-op keeps changedtick")
  expect({}, writes, "500-row no-op writes no text")

  local raw_status = "ready with additional details"
  widget:batch(function()
    widget:update_cell("250", "status", "queued twice")
    widget:update_cell("250", "status", raw_status)
    expect(raw_status, widget:get("250").cells.status, "batched cell changes publish synchronously")
    checkpoint()
    expect({}, writes, "a batch does not paint while its callback runs")
  end)
  drain(widget)
  expect({ { 250, 251, 251 } }, writes, "changing an auto-width cell patches only its own row")
  local after = lines(bufnr)
  assert(after[251] ~= before[251], "cell changed on its own row")
  after[251] = before[251]
  expect(before, after, "an individual cell update leaves every other line intact")
  expect("ok", rows[250].cells.status, "cell update keeps caller row unchanged")

  before_tick = tick(bufnr)
  widget:update_cell("250", "status", { text = raw_status, hl = "DevonOk" })
  drain(widget)
  expect(before_tick, tick(bufnr), "highlight-only edit keeps changedtick")
  expect({ { 250, 251, 251 } }, writes, "highlight-only edit makes no additional text writes")
  local updated = vim.deepcopy(rows)
  updated[250].cells.status = { text = raw_status, hl = "DevonInfo" }
  widget:render(updated)
  drain(widget)
  expect(before_tick, tick(bufnr), "a highlight-only dataset refresh retains the column fit")
  expect({ { 250, 251, 251 } }, writes, "a highlight-only dataset refresh makes no text writes")
  expect({ 10, 1 }, api.nvim_buf_get_mark(bufnr, "a"), "named mark survives both edits")
  expect(external_marks, marks(bufnr, external), "external marks survive both edits")

  local version = widget.input_version
  expect_error(function()
    widget:render({ rows[1], rows[1] })
  end, "duplicate")
  expect_error(function()
    widget:update_cell("missing", "status", "unknown row")
  end, "row")
  expect_error(function()
    widget:update_cell("250", "missing", "unknown column")
  end, "column")
  drain(widget)
  expect(version, widget.input_version, "invalid edits cannot publish a dataset")
  expect(before_tick, tick(bufnr), "invalid edits make no text writes")
  widget:destroy()
  expect(false, api.nvim_buf_is_valid(bufnr), "owned scratch is destroyed")
end

function cases.complete_dataset_remeasures_after_a_single_cell_edit()
  local winid = api.nvim_get_current_win()
  local opts = {
    columns = {
      { id = "job", title = "Job", width = 4 },
      { id = "result", title = "R", flex = 0 },
    },
  }
  local rows = {
    { id = "a", cells = { job = "job", result = "1" } },
    { id = "b", cells = { job = "next", result = "2" } },
  }
  local widget = table_widget.new(opts)
  widget:mount(winid)
  widget:render(rows)
  drain(widget)
  local bufnr = api.nvim_win_get_buf(winid)
  local before = lines(bufnr)
  widget:update_cell("a", "result", "123456789")
  drain(widget)
  local edited = lines(bufnr)
  expect(before[1], edited[1], "header stays in place during a single edit")
  expect(before[3], edited[3], "neighbor stays in place during a single edit")
  assert(edited[2] ~= before[2] and not edited[2]:find("123456789", 1, true))

  rows[1].cells.result = "123456789"
  rows[3] = { id = "c", cells = { job = "last", result = "3" } }
  widget:render(rows)
  drain(widget)
  local refreshed = lines(bufnr)
  assert(refreshed[2]:find("123456789", 1, true), "full render must use the new natural width")
  widget:destroy()
  local fresh = table_widget.new(opts)
  fresh:mount(winid)
  rows[1].data = {}
  local payload = setmetatable({ rows[1].data }, { __mode = "v" })
  fresh:render(rows)
  drain(fresh)
  expect(refreshed, lines(api.nvim_win_get_buf(winid)), "same dataset has the same full layout")
  fresh:destroy()
  rows[1].data = nil
  if jit then
    -- Discard temporary references from compiled traces before checking ownership.
    jit.flush()
  end
  collectgarbage("collect")
  expect(nil, payload[1], "destroy releases the backend payload held by the last paint")
end

function cases.complete_dataset_remeasures_after_alignment_changes()
  local winid = api.nvim_get_current_win()
  local opts = {
    columns = {
      { id = "job", title = "Job", width = 4 },
      { id = "result", title = "R", flex = 0 },
    },
  }
  local rows = {
    { id = "a", cells = { job = "a", result = "1" } },
    { id = "b", cells = { job = "b", result = "2" } },
  }
  local widget = table_widget.new(opts)
  widget:mount(winid)
  widget:render(rows)
  drain(widget)
  local bufnr = api.nvim_win_get_buf(winid)
  local before = lines(bufnr)
  rows[1].cells.result = "123456789"
  widget:update_cell("a", "result", rows[1].cells.result)
  drain(widget)
  local edited = lines(bufnr)
  expect(before[3], edited[3], "isolated edit preserves the neighboring row")
  assert(not edited[2]:find(rows[1].cells.result, 1, true), "cell edit must retain the old fit")

  local after_edit = tick(bufnr)
  rows[2].cells.job = { text = "b", align = "left", hl = "DevonInfo" }
  widget:render(rows)
  drain(widget)
  expect(after_edit, tick(bufnr), "equivalent alignment and new highlight keep the fit")

  rows[2].cells.job.align = "right"
  widget:render(rows)
  drain(widget)
  local aligned = lines(bufnr)
  assert(aligned[2]:find(rows[1].cells.result, 1, true), "changed alignment must refit the table")
  assert(aligned[3]:find("   b", 1, true), "the short cell is right-aligned")
  widget:destroy()

  local fresh = table_widget.new(opts)
  fresh:mount(winid)
  fresh:render(rows)
  drain(fresh)
  expect(lines(api.nvim_win_get_buf(winid)), aligned, "complete render matches a fresh table")
  fresh:destroy()
end

function cases.empty_ready_table_clears_header_selection_and_hint()
  local bufnr = caller_buffer()
  local winid = window(bufnr, 30, 0)
  local widget = table_widget.new({
    columns = {
      { id = "label", title = "Label", width = 20 },
      { id = "detail", title = "Detail", width = 20 },
    },
  })
  local hint
  widget:attach(context(bufnr, winid, function(value)
    hint = value
  end))
  local rows = { row("1", "build") }
  for _, data in ipairs({ {}, rows, {}, rows }) do
    widget:render(data)
    drain(widget)
    if #data == 0 then
      expect({ "" }, lines(bufnr), "empty ready table has no header or data")
      expect(nil, widget:current_id(winid), "empty ready table has no current ID")
      expect(nil, widget:selection_source().id_at(2), "old data row has no selection")
      expect(nil, hint, "empty table withdraws the hidden-column hint")
    else
      expect({ " Label", " build" }, lines(bufnr), "repopulated table shows the header and data")
      assert(widget:select_by_id("1", winid))
      expect("1", widget:current_id(winid), "repopulated row is selectable")
      expect({ { "+1 cols", "DevonDim" } }, hint, "repopulated table reports its hidden column")
    end
  end
  widget:destroy()
  api.nvim_win_close(winid, true)
end

function cases.table_highlight_order_and_normalized_byte_spans()
  local widget = table_widget.new({
    show_header = false,
    icons = { separator = "|", truncate = ">" },
    padding = 1,
    columns = {
      { id = "label", title = "Label", width = 5 },
      { id = "count", title = "Count", width = 5, align = "right" },
    },
  })
  local raw, payload = "界é\t得\r\n后\0", {}
  widget:mount(api.nvim_get_current_win())
  local bufnr = api.nvim_get_current_buf()
  local painted
  with_apply(function(original)
    return function(target, ns, doc, ...)
      painted = doc
      return original(target, ns, doc, ...)
    end
  end, function()
    widget:render({
      {
        id = "one",
        data = payload,
        hl = { "DevonMuted", "DevonWarn" },
        cells = { label = { text = raw, hl = { "DevonOk", "DevonMatch" } }, count = "42" },
      },
    })
    drain(widget)
  end)
  expect(
    { " 界é > |    42" },
    lines(bufnr),
    "normalized CJK fits its cell and numbers align right"
  )
  expect(raw, widget:get("one").cells.label.text, "get retains raw multibyte and control bytes")
  assert(rawequal(payload, widget:get("one").data), "opaque data is retained")
  local buffer_marks = marks(bufnr, widget.ns)
  expect(1, buffer_marks[1][3], "cell starts after the leading padding in UTF-8 bytes")
  expect(7, buffer_marks[1][4].end_col, "cell ends after the normalized text and before truncation")
  expect(
    { "DevonMuted", "DevonWarn", "DevonOk", "DevonMatch" },
    painted.lines[1].spans[1].hl,
    "row base, cell highlight and semantic override are stacked on the same byte range"
  )
  expect("DevonMatch", buffer_marks[1][4].hl_group, "Neovim reports the final group in the stack")
  expect(7, buffer_marks[2][3], "truncation starts on the next byte boundary")
  expect(8, buffer_marks[2][4].end_col, "truncation span ends before the separator")
  expect("DevonDim", buffer_marks[2][4].hl_group, "truncation uses a semantic override")
  widget:destroy()
end

function cases.actions_follow_shared_rows_and_window_priority()
  local bufnr = caller_buffer()
  local widget = table_widget.new({
    bufnr = bufnr,
    attachment = "lent_display",
    show_header = false,
    columns = { { id = "label", title = "Label", width = 16 } },
  })
  local first, second = window(bufnr, 40, 1), window(bufnr, 40, 12)
  widget:attach(context(bufnr, first))
  widget:attach(context(bufnr, second))
  widget:render({ row("a", "First"), row("b", "Second") })
  drain(widget)
  local seen = {}
  local function attach(name, winid)
    return devon.actions.attach(bufnr, {
      {
        key = "zI",
        fn = function(ctx)
          seen[#seen + 1] = { name, ctx.winid, ctx.id }
        end,
      },
    }, { winid = winid, source = widget:selection_source(), help_key = false })
  end
  local fallback, left, right = attach("fallback"), attach("left", first), attach("right", second)
  local function inspect(winid, name, id)
    api.nvim_set_current_win(winid)
    local before = #seen
    api.nvim_feedkeys("zI", "mx", false)
    expect(before + 1, #seen, "one action per key")
    expect({ name, winid, id }, seen[#seen], "action uses the active window's painted row")
  end
  api.nvim_win_set_cursor(first, { 1, 0 })
  api.nvim_win_set_cursor(second, { 2, 0 })
  inspect(first, "left", "a")
  inspect(second, "right", "b")
  inspect(first, "left", "a")
  left:detach()
  inspect(first, "fallback", "a")
  fallback:detach()
  inspect(second, "right", "b")
  right:detach()
  expect({}, fn.maparg("zI", "n", false, true), "last subscriber withdrawn")
  widget:destroy()
end

function cases.pane_chrome_and_actions_follow_the_committed_projection()
  vim.o.columns, vim.o.lines = 60, 20
  local bufnr = caller_buffer({ "lent sentinel" })
  local actions = {}
  local specs = {
    {
      key = "zI",
      desc = "inspect",
      fn = function(ctx)
        actions[#actions + 1] = ctx
      end,
    },
  }
  local widget = table_widget.new({
    bufnr = bufnr,
    attachment = "lent_display",
    columns = {
      { id = "label", title = "Label", min_width = 24, priority = -5, flex = 2 },
      { id = "count", title = "Count", width = 18, priority = 6, align = "right" },
      { id = "region", title = "Region", min_width = 10, priority = 1, max_width = 12 },
      { id = "tag", title = "Tag", width = 10, priority = 0 },
    },
  })
  local layout = devon.layout.new({
    mode = "float",
    orientation = "single",
    width = 60,
    height = 12,
    border = "rounded",
    panes = {
      {
        name = "table",
        bufnr = bufnr,
        attachment = "lent_display",
        actions = specs,
      },
      { name = "other" },
    },
  })
  local label = string.rep("界", 40)
  local old_payload, new_payload = {}, {}
  local a = {
    id = "a",
    data = old_payload,
    cells = { label = label, count = "7", region = "region value", tag = "hidden tag" },
  }
  local b = row("b", "second", "old second")
  local notified = {}
  local unsubscribe = widget:_on_model_change(function()
    notified[#notified + 1] = { widget:_membership("a") }
  end)
  local before_tick = tick(bufnr)
  widget:render({ a, b })
  expect({ { true, true } }, notified, "unmounted dataset change is delivered synchronously")
  expect(label, widget:get("a").cells.label, "unmounted data is accessible immediately")
  drain(widget)
  expect(before_tick, tick(bufnr), "render before mount makes no writes")
  expect(nil, widget.effective_width, "unmounted table has no usable width")

  local pane = layout:pane("table")
  widget:mount(pane)
  pane:set_chrome("right", devon.actions.hints(specs))
  assert(layout:open())
  drain(widget)
  local winid = assert(pane:winid())
  expect(2, widget.projection.hidden_cols, "low-priority optional columns drop at 60×20")
  local footer = api.nvim_win_get_config(winid).footer
  assert(footer_text(winid):find("zI inspect", 1, true), "action hint stays in the composed footer")
  assert(footer_text(winid):find("+2 cols", 1, true), "column count appears in the composed footer")
  local found_dim = false
  for _, chunk in ipairs(footer) do
    found_dim = found_dim or (chunk[1] == "+2 cols" and chunk[2] == "DevonDim")
  end
  assert(found_dim, "hidden column count retains DevonDim")
  assert(lines(bufnr)[2]:find(">", 1, true), "long CJK label truncates with its resolved icon")
  expect(a.cells, widget:get("a").cells, "hidden columns and raw CJK remain accessible")
  for _, line in ipairs(lines(bufnr)) do
    assert(fn.strdisplaywidth(line) <= api.nvim_win_get_width(winid), "row fits the float")
  end

  assert(pane:focus() and widget:select_by_id("a"))
  local function inspect_row()
    api.nvim_feedkeys("zI", "mx", false)
    return actions[#actions]
  end
  local source = widget:selection_source()
  widget:render({ row("b", "new second", false), row("a", "first moved", new_payload) })
  expect("a", source.id_at(2), "selection keeps the last painted order before drain")
  assert(rawequal(old_payload, source.item_at(2)), "selection still exposes the old payload")
  local before = inspect_row()
  expect("a", before.id, "action before drain targets the painted row")
  assert(rawequal(old_payload, before.item), "action before drain sees the painted payload")
  assert(rawequal(new_payload, widget:get("a").data), "get immediately sees accepted payloads")
  drain(widget)
  assert(
    rawequal(source, widget:selection_source()),
    "the same source publishes the new projection"
  )
  expect("b", source.id_at(2), "row map follows the reordered lines")
  expect(false, source.item_at(2), "paint preserves a supplied false payload")
  local after = inspect_row()
  expect("a", after.id, "selected stable ID follows its moved row")
  assert(
    rawequal(new_payload, after.item),
    "action sees the newly committed payload without rebind"
  )
  api.nvim_win_set_cursor(winid, { 2, 0 })
  local moved = inspect_row()
  expect("b", moved.id, "unchanged action dispatch resolves the new screen order")
  expect(false, moved.item, "action sees the new row's payload")

  layout:switch_pane("other")
  drain(widget)
  expect(nil, pane:winid(), "the table pane is actually hidden")
  expect(nil, widget.effective_width, "hidden pane contributes no width")
  before_tick = tick(bufnr)
  widget:render({ row("latest", "queued update") })
  widget:update_cell("latest", "label", "updated while hidden")
  widget:set_state("empty")
  expect("updated while hidden", widget:get("latest").cells.label, "hidden updates are accepted")
  expect({ false, false }, notified[#notified], "hidden changes synchronously notify membership")
  drain(widget)
  expect(before_tick, tick(bufnr), "all-hidden mutations do not paint")
  layout:switch_pane("table")
  drain(widget)
  assert(
    widget.effective_width and widget.effective_width > 0,
    "show recomputes the effective width"
  )
  expect({ " No items" }, lines(bufnr), "show paints the latest overlay")
  expect(nil, widget:current_id(), "empty overlay is not selectable")
  widget:set_state("ready")
  drain(widget)
  expect("latest", source.id_at(2), "ready exposes the latest hidden data")
  assert(
    lines(bufnr)[2]:find("updated while hidden", 1, true),
    "updated cell survives hidden state"
  )
  unsubscribe()
  unsubscribe()
  layout:destroy()
  expect(true, api.nvim_buf_is_valid(bufnr), "destroy preserves caller-lent buffer lifetime")
  expect(nil, buf.record(bufnr), "destroy releases the lent writer")
end

function cases.widgets_replace_each_other_only_when_the_writer_will_be_released()
  local bufnr = caller_buffer()
  local tbl = small_table({ bufnr = bufnr })
  local tree = tree_widget.new({ bufnr = bufnr })
  local layout = devon.layout.new({
    mode = "float",
    panes = { { name = "rows", bufnr = bufnr, attachment = "lent_display", widget = tbl } },
  })
  tbl:render({ row("table", "table") })
  tree:render({ { id = "tree", label = "tree" } })
  assert(layout:open())
  drain(tbl)
  local pane = layout:pane("rows")
  local shared = window(bufnr, 60, 0)
  local extra = context(bufnr, shared)
  tbl:attach(extra)
  drain(tbl)
  local token = buf.record(bufnr).writer_token
  expect_error(function()
    tree:mount(pane)
  end, "cannot attach")
  expect("table", tbl:current_id(pane:winid()), "rejected replacement leaves the pane attached")
  assert(rawequal(token, buf.record(bufnr).writer_token), "a shared writer remains live")

  tbl:detach(extra)
  api.nvim_win_close(shared, true)
  tree:mount(pane)
  drain(tree)
  expect("tree", tree:current_id(pane:winid()), "the sole table context can yield to the tree")
  assert(not rawequal(token, buf.record(bufnr).writer_token), "replacement acquires its own grant")
  tbl:mount(pane)
  drain(tbl)
  expect("table", tbl:current_id(pane:winid()), "the tree can yield the pane back to the table")
  layout:destroy()
  tree:destroy()
end

function cases.tree_reorder_expansion_formatting_and_hidden_datasets()
  vim.o.ambiwidth = "double"
  local bufnr = caller_buffer()
  local calls, changes = {}, {}
  local widget = tree_widget.new({
    bufnr = bufnr,
    padding = 2,
    indent = 4,
    icons = {
      preset = "nerd",
      expanded = "开",
      collapsed = ">",
      leaf = ".",
      indent_guide = "┃",
      truncate = "~",
      loading = "...",
    },
    format_node = function(node, ctx)
      calls[node.id] = ctx
      return { { node.label, "DevonOk" }, "!" }
    end,
  })
  local leaf = { id = "leaf", label = "叶\t子", data = {} }
  local child = { id = "branch", label = "branch", expanded = true, children = { leaf } }
  local root = { id = "root", label = "root", expanded = true, children = { child } }
  local closed =
    { id = "closed", label = "closed", children = { { id = "hidden", label = "hidden" } } }
  widget:_on_model_change(function()
    changes[#changes + 1] = { widget:_membership("leaf") }
  end)
  widget:render({ root, closed })
  expect({ true, true }, changes[#changes], "first expanded seeds make descendants visible")
  widget:collapse("root")
  expect({ true, false }, changes[#changes], "hidden expansion updates membership before mount")
  widget:attach(context(bufnr))
  widget:set_state("loading", "queued")
  widget:expand("root")
  expect({ true, true }, changes[#changes], "expansion updates membership under an overlay")
  expect({}, calls, "unmounted changes do not call the formatter")
  drain(widget)
  expect(
    { "caller text" },
    lines(bufnr),
    "no physical paint occurs before the first visible attach"
  )
  local origin = api.nvim_get_current_win()
  local wide = window(bufnr, 120, 0)
  local narrow = window(bufnr, 60, 10)
  local wide_ctx, narrow_ctx = context(bufnr, wide), context(bufnr, narrow)
  widget:attach(wide_ctx)
  widget:attach(narrow_ctx)
  drain(widget)
  expect({ "  ... queued" }, lines(bufnr), "the latest unmounted overlay paints on show")
  expect(nil, widget:current_id(wide), "tree overlay has no selectable row")
  widget:render({ root, closed })
  drain(widget)
  expect(
    { "  开 root!", "  ┃  开 branch!", "  ┃  ┃  .  叶 子!", "  >  closed!" },
    lines(bufnr),
    "uniform twisties and indent guides are real text"
  )
  for _, id in ipairs({ "root", "branch", "leaf", "closed" }) do
    expect(56, calls[id].width, "formatter gets narrowest width minus both paddings")
    expect(false, calls[id].marked, "level-1 formatter sees the unmarked state")
    expect(2, fn.strdisplaywidth(calls[id].icons.expanded), "expanded twistie width")
    expect(2, fn.strdisplaywidth(calls[id].icons.collapsed), "collapsed twistie width")
    expect(2, fn.strdisplaywidth(calls[id].icons.leaf), "leaf twistie width")
  end
  expect(2, calls.leaf.depth, "formatter receives the real depth")
  expect(true, calls.root.expanded, "formatter gets the current expansion flag")
  expect(false, calls.closed.expanded, "branches default to collapsed")
  expect(leaf.label, widget:get("leaf").label, "get returns the unnormalized label")
  expect("hidden", widget:get("hidden").label, "get includes collapsed descendants")

  api.nvim_set_current_win(wide)
  assert(widget:select_by_id("leaf", wide))
  assert(widget:select_by_id("leaf", narrow))
  root.expanded, child.expanded, closed.expanded = false, false, true
  widget:render({ closed, root })
  drain(widget)
  expect("leaf", widget:current_id(wide), "reorder preserves cursor and expansion by stable ID")
  expect("leaf", widget:current_id(narrow), "second window also follows its selected node")
  expect(
    { true, false },
    { widget:_membership("hidden") },
    "later seed does not reopen an existing ID"
  )
  widget:collapse("branch")
  drain(widget)
  expect("branch", widget:current_id(wide), "collapsed child's cursor follows the nearest ancestor")
  expect("branch", widget:current_id(narrow), "ancestor fallback also restores the second window")
  widget:toggle()
  drain(widget)
  assert(widget:select_by_id("leaf"), "toggle without an ID uses the active row")
  local before_tick = tick(bufnr)
  local before_version, change_count = widget.input_version, #changes
  expect_error(function()
    widget:render({ { id = "dup", label = "closed", children = { leaf, leaf } }, root })
  end, "duplicate")
  drain(widget)
  expect(
    before_tick,
    tick(bufnr),
    "duplicate under a collapsed ancestor is rejected without writes"
  )
  expect(
    before_version,
    widget.input_version,
    "duplicate under a collapsed ancestor is rejected atomically"
  )
  expect(change_count, #changes, "rejected tree sends no model notification")

  api.nvim_set_current_win(origin)
  for _, ctx in ipairs({ wide_ctx, narrow_ctx }) do
    api.nvim_win_set_config(ctx.winid, { hide = true })
    widget:on_resize(ctx)
  end
  expect(nil, widget.effective_width, "tree width is unset while every view is hidden")
  local long_label = string.rep("界", 40)
  leaf.label = long_label
  widget:batch(function()
    widget:render({ root, closed })
    widget:collapse("root")
    expect({ true, false }, changes[#changes], "hidden collapse notifies immediately")
    widget:expand("root")
    widget:set_state("error", "offline")
    expect({ true, true }, changes[#changes], "hidden expansion and overlay notify immediately")
  end)
  expect(long_label, widget:get("leaf").label, "hidden render keeps the latest raw label")
  drain(widget)
  expect(before_tick, tick(bufnr), "no physical tree writes while all views are hidden")

  api.nvim_win_set_config(wide, { hide = false })
  widget:on_resize(wide_ctx)
  drain(widget)
  expect({ "  offline" }, lines(bufnr), "show applies the latest hidden overlay")
  widget:set_state("ready")
  drain(widget)
  expect(116, calls.leaf.width, "formatter receives recomputed usable width on show")
  assert(lines(bufnr)[3]:find(long_label, 1, true), "wider tree shows the full label")

  api.nvim_win_set_config(narrow, { hide = false })
  widget:on_resize(narrow_ctx)
  drain(widget)
  expect(56, calls.leaf.width, "formatter uses the narrower view again")
  assert(lines(bufnr)[3]:match("~$"), "narrow tree truncates using the resolved icon")
  assert(fn.strdisplaywidth(lines(bufnr)[3]) <= 58, "truncated tree leaves room for right padding")
  widget:destroy()
end

function cases.confirm_uses_the_accepted_target_until_teardown_completes()
  local actual, expected = {}, {}
  for _, kind in ipairs({ "table", "tree" }) do
    local widget = kind == "table" and small_table() or tree_widget.new()
    local winid = api.nvim_get_current_win()
    local bufnr = caller_buffer()
    api.nvim_win_set_buf(winid, bufnr)
    widget:attach(context(bufnr, winid))
    local function dataset(value)
      if kind == "table" then
        return { row("item", value) }
      end
      return {
        {
          id = "root",
          label = "Root",
          expanded = true,
          children = { { id = "item", label = value } },
        },
      }
    end
    local routes = { "refresh", "filter" }
    if kind == "tree" then
      vim.list_extend(routes, { "collapse", "cancel_on_hidden" })
    end
    vim.list_extend(routes, { "replace", "destroy" })
    local answers = {}
    for _, route in ipairs(routes) do
      widget:render(dataset("Original"))
      drain(widget)
      assert(widget:select_by_id("item", winid))
      local opts = { title = "Approve?", cancel_on = devon.guard.token() }
      if route ~= "filter" then
        opts.bind = { widget = widget, id = "item", cancel_on_hidden = route == "cancel_on_hidden" }
      end
      local results, membership, selection = {}
      local handle = devon.confirm(opts, function(value)
        results[#results + 1] = value
      end)
      api.nvim_create_autocmd("WinClosed", {
        once = true,
        pattern = tostring(api.nvim_get_current_win()),
        callback = function()
          if route == "refresh" then
            widget:render(dataset("Changed"))
          elseif route == "collapse" or route == "cancel_on_hidden" then
            widget:collapse("root")
          elseif route == "destroy" then
            widget:destroy()
          else
            widget:render({})
          end
          membership = { widget:_membership("item") }
          selection = widget:current_id(winid)
          if route == "replace" then
            widget:render(dataset("Recreated"))
          elseif route == "collapse" or route == "cancel_on_hidden" then
            widget:expand("root")
          end
        end,
      })
      api.nvim_feedkeys(api.nvim_replace_termcodes("l<CR>", true, true, true), "mx", false)
      assert(not handle:is_open() and #results == 1, route)
      local visible = route == "refresh"
      local present = visible or route == "collapse" or route == "cancel_on_hidden"
      expect({ present, visible }, membership, route .. " accepted target")
      if route ~= "destroy" then
        expect("item", selection, route .. " still has the previous selection until paint")
      end
      answers[route] = results[1]
      opts.cancel_on:cancel()
      expect(1, #results, "late revocation cannot redeliver " .. route)
    end
    actual[kind] = answers
    expected[kind] = { refresh = true, filter = true, replace = false, destroy = false }
    if kind == "tree" then
      expected.tree.collapse, expected.tree.cancel_on_hidden = true, false
    end
  end
  expect(expected, actual, "target lifetime through confirmation cleanup")
end

function cases.tree_500_node_noop_and_highlight_only()
  local widget = tree_widget.new()
  local nodes = { { id = "root", label = "Root", expanded = true, children = {} } }
  for i = 1, 499 do
    nodes[1].children[i] = { id = tostring(i), label = "分支 " .. i }
  end
  widget:render(nodes)
  widget:mount(0)
  local bufnr = api.nvim_get_current_buf()
  drain(widget)
  expect(500, api.nvim_buf_line_count(bufnr), "500-node tree is painted as real lines")
  local before_tick = tick(bufnr)
  widget:render(vim.deepcopy(nodes))
  drain(widget)
  expect(before_tick, tick(bufnr), "500-node no-op keeps changedtick")
  api.nvim_buf_set_mark(bufnr, "a", 10, 1, {})
  local external = api.nvim_create_namespace("")
  api.nvim_buf_set_extmark(bufnr, external, 9, 0, {})
  local external_marks = marks(bufnr, external)
  nodes[1].children[250].hl = "DevonWarn"
  widget:render(nodes)
  drain(widget)
  expect(before_tick, tick(bufnr), "tree highlight-only update makes zero text writes")
  expect({ 10, 1 }, api.nvim_buf_get_mark(bufnr, "a"), "tree keeps a named mark on another row")
  expect(external_marks, marks(bufnr, external), "tree keeps extmarks from other namespaces")
  widget:destroy()
end

function cases.hidden_columns_preserve_views()
  local rows = {}
  for i = 1, 30 do
    rows[i] = { id = tostring(i), cells = { a = "abc", b = "de" } }
  end
  for _, variant in ipairs({ "plain", "nowrap", "border", "host" }) do
    local initial = caller_buffer()
    local opts = variant == "border" and { border = "single" } or nil
    local one, two = window(initial, 8, 0, opts), window(initial, 8, 10, opts)
    local widget = table_widget.new({
      padding = 0,
      show_header = false,
      columns = {
        { id = "a", title = "a", min_width = 3 },
        { id = "b", title = "b", min_width = 2 },
      },
    })
    widget:mount(one)
    widget:mount(two)
    widget:render(rows)
    drain(widget)
    local b = api.nvim_win_get_buf(one)
    expect(b, api.nvim_win_get_buf(two), "shared display")
    if variant == "host" then
      vim.wo[one].winbar = "Host"
    end
    vim.wo[one].wrap = variant ~= "nowrap"
    view(one, 10, 8)
    view(two, 20, 18)
    api.nvim_buf_set_mark(b, "a", 12, 0, {})
    for _, gutter in ipairs({ 7, 8, 9, 7, 0 }) do
      vim.wo[one].number = gutter > 0
      if gutter > 0 then
        vim.wo[one].numberwidth = gutter
      end
      api.nvim_exec_autocmds("SafeState", {})
      drain(widget)
      local label = variant .. " gutter " .. gutter
      expect(gutter == 7 and 1 or 0, widget.projection.hidden_cols, label)
      if variant == "host" then
        expect("Host", vim.wo[one].winbar, label)
      else
        expect(gutter == 7 and variant ~= "border", vim.wo[one].winbar ~= "", label)
      end
      expect({ "10", "20" }, { widget:current_id(one), widget:current_id(two) }, label)
      expect({ 8, 18 }, { view(one).topline, view(two).topline }, label)
      expect({ 12, 0 }, api.nvim_buf_get_mark(b, "a"), label)
      local unchanged = tick(b)
      api.nvim_exec_autocmds("SafeState", {})
      drain(widget)
      expect(unchanged, tick(b), label)
    end
    widget:destroy()
    api.nvim_win_close(one, true)
    api.nvim_win_close(two, true)
  end
end

function cases.zero_text_columns()
  for _, kind in ipairs({ "table", "tree" }) do
    local b = caller_buffer()
    local one, two = window(b, 8, 0), window(b, 8, 10)
    local opts = { padding = 0, icons = "ascii" }
    local widget = kind == "table" and small_table(opts) or tree_widget.new(opts)
    local rows = {}
    for i = 1, 30 do
      local id = tostring(i)
      rows[i] = kind == "table" and row(id, "abcdefgh") or { id = id, label = "abcdef" }
    end
    widget:attach(context(b, one))
    widget:attach(context(b, two))
    widget:render(rows)
    drain(widget)
    local full = lines(b)[10]
    expect(8, fn.strdisplaywidth(full), kind .. " full width")
    view(one, 10, 7)
    view(two, 22, 17)
    api.nvim_buf_set_mark(b, "a", 12, 0, {})
    local function check(gutter)
      vim.wo[one].number = gutter > 0
      if gutter > 0 then
        vim.wo[one].numberwidth = gutter
      end
      api.nvim_exec_autocmds("SafeState", {})
      drain(widget)
      expect(gutter, fn.getwininfo(one)[1].textoff, "host gutter")
      expect(gutter < 8, fn.screenpos(one, 10, 1).col > 0, "first reader visibility")
      expect(gutter == 7 and ">" or full, lines(b)[10], kind .. " gutter " .. gutter)
      expect({ 12, 0 }, api.nvim_buf_get_mark(b, "a"), "mark stays on the same record")
      expect(
        { 10, 22, 3, 5 },
        { view(one).lnum, view(two).lnum, offset(one), offset(two) },
        "independent readers"
      )
      local unchanged = tick(b)
      api.nvim_exec_autocmds("SafeState", {})
      drain(widget)
      expect(unchanged, tick(b), "no redundant write")
    end
    for _, gutter in ipairs({ 7, 8, 9, 7, 0 }) do
      check(gutter)
    end
    widget:destroy()
    api.nvim_win_close(one, true)
    api.nvim_win_close(two, true)
  end
end

function cases.width_rules_reflow_mounted_rows()
  local events = { event = { "SafeState", "OptionSet" } }
  local before = api.nvim_get_autocmds(events)
  for _, kind in ipairs({ "table", "tree" }) do
    local bufnr = caller_buffer()
    local first, second = window(bufnr, 8, 0), window(bufnr, 8, 10)
    local is_table = kind == "table"
    local opts = { padding = 0, icons = "ascii" }
    local widget = is_table and small_table(opts) or tree_widget.new(opts)
    local label = ("·"):rep(is_table and 8 or 6)
    local rows = {}
    for i = 1, 30 do
      local value = i == 10 and label or "ok"
      rows[i] = is_table and row(tostring(i), value) or { id = tostring(i), label = value }
    end
    widget:attach(context(bufnr, first))
    widget:attach(context(bufnr, second))
    widget:render(rows)
    drain(widget)
    view(first, 10, 7)
    view(second, 22, 17)
    api.nvim_buf_set_mark(bufnr, "a", 12, 1, {})
    local original = lines(bufnr)[10]
    expect(8, fn.strdisplaywidth(original), kind .. " fills eight cells")
    local function check(wide, available)
      api.nvim_exec_autocmds("SafeState", {})
      drain(widget)
      local line = lines(bufnr)[10]
      if wide then
        assert(
          fn.strdisplaywidth(line) <= (available or 8) and vim.trim(line):sub(-1) == ">",
          kind .. ": " .. line
        )
      else
        expect(original, line, kind .. " recovers the entire label")
      end
      expect({ 12, 1 }, api.nvim_buf_get_mark(bufnr, "a"), "unmodified row")
      expect(
        { 10, 3, 22, 5 },
        { view(first).lnum, offset(first), view(second).lnum, offset(second) },
        "independent views"
      )
      local unchanged = tick(bufnr)
      api.nvim_exec_autocmds("SafeState", {})
      drain(widget)
      expect(unchanged, tick(bufnr), "unchanged width rules do not write text")
    end
    vim.wo[first].number = true
    check(true, 4)
    expect(4, fn.getwininfo(first)[1].textoff, "keep number column")
    vim.wo[first].number = false
    check(false)
    vim.o.ambiwidth = "double"
    devon.theme.resolve_icons("nerd")
    local diagnostics = devon.theme.diagnostics()
    check(true)
    expect(diagnostics, devon.theme.diagnostics(), "row reflow preserves other icon diagnostics")
    vim.o.ambiwidth = "single"
    check(false)
    fn.setcellwidths({ { 0xb7, 0xb7, 2 } })
    check(true)
    fn.setcellwidths({})
    check(false)
    widget:destroy()
    api.nvim_win_close(first, true)
    api.nvim_win_close(second, true)
    expect(before, api.nvim_get_autocmds(events), "release width observers")
  end
end

function cases.mounted_width_preserves_host_chrome()
  local function label(chunks)
    return table.concat(vim.tbl_map(function(chunk)
      return chunk[1]
    end, chunks or {}))
  end
  for _, surface in ipairs({ "title", "footer", "raw", "winbar", "unmodified" }) do
    for gap = 7, 9 do
      local layout, pane, id
      if surface == "title" or surface == "footer" then
        layout = devon.layout.new({
          mode = "float",
          orientation = "single",
          width = 24,
          height = 10,
          border = "single",
          panes = { { name = "t", title = "Devon", footer = "Base", icons = "ascii" } },
        })
        assert(layout:open())
        pane = layout:pane("t")
        id = pane:winid()
      else
        id = window(
          caller_buffer(),
          22,
          2,
          surface ~= "winbar" and { border = "single", footer = "Base" } or {}
        )
      end
      local width = api.nvim_win_get_width(id)
      local widget = table_widget.new({
        show_header = false,
        padding = 0,
        bufnr = not layout and api.nvim_win_get_buf(id) or nil,
        icons = { preset = "ascii", separator = "·" },
        columns = {
          { id = "a", title = "A", width = width - gap },
          { id = "b", title = "B", width = 5 },
        },
      })
      widget:render({ { id = "a", cells = { a = ("·"):rep(width - gap), b = "B" } } })
      widget:mount(pane or id)
      drain(widget)
      if surface == "winbar" then
        vim.wo[id].winbar = "Host"
      elseif surface ~= "unmodified" then
        api.nvim_win_set_config(id, { [surface == "title" and "title" or "footer"] = "Host" })
      end
      local diagnostics
      local function check(wide)
        api.nvim_exec_autocmds("SafeState", {})
        drain(widget)
        local hidden = gap == 7 or (gap == 8 and wide)
        expect(hidden and 1 or 0, widget.projection.hidden_cols, surface)
        assert(fn.strdisplaywidth(lines(api.nvim_win_get_buf(id))[1]) <= width)
        local cfg = api.nvim_win_get_config(id)
        if surface == "title" then
          expect("Host", label(cfg.title), "host title")
        end
        if surface == "winbar" then
          expect("Host", vim.wo[id].winbar, "host winbar")
        elseif surface == "raw" or surface == "footer" then
          expect("Host", label(cfg.footer), "host footer")
        else
          expect(hidden and "Base  +1 cols" or "Base", label(cfg.footer), "live column count")
        end
        expect(diagnostics, devon.theme.diagnostics(), "independent diagnostics")
      end
      vim.o.ambiwidth = "double"
      devon.theme.resolve_icons("nerd")
      diagnostics = devon.theme.diagnostics()
      assert(#diagnostics > 0)
      check(true)
      if layout and gap == 8 then
        local columns = vim.o.columns
        for _, cols in ipairs({ columns + 20, columns }) do
          local before = api.nvim_win_get_config(id).col
          vim.cmd("noautocmd set columns=" .. cols)
          api.nvim_exec_autocmds("VimResized", {})
          assert(
            vim.wait(1000, function()
              return api.nvim_win_get_config(id).col ~= before
            end, 1),
            "layout moved after resize"
          )
          check(true)
        end
      end
      vim.o.ambiwidth = "single"
      check(false)
      fn.setcellwidths({ { 0xb7, 0xb7, 2 } })
      check(true)
      fn.setcellwidths({})
      check(false)
      widget:destroy()
      local cfg = api.nvim_win_get_config(id)
      if surface == "winbar" then
        expect("Host", vim.wo[id].winbar, "keep the host bar on detach")
      else
        local host = surface == "footer" or surface == "raw"
        expect(host and "Host" or "Base", label(cfg.footer), "withdraw only the column hint")
      end
      if layout then
        layout:destroy()
      else
        api.nvim_win_close(id, true)
      end
    end
  end
end

function cases.two_windows_preserve_independent_views_and_right_chrome()
  local bufnr = caller_buffer()
  local wide, narrow = window(bufnr, 120, 0), window(bufnr, 60, 10)
  vim.wo[narrow].signcolumn = "yes"
  local events, hints = {}, {}
  local widget = small_table({
    padding = 2,
    columns = {
      { id = "label", title = "Label", width = 38 },
      { id = "value", title = "Value", width = 25 },
    },
    on_cursor = function(id, ctx)
      events[#events + 1] = { id = id, winid = ctx.winid, bufnr = ctx.bufnr, item = ctx.item }
    end,
  })
  local narrow_ctx, narrow_dispose = context(bufnr, narrow, function(fragments)
    hints[narrow] = fragments
  end)
  local wide_ctx = context(bufnr, wide, function(fragments)
    hints[wide] = fragments
  end)
  widget:attach(narrow_ctx)
  widget:attach(wide_ctx)
  local rows = {}
  for i = 1, 30 do
    rows[i] =
      { id = tostring(i), cells = { label = "row " .. i, value = "wide column " .. i }, data = i }
  end
  widget:render(rows)
  drain(widget)
  expect(54, widget.effective_width, "narrowest width excludes sign gutter and both paddings")
  expect(
    { { "+1 cols", "DevonDim" } },
    hints[wide],
    "shared allocation contributes to wider chrome too"
  )
  expect(hints[wide], hints[narrow], "both bindings report the hidden column")
  assert(
    not lines(bufnr)[1]:find("wide column", 1, true),
    "column is absent from the physical rows"
  )

  api.nvim_set_current_win(wide)
  view(wide, 10, 7)
  view(narrow, 17, 13)
  drain(widget)
  -- Native search and yank see the actual projected cells, including in
  -- the narrower view. Restore the view before checking per-window selection.
  local saved = api.nvim_win_call(narrow, fn.winsaveview)
  api.nvim_win_call(narrow, function()
    assert(fn.search("row 19", "W") > 0)
    vim.cmd("normal! yy")
    assert(fn.getreg("0"):find("row 19", 1, true))
    fn.winrestview(saved)
  end)
  local offsets = { offset(wide), offset(narrow) }
  expect({ 3, 4 }, offsets, "fixture starts with independent view offsets")
  local before_tick = tick(bufnr)
  api.nvim_set_current_win(narrow)
  drain(widget)
  expect(before_tick, tick(bufnr), "switching focus performs zero writes")
  api.nvim_set_current_win(wide)
  drain(widget)
  events = {}

  widget:render(vim.list_extend({ unpack(rows, 3) }, { rows[1], rows[2] }))
  api.nvim_set_current_win(narrow)
  drain(widget)
  expect(
    { "10", "17" },
    { widget:current_id(wide), widget:current_id(narrow) },
    "reorder restores distinct selected IDs"
  )
  expect(offsets, { offset(wide), offset(narrow) }, "reorder restores both relative offsets")
  expect(
    { { id = "17", winid = narrow, bufnr = bufnr, item = 17 } },
    events,
    "coalesced cursor delivery targets only the active window"
  )
  api.nvim_exec_autocmds("CursorMoved", { buffer = bufnr })
  drain(widget)
  expect(1, #events, "unchanged active window and ID deduplicate cursor delivery")
  local extra = 0
  local unsubscribe = widget:on("cursor", function()
    extra = extra + 1
  end)
  unsubscribe()
  unsubscribe()

  widget:set_state("loading", "Waiting")
  drain(widget)
  expect({ "  ... Waiting" }, lines(bufnr), "loading paints real text with a static icon")
  expect(nil, widget:current_id(narrow), "overlay has no selectable ID")
  widget:update_cell("17", "label", "changed in overlay")
  drain(widget)
  expect({ "  ... Waiting" }, lines(bufnr), "cell update preserves loading overlay")
  widget:set_state("error", { { "[error] Retry", "DevonError" } })
  drain(widget)
  expect({ "  [error] Retry" }, lines(bufnr), "consecutive error overlay has styled real text")
  expect(nil, widget:selection_source().item_at(1), "error overlay has no selectable payload")
  widget:set_state("ready")
  drain(widget)
  expect(
    { "10", "17" },
    { widget:current_id(wide), widget:current_id(narrow) },
    "both original ready IDs return"
  )
  expect(
    offsets,
    { offset(wide), offset(narrow) },
    "consecutive overlays preserve both ready offsets"
  )
  expect(0, extra, "idempotent unsubscribe removes the cursor listener")
  local selected_line = api.nvim_win_get_cursor(narrow)[1]
  assert(
    lines(bufnr)[selected_line]:find("changed in overlay", 1, true),
    "ready paint shows the cached cell edit"
  )

  api.nvim_win_set_config(narrow, { width = 90 })
  widget:on_resize(narrow_ctx)
  drain(widget)
  expect({}, hints, "widening restores columns and withdraws both contributions")
  assert(lines(bufnr)[1]:find("wide column", 1, true), "widened allocation restores column text")
  api.nvim_win_set_config(narrow, { width = 60 })
  widget:on_resize(narrow_ctx)
  drain(widget)
  expect({ { "+1 cols", "DevonDim" } }, hints[wide], "narrowing drops the column again")
  local allowed, token = widget._can_attach(wide_ctx)
  assert(
    allowed and rawequal(token, buf.record(bufnr).writer_token),
    "preflight reports the exact retained writer"
  )
  api.nvim_win_close(narrow, true)
  narrow_dispose:cancel()
  widget:detach(narrow_ctx)
  drain(widget)
  expect(116, widget.effective_width, "closing the narrow view restores the wider allocation")
  expect({}, hints, "out-of-order disposal removes only the closed contribution")
  expect("10", widget:current_id(wide), "surviving view keeps its stable ID")
  expect(offsets[1], offset(wide), "surviving view keeps its scroll offset")
  assert(
    rawequal(token, buf.record(bufnr).writer_token),
    "out-of-order detach preserves the live writer"
  )
  widget:destroy()
end

function cases.raw_mount_retains_destructive_hidden_buffers()
  local hidden = vim.o.hidden
  vim.o.hidden = false
  for _, policy in ipairs({ "", "unload", "delete", "wipe" }) do
    local original = caller_buffer({ "unwritten work" })
    local winid = window(original, 60, 0)
    vim.bo[original].bufhidden = policy
    vim.bo[original].modified = false
    local widget = small_table()
    widget:mount(winid)
    assert(api.nvim_buf_is_loaded(original), "mount unloaded caller buffer: " .. policy)
    expect(policy, vim.bo[original].bufhidden, "restore caller bufhidden after mount")
    widget:detach()
    expect(original, api.nvim_win_get_buf(winid), "raw mount restores caller buffer")
    expect(
      { "unwritten work" },
      api.nvim_buf_get_lines(original, 0, -1, false),
      "caller text survived mount"
    )
    widget:destroy()
    api.nvim_win_close(winid, true)
  end
  vim.o.hidden = hidden
  local previous = caller_buffer({ "previous" })
  local successor = caller_buffer({ "successor" })
  local w = window(previous, 60, 0)
  local widget = small_table()
  api.nvim_create_autocmd("BufNew", {
    once = true,
    callback = function()
      api.nvim_win_set_buf(w, successor)
    end,
  })
  local ok = pcall(widget.mount, widget, w)
  assert(not ok, "reentrant replacement must refuse mount")
  expect(successor, api.nvim_win_get_buf(w), "callback's successor kept on mount failure")
  widget:destroy()
end

function cases.raw_restore_after_unlock()
  for _, make in ipairs({ small_table, tree_widget.new }) do
    local host = caller_buffer({ "host" })
    local w = window(host, 25, 0, { height = 5 })
    local rows = make({ client = "locked" })
    rows:mount(w)
    local b = api.nvim_win_get_buf(w)
    vim.wo[w].winfixbuf = true
    assert(not pcall(rows.destroy, rows))
    assert(api.nvim_win_is_valid(w) and vim.wo[w].winfixbuf)
    vim.wo[w].winfixbuf = false
    devon.close_all({ client = "locked" })
    assert(api.nvim_win_get_buf(w) == host and not api.nvim_buf_is_valid(b))
    api.nvim_win_close(w, true)
  end
end

function cases.raw_rows_shared_during_naming()
  for _, event in ipairs({ "BufNew", "BufFilePost" }) do
    for _, make in ipairs({ small_table, tree_widget.new }) do
      for _, route in ipairs({ "retain", "release", "cancel" }) do
        local host = caller_buffer()
        local w = window(host, 25, 0, { height = 5 })
        local rows = make({ client = "A" })
        local b, other, id
        api.nvim_create_autocmd(event, {
          once = true,
          callback = function(ev)
            b = ev.buf
            other = devon.win.new(
              "float",
              { client = "B", bufnr = b, attachment = "owned_display", enter = false }
            )
            id = assert(other:open())
            if route ~= "retain" then
              devon.close_all({ client = route == "release" and "B" or "A" })
            end
          end,
        })
        local ok, err = pcall(rows.mount, rows, w)
        assert(ok == (route ~= "cancel"), tostring(err))
        if ok then
          assert(api.nvim_win_get_buf(w) == b and buf.record(b).writer_token)
        end
        devon.close_all({ client = "A" })
        assert(api.nvim_win_get_buf(w) == host)
        if route ~= "release" then
          assert(api.nvim_win_is_valid(id) and api.nvim_win_get_buf(id) == b)
          assert(not buf.record(b).writer_token)
          other:close()
          assert(other:open())
          devon.close_all({ client = "B" })
        end
        assert(not api.nvim_buf_is_valid(b))
        api.nvim_win_close(w, true)
        api.nvim_buf_delete(host, { force = true })
      end
    end
  end
end

function cases.raw_widgets_release_closed_windows_without_winclosed()
  for _, kind in ipairs({ "table", "tree" }) do
    local bufnr = caller_buffer()
    local opts = { bufnr = bufnr, attachment = "lent_display" }
    local function make()
      return kind == "table" and small_table(opts) or tree_widget.new(opts)
    end
    local first, last = window(bufnr, 60, 0), window(bufnr, 60, 9)
    local widget = make()
    widget:mount(first)
    widget:mount(last)
    local token = assert(buf.record(bufnr).writer_token)

    local closed = 0
    local observer = api.nvim_create_autocmd("WinClosed", {
      pattern = { tostring(first), tostring(last) },
      callback = function()
        closed = closed + 1
      end,
    })
    local function close_from_host(winid)
      api.nvim_create_autocmd("User", {
        pattern = "DevonReleaseRows",
        once = true,
        callback = function()
          api.nvim_win_close(winid, true)
        end,
      })
      api.nvim_exec_autocmds("User", { pattern = "DevonReleaseRows" })
      drain(widget)
      assert(not api.nvim_win_is_valid(winid))
      expect(0, closed, "the host suppresses WinClosed")
    end

    close_from_host(first)
    assert(rawequal(token, buf.record(bufnr).writer_token), "the surviving view keeps its grant")
    widget:render({ { id = "live", label = "Live row", cells = { label = "Live row" } } })
    drain(widget)
    expect("live", widget:current_id(last), "the surviving view still paints")

    close_from_host(last)
    local record = buf.record(bufnr)
    expect(nil, record and record.writer_token, "the last close releases the writer")
    local replacement = window(bufnr, 60, 0)
    local successor = make()
    successor:mount(replacement)
    local new_token = assert(buf.record(bufnr).writer_token)
    assert(not rawequal(token, new_token), "the successor gets its own grant")
    widget:destroy()
    assert(rawequal(new_token, buf.record(bufnr).writer_token), "the old widget leaves it intact")

    successor:destroy()
    api.nvim_del_autocmd(observer)
    api.nvim_win_close(replacement, true)
    api.nvim_buf_delete(bufnr, { force = true })
  end
end

function cases.raw_widgets_paint_after_show_without_resize()
  for _, kind in ipairs({ "table", "tree" }) do
    for _, resume in ipairs({ "enter", "mount" }) do
      local origin = api.nvim_get_current_win()
      local original = caller_buffer()
      local winid = window(original, 60, 0)
      local widget, item
      if kind == "table" then
        widget, item = small_table(), row
      else
        widget = tree_widget.new()
        item = function(id, label)
          return { id = id, label = label }
        end
      end
      widget:render({ item("keep", "Before"), item("old", "Old row") })
      widget:mount(winid)
      drain(widget)
      local bufnr = api.nvim_win_get_buf(winid)
      assert(widget:select_by_id("keep", winid))
      local before, before_tick = lines(bufnr), tick(bufnr)

      api.nvim_win_set_config(winid, { hide = true })
      widget:render({ item("fresh", "New first row"), item("keep", "New selected row") })
      drain(widget)
      expect(nil, widget.effective_width, "the hidden raw window contributes no width")
      expect(before, lines(bufnr), "hidden data does not paint")
      expect(before_tick, tick(bufnr), "hidden data performs no text writes")
      assert(widget:get("fresh"), "hidden data has been accepted")

      api.nvim_win_set_config(winid, { hide = false })
      if resume == "enter" then
        api.nvim_set_current_win(winid)
      else
        expect(origin, api.nvim_get_current_win(), "remount starts with the float unfocused")
        widget:mount(winid)
      end
      drain(widget)
      local after = lines(bufnr)
      assert(after[1]:find("New first row", 1, true), kind .. " paints on " .. resume)
      assert(after[2]:find("New selected row", 1, true), kind .. " paints the selected row")
      expect("keep", widget:current_id(winid), "show restores selection by stable ID")
      expect(2, api.nvim_win_get_cursor(winid)[1], "selection moves to the new physical row")

      local after_tick = tick(bufnr)
      api.nvim_set_current_win(origin)
      api.nvim_set_current_win(winid)
      drain(widget)
      expect(after_tick, tick(bufnr), "ordinary focus changes perform zero writes")
      widget:destroy()
      api.nvim_win_close(winid, true)
      api.nvim_buf_delete(original, { force = true })
    end
  end
end

local function check_tabbed_widget(kind, attachment)
  local bufnr = caller_buffer()
  local opts = { bufnr = bufnr, padding = 0 }
  local item = kind == "table" and row
    or function(id, label)
      return { id = id, label = label }
    end
  local widget = kind == "table" and small_table(opts) or tree_widget.new(opts)
  local layouts = {}
  local tab_events = { event = { "TabEnter", "SafeState" } }
  local tab_watchers = api.nvim_get_autocmds(tab_events)
  local function mount(width)
    local tab = { id = api.nvim_get_current_tabpage(), host = api.nvim_get_current_win() }
    if attachment == "pane" then
      local layout = devon.layout.new({
        mode = "float",
        width = width,
        height = 8,
        border = "none",
        panes = { { name = "rows", bufnr = bufnr } },
      })
      assert(layout:open())
      local pane = layout:pane("rows")
      widget:mount(pane)
      tab.win = assert(pane:winid())
      layouts[#layouts + 1] = layout
      api.nvim_set_current_win(tab.host)
    else
      tab.win = window(bufnr, width, 0)
      widget:mount(tab.win)
    end
    tab.width = width
    expect(width, api.nvim_win_get_width(tab.win), "fixture window width")
    return tab
  end

  local label = ("long label "):rep(5) .. "tail"
  local function check_fit(tab, full)
    drain(widget)
    local line = lines(bufnr)[1]
    assert(fn.strdisplaywidth(line) <= tab.width, "text exceeds the current tab's window: " .. line)
    assert(line:find("long label", 1, true), "the visible row contains the label")
    expect(full, line:find(label, 1, true) ~= nil, "text uses the current tab's full width")
    expect(tab.host, api.nvim_get_current_win(), "painting preserves non-participating focus")
  end

  local wide = mount(80)
  widget:render({ item("keep", label), item("old", "Old item") })
  check_fit(wide, true)
  assert(widget:select_by_id("keep", wide.win))

  vim.cmd.tabnew()
  local narrow = mount(24)
  check_fit(narrow, false)
  api.nvim_set_current_tabpage(wide.id)
  check_fit(wide, true)
  api.nvim_set_current_tabpage(narrow.id)
  check_fit(narrow, false)

  vim.cmd.tabnew()
  local host = api.nvim_get_current_win()
  local before, before_tick = lines(bufnr), tick(bufnr)
  local pending = item("pending", "Pending item")
  widget:render({ pending })
  expect(pending, widget:get("pending"), "a tab without participants accepts the model immediately")
  drain(widget)
  expect(before, lines(bufnr), "a tab without participants defers new text")
  expect(before_tick, tick(bufnr), "a tab without participants performs zero text writes")

  local newest = item("newest", "New item")
  api.nvim_win_call(wide.host, function()
    expect(wide.id, api.nvim_get_current_tabpage(), "host callback temporarily visits the wide tab")
    widget:render({ newest, item("keep", label) })
  end)
  expect(host, api.nvim_get_current_win(), "host callback restores the non-participating tab")
  expect(newest, widget:get("newest"), "the callback also updates the accepted model immediately")
  drain(widget)
  expect(before, lines(bufnr), "the temporary tab visit leaves the painted data intact")
  expect(before_tick, tick(bufnr), "the temporary tab visit performs zero text writes")

  api.nvim_set_current_tabpage(wide.id)
  drain(widget)
  assert(lines(bufnr)[1]:find("New item", 1, true), "return paints the latest accepted text")
  assert(lines(bufnr)[2]:find(label, 1, true), "return uses the full width of the wide window")
  expect("keep", widget:current_id(wide.win), "return restores the selected ID")
  expect(2, api.nvim_win_get_cursor(wide.win)[1], "selection follows its new screen row")
  expect(wide.host, api.nvim_get_current_win(), "return paints without focusing the widget")
  expect(80, api.nvim_win_get_width(wide.win), "wide window keeps its original width and ID")
  expect(24, api.nvim_win_get_width(narrow.win), "narrow window keeps its original width and ID")

  local other = window(bufnr, 48, 10)
  widget:mount(other)
  drain(widget)
  local focus_tick = tick(bufnr)
  api.nvim_set_current_win(wide.win)
  drain(widget)
  api.nvim_set_current_win(other)
  drain(widget)
  expect(
    focus_tick,
    tick(bufnr),
    "switching focus between same-tab views performs zero text writes"
  )

  widget:destroy()
  for _, layout in ipairs(layouts) do
    layout:destroy()
  end
  expect(
    tab_watchers,
    api.nvim_get_autocmds(tab_events),
    "destroy removes tab and visibility watchers"
  )
end

for _, kind in ipairs({ "table", "tree" }) do
  for _, attachment in ipairs({ "raw", "pane" }) do
    cases[kind .. "_" .. attachment .. "_uses_current_tab_width"] = function()
      check_tabbed_widget(kind, attachment)
    end
  end
end

local function check_background_view(kind, change)
  local bufnr = caller_buffer()
  local opts = { bufnr = bufnr, padding = 0 }
  local widget = kind == "table" and small_table(opts) or tree_widget.new(opts)
  local items, reversed = {}, {}
  for i = 1, 30 do
    local id = "id-" .. i
    local item = kind == "table" and row(id, id) or { id = id, label = id }
    items[i], reversed[31 - i] = item, item
  end

  local function expect_position(winid, id, linenr, scroll_offset)
    local saved = view(winid)
    expect(
      { id, linenr, scroll_offset },
      { widget:current_id(winid), saved.lnum, saved.lnum - saved.topline },
      "window retains its selected ID and relative scroll offset"
    )
  end

  local first_tab = api.nvim_get_current_tabpage()
  local first = window(bufnr, 80, 0)
  widget:mount(first)
  widget:render(items)
  drain(widget)
  view(first, 7, 4)
  expect_position(first, "id-7", 7, 3)

  vim.cmd.tabnew()
  local second_tab = api.nvim_get_current_tabpage()
  local second = window(bufnr, 24, 0)
  widget:mount(second)
  drain(widget)
  view(second, 12, 8)
  expect_position(second, "id-12", 12, 4)

  api.nvim_set_current_tabpage(first_tab)
  drain(widget)
  expect(80, widget.effective_width, "the background tab contributes no width")
  if change == "reorder" then
    local rotated = vim.list_extend(vim.list_slice(items, 26, 30), vim.list_slice(items, 1, 25))
    widget:render(rotated)
    drain(widget)
    expect_position(first, "id-7", 12, 3)
    widget:render(reversed)
  else
    widget:set_state("loading", "Waiting")
    drain(widget)
    expect({ "... Waiting" }, lines(bufnr), "the loading overlay commits")
    widget:set_state("error", "Retrying")
    drain(widget)
    expect({ "Retrying" }, lines(bufnr), "a second overlay commits")
    widget:set_state("ready")
  end
  drain(widget)
  expect_position(first, "id-7", change == "reorder" and 24 or 7, 3)

  api.nvim_set_current_tabpage(second_tab)
  drain(widget)
  expect(24, widget.effective_width, "returning uses the second tab's width")
  expect_position(second, "id-12", change == "reorder" and 19 or 12, 4)

  api.nvim_set_current_tabpage(first_tab)
  drain(widget)
  expect_position(first, "id-7", change == "reorder" and 24 or 7, 3)
  widget:destroy()
end

for _, kind in ipairs({ "table", "tree" }) do
  for _, change in ipairs({ "reorder", "overlay" }) do
    cases[kind .. "_preserves_background_view_through_" .. change] = function()
      check_background_view(kind, change)
    end
  end
end

function cases.tree_rechecks_tab_after_formatting()
  local tab = api.nvim_get_current_tabpage()
  local winid = window(caller_buffer(), 80, 0)
  vim.cmd.tabnew()
  local other_tab = api.nvim_get_current_tabpage()
  api.nvim_set_current_tabpage(tab)
  local redirect = false
  local widget = tree_widget.new({
    format_node = function(node)
      if redirect then
        redirect = false
        api.nvim_set_current_tabpage(other_tab)
      end
      return node.label
    end,
  })
  widget:mount(winid)
  widget:render({ { id = "old", label = "Old item" } })
  drain(widget)
  local bufnr = api.nvim_win_get_buf(winid)
  local before, before_tick = lines(bufnr), tick(bufnr)

  redirect = true
  widget:render({ { id = "new", label = "New item" } })
  drain(widget)
  expect(other_tab, api.nvim_get_current_tabpage(), "format callback switches to the other tab")
  expect(before, lines(bufnr), "a paint superseded by a tab switch leaves the buffer intact")
  expect(before_tick, tick(bufnr), "the superseded paint performs zero text writes")

  api.nvim_set_current_tabpage(tab)
  drain(widget)
  assert(lines(bufnr)[1]:find("New item", 1, true), "return paints the accepted item")
  expect("new", widget:current_id(winid), "selection matches the returned projection")
  widget:destroy()
end

function cases.cleanup_during_first_row_allocation()
  local lent = caller_buffer()
  local other = small_table({ client = "B", bufnr = lent, attachment = "lent_display" })
  local other_win = window(lent, 25, 6)
  other:mount(other_win)
  local token = assert(buf.record(lent).writer_token)
  for _, make in ipairs({ small_table, tree_widget.new }) do
    for _, route in ipairs({ "all", "client", "retry", "normal" }) do
      local host = caller_buffer()
      local w = window(host, 25, 0, { height = 5 })
      local old_tick = tick(host)
      local rows = make({ client = "A" })
      local allocated, clean, err, nested
      api.nvim_create_autocmd("BufNew", {
        once = true,
        callback = function(ev)
          allocated = ev.buf
          if route == "client" then
            clean, err = pcall(devon.close_all, { client = "A" })
          elseif route == "normal" then
            nested = pcall(rows.mount, rows, w)
            clean, err = pcall(devon.close_all, { client = "unrelated" })
          else
            clean, err = pcall(devon.close_all)
          end
        end,
      })
      local delete = api.nvim_buf_delete
      if route == "retry" then
        api.nvim_buf_delete = function(target, ...)
          if target == allocated then
            error("veto")
          end
          return delete(target, ...)
        end
      end
      local mounted = pcall(rows.mount, rows, w)
      api.nvim_buf_delete = delete
      assert(clean, err)
      local updated = pcall(rows.set_state, rows, "loading", "late")
      checkpoint()
      expect(route == "normal", mounted, "mount during " .. route)
      expect(route == "normal", updated, "update during " .. route)
      if route == "normal" then
        expect(false, nested, "reentrant allocation cannot replace the in-flight mount")
        drain(rows)
        assert(api.nvim_win_get_buf(w) == allocated and lines(allocated)[1]:find("late", 1, true))
      elseif route == "retry" then
        assert(api.nvim_buf_is_valid(allocated) and not buf.record(allocated).writer_token)
      else
        assert(not api.nvim_buf_is_valid(allocated))
      end
      devon.close_all()
      assert(api.nvim_win_get_buf(w) == host and old_tick == tick(host))
      assert(not api.nvim_buf_is_valid(allocated) and not rows.registry_id)
      assert(rawequal(token, buf.record(lent).writer_token))
      api.nvim_win_close(w, true)
      api.nvim_buf_delete(host, { force = true })
    end
  end
  other:destroy()
  api.nvim_win_close(other_win, true)
  api.nvim_buf_delete(lent, { force = true })
end

function cases.cleanup_during_first_attach()
  for _, kind in ipairs({ "table", "tree" }) do
    for _, direct in ipairs({ false, true }) do
      local b = caller_buffer({ "HOST" })
      local host = api.nvim_get_current_buf()
      local w = window(direct and b or host, 25, 0, { height = 5 })
      local t = tick(b)
      local rows = devon[kind].new({
        client = "retiring",
        bufnr = b,
        attachment = "lent_display",
        columns = { { id = "x", title = "X" } },
      })
      rows:set_state("loading", "late")
      local closed, unsubscribed = false, 0
      local function cleanup()
        devon.close_all({ client = "retiring" })
        closed = true
      end
      local ok, err
      if direct then
        rows:attach({
          bufnr = b,
          winid = w,
          generation = 1,
          pane = "output",
          attachment = "lent_display",
          on_dispose = function()
            cleanup()
            return function()
              unsubscribed = unsubscribed + 1
            end
          end,
        })
      else
        api.nvim_create_autocmd("BufWinEnter", { once = true, buffer = b, callback = cleanup })
        ok, err = pcall(rows.mount, rows, w)
      end
      assert(closed)
      checkpoint()
      expect({ "HOST" }, lines(b), kind .. " no late output")
      expect(t, tick(b), "no transient edits")
      expect(direct and b or host, api.nvim_win_get_buf(w), "host binding")
      assert(not (buf.record(b) or {}).writer_token)
      expect(direct and 1 or 0, unsubscribed, "dispose returned after cleanup")
      if not direct then
        assert(not ok and tostring(err):find("raw mount lost", 1, true), tostring(err))
      end
      local other = devon.log.new({ bufnr = b, client = "survivor" })
      other:set_state("error", "next")
      devon.close_all({ client = "retiring" })
      checkpoint()
      expect({ "next" }, lines(b), "later owner survives")
      other:destroy()
      api.nvim_win_close(w, true)
      api.nvim_buf_delete(b, { force = true })
    end
  end
end

function cases.direct_scratch_attachment()
  for _, kind in ipairs({ "table", "tree" }) do
    for _, route in ipairs({ "detach", "destroy", "abort" }) do
      local source = devon.log.new({ client = "producer" })
      local b = source:bufnr()
      source:detach()
      local w = window(b, 25, 0)
      local sink = devon[kind].new({ client = "consumer", columns = { { id = "x", title = "X" } } })
      local ctx = {
        pane = "output",
        generation = 1,
        bufnr = b,
        winid = w,
        attachment = "owned_display",
        on_dispose = function(dispose)
          if route == "abort" then
            dispose()
          end
          return function() end
        end,
      }
      sink:attach(ctx)
      if route ~= "abort" then
        sink:set_state("loading", "successor")
        drain(sink)
        assert(lines(b)[1]:find("successor", 1, true))
      end
      devon.close_all({ client = "producer" })
      if route ~= "abort" then
        assert(api.nvim_win_is_valid(w) and api.nvim_buf_is_valid(b))
        sink:set_state("error", "next")
        drain(sink)
        assert(lines(b)[1]:find("next", 1, true))
        if route == "detach" then
          sink:detach(ctx)
          assert(not api.nvim_buf_is_valid(b))
        end
      else
        assert(not api.nvim_buf_is_valid(b))
      end
      devon.close_all({ client = "consumer" })
      assert(not api.nvim_buf_is_valid(b))
      sink:destroy()
    end
  end
end

function cases.aborted_scratch_adoption()
  for _, route in ipairs({ "dispose", "throw", "writer" }) do
    local creator = devon.log.new({ client = "old" })
    local b = creator:bufnr()
    creator:detach()
    if route == "writer" then
      local token = buf.attach(b, "owned_display", { ns = api.nvim_create_namespace("") })
      expect_error(function()
        devon.close_all({ client = "old" })
      end, "writer")
      assert(rawequal(buf.record(b).writer_token, token))
      buf.detach(b, token)
    else
      local tree = devon.tree.new({ client = "new", bufnr = b })
      local ok = pcall(tree.attach, tree, {
        bufnr = b,
        attachment = "owned_display",
        on_dispose = function(dispose)
          if route == "throw" then
            error("veto")
          end
          dispose()
        end,
      })
      assert(ok == (route == "dispose"))
    end
    devon.close_all({ client = "old" })
    devon.close_all({ client = "new" })
    assert(not api.nvim_buf_is_valid(b), route)
  end
end

function cases.shared_scratch_lifetime()
  for _, kind in ipairs({ "table", "tree" }) do
    local function make(client, b)
      return devon[kind].new({
        client = client,
        bufnr = b,
        show_header = false,
        columns = kind == "table" and { { id = "label", title = "Label" } } or nil,
      })
    end
    local host = api.nvim_get_current_buf()
    local w = window(host, 40, 0)
    local old = make("old")
    old:mount(w)
    local b = api.nvim_win_get_buf(w)
    old:detach()
    local new = make("new", b)
    new:mount(w)
    local writer = assert(buf.record(b).writer_token)
    devon.close_all({ client = "old" })
    old:destroy()
    assert(api.nvim_buf_is_valid(b) and api.nvim_win_is_valid(w), kind)
    assert(rawequal(writer, buf.record(b).writer_token))
    new:render({ { id = "next", label = "Next", cells = { label = "Next" } } })
    drain(new)
    expect("next", new:current_id(w), "successor still paints")
    devon.close_all({ client = "new" })
    expect(host, api.nvim_win_get_buf(w), "restore original window")
    assert(not api.nvim_buf_is_valid(b))
    api.nvim_win_close(w, true)
  end
end

function cases.raw_mount_restores_view_and_owned_chrome()
  local original = caller_buffer({ "first", "second", "third", "fourth" })
  local winid = window(
    original,
    60,
    0,
    { border = "rounded", title = "Caller title", footer = "Caller hint", footer_pos = "center" }
  )
  local prior_view = view(winid, 3, 1)
  local prior_config = api.nvim_win_get_config(winid)
  local widget = small_table({
    columns = {
      { id = "label", title = "Label", width = 40 },
      { id = "detail", title = "Detail", width = 25 },
    },
  })
  widget:render({ row("a", "ready") })
  widget:mount(winid)
  drain(widget)
  local scratch = api.nvim_win_get_buf(winid)
  expect("owned_display", buf.record(scratch).mode, "raw mount creates a managed display buffer")
  local config = api.nvim_win_get_config(winid)
  expect(prior_config.title, config.title, "widget contribution preserves native title")
  local footer = footer_text(winid)
  assert(
    footer:find("Caller hint", 1, true) and footer:find("+1 cols", 1, true),
    "raw footer composes the caller hint and hidden-column contribution"
  )
  api.nvim_win_set_config(winid, { width = 100 })
  widget:on_resize()
  drain(widget)
  config = api.nvim_win_get_config(winid)
  expect(
    prior_config.footer,
    config.footer,
    "wider raw window withdraws its own footer contribution"
  )
  expect(
    prior_config.footer_pos,
    config.footer_pos,
    "withdrawal restores the caller footer position"
  )
  api.nvim_win_set_config(winid, { width = 60 })
  widget:on_resize()
  drain(widget)
  widget:detach()
  expect(original, api.nvim_win_get_buf(winid), "raw detach restores the original buffer")
  expect(prior_view, view(winid), "raw detach restores the original view")
  expect(
    prior_config.footer,
    api.nvim_win_get_config(winid).footer,
    "raw detach restores the original footer"
  )

  widget:mount(winid)
  drain(widget)
  expect(scratch, api.nvim_win_get_buf(winid), "raw remount reuses its owned scratch")
  local successor = caller_buffer({ "successor" })
  api.nvim_win_set_config(winid, { footer = "Successor hint" })
  api.nvim_win_set_buf(winid, successor)
  widget:detach()
  expect(successor, api.nvim_win_get_buf(winid), "stale detach preserves a redirected raw buffer")
  expect("Successor hint", footer_text(winid), "stale detach preserves replacement chrome")

  local borderless = window(original, 60, 10)
  vim.wo[borderless].winbar = "Caller winbar"
  widget:mount(borderless)
  drain(widget)
  local contribution = vim.wo[borderless].winbar
  assert(contribution:find("+1 cols", 1, true), "borderless raw window uses the winbar")
  widget:detach()
  expect("Caller winbar", vim.wo[borderless].winbar, "raw detach restores the caller winbar")

  widget:mount(borderless)
  drain(widget)
  api.nvim_win_set_buf(borderless, successor)
  vim.wo[borderless].winbar = contribution
  widget:detach()
  expect(
    contribution,
    vim.wo[borderless].winbar,
    "stale detach preserves the redirected buffer's winbar"
  )
  widget:destroy()
  expect(false, api.nvim_buf_is_valid(scratch), "destroy releases its raw scratch after detaching")
end

function cases.row_updates_wait_for_host_textlock()
  for _, kind in ipairs({ "table", "tree" }) do
    for _, destroy in ipairs({ false, true }) do
      local widget = kind == "tree" and tree_widget.new() or small_table()
      local function inputs(id)
        return { kind == "tree" and { id = id, label = id } or row(id, id) }
      end
      local host, target = caller_buffer(), caller_buffer()
      local winid = window(target, 40, 0)
      widget:attach(context(target, winid))
      widget:render(inputs("before"))
      drain(widget)
      local source, before = widget:selection_source(), tick(target)
      local writes = 0
      assert(api.nvim_buf_attach(target, false, {
        on_lines = function()
          writes = writes + 1
        end,
      }))
      assert(api.nvim_buf_attach(host, false, {
        on_lines = function()
          -- Scheduled Lua may run in a nested event loop while the host is editing.
          widget:render(inputs("intermediate"))
          vim.wait(15)
          widget:render(inputs("latest"))
          api.nvim_exec_autocmds("SafeState", {})
          vim.wait(15)
          return true
        end,
      }))
      api.nvim_buf_set_lines(host, 0, -1, true, { "host edit" })
      expect(before, tick(target), "no writes inside textlock")
      expect("before", source.id_at(1), "keep the committed projection while locked")
      assert(widget:get("latest"), "model acceptance remains synchronous")
      if destroy then
        widget:destroy()
      end
      api.nvim_exec_autocmds("SafeState", {})
      drain(widget)
      if destroy then
        expect(0, writes, "destroy cancels the deferred paint")
      else
        expect(1, writes, "unlock paints only the final input")
        expect("latest", source.id_at(1), "publish the committed projection")
        assert(lines(target)[1]:find("latest", 1, true))
        widget:destroy()
      end
      api.nvim_win_close(winid, true)
      api.nvim_buf_delete(host, { force = true })
      api.nvim_buf_delete(target, { force = true })
    end
  end
end

local function expect_empty_projection(widget, source)
  expect({}, widget.projection.row_to_id, "failed paint clears row-to-ID map")
  expect({}, widget.projection.id_to_row, "failed paint clears ID-to-row map")
  expect({}, widget.projection.row_meta, "failed paint clears committed metadata")
  expect(nil, source.id_at(1), "failed paint clears live row ID")
  expect(nil, source.item_at(1), "failed paint clears live item")
end

function cases.failed_paints_retry_once_and_fresh_input_or_attachment_recovers()
  for _, throwing in ipairs({ false, true }) do
    local widget, input
    if throwing then
      widget = tree_widget.new()
      input = function(id)
        return { { id = id, label = id, data = id } }
      end
    else
      widget = small_table()
      input = function(id)
        return { row(id, id, id) }
      end
    end
    local bufnr = caller_buffer()
    local winid = window(bufnr, 60, 0)
    local ctx = context(bufnr, winid)
    widget:attach(ctx)
    widget:render(input("before"))
    drain(widget)
    local attempts, errors = 0, { {}, {} }
    local source = widget:selection_source()
    with_apply(function(original)
      return function(...)
        attempts = attempts + 1
        if attempts > 2 then
          return original(...)
        end
        if throwing then
          api.nvim_buf_set_text(bufnr, 0, 0, 0, 0, { "partial " })
          error(errors[attempts], 0)
        end
        return {}, false
      end
    end, function()
      widget:render(input("latest"))
      for attempt = 1, 2 do
        local ok, err = pcall(widget.coalescer.flush)
        expect(not throwing, ok, "only a throwing paint propagates an error")
        if throwing then
          assert(rawequal(errors[attempt], err), "original error propagates unchanged")
        end
        expect(attempt, attempts, "each failure gets at most one follow-up paint")
        expect_empty_projection(widget, source)
      end
      widget:render(input("latest"))
      widget:on_resize(ctx)
      drain(widget)
      expect(2, attempts, "unchanged input and geometry cannot renew exhausted recovery")

      if throwing then
        widget:detach(ctx)
        widget:attach(context(bufnr, winid))
      else
        widget:render(input("fresh"))
      end
      drain(widget)
      local recovered_id = throwing and "latest" or "fresh"
      expect(3, attempts, "fresh attachment or changed model enables another paint")
      expect(recovered_id, source.id_at(1), "fresh commit republishes row ID")
      expect(recovered_id, source.item_at(1), "fresh commit republishes row metadata")
    end)
    widget:destroy()
    api.nvim_win_close(winid, true)
  end
end

function cases.recovery_requires_exact_writer_at_scheduling_and_delivery()
  for _, lost_during_paint in ipairs({ true, false }) do
    local bufnr = caller_buffer()
    local winid = window(bufnr, 60, 0)
    local widget = small_table()
    local ctx = context(bufnr, winid)
    widget:attach(ctx)
    widget:render({ row("before", "Before") })
    drain(widget)
    local source, calls = widget:selection_source(), 0
    local record = buf.record(bufnr)
    local competitor
    local function replace_writer()
      buf.detach(bufnr, record.writer_token)
      competitor = buf.attach(bufnr, "lent_display", { ns = record.text_writer })
    end
    with_apply(function()
      return function()
        calls = calls + 1
        if lost_during_paint then
          replace_writer()
        end
        return {}, false
      end
    end, function()
      widget:render({ row("after", "After") })
      widget.coalescer.flush()
      expect_empty_projection(widget, source)
      expect(
        not lost_during_paint,
        widget.pending_recovery ~= nil,
        "recovery is scheduled only with a live writer"
      )
      if not lost_during_paint then
        replace_writer()
      end
      drain(widget)
      expect(1, calls, "a foreign grant with the same namespace cannot paint a retry")
      expect_empty_projection(widget, source)
      widget:detach(ctx)
      assert(
        rawequal(competitor, buf.record(bufnr).writer_token),
        "old detach preserves the successor grant"
      )
    end)
    buf.detach(bufnr, competitor)
    widget:attach(context(bufnr, winid))
    drain(widget)
    expect("after", source.id_at(1), "fresh attachment paints the accepted data")
    widget:destroy()
    api.nvim_win_close(winid, true)
  end
end

function cases.reused_table_display()
  dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/display_lifecycle.lua").reused_display(
    "table",
    true
  )
end

function cases.reused_tree_display()
  dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/display_lifecycle.lua").reused_display(
    "tree",
    true
  )
end

local function record_result(failures, name, result)
  if result.code ~= 0 or result.signal ~= 0 then
    failures[#failures + 1] = ("%s (exit %d, signal %d)\n%s%s"):format(
      name,
      result.code,
      result.signal,
      result.stdout or "",
      result.stderr or ""
    )
  end
end

dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/telemetry.lua")(
  cases,
  expect,
  drain,
  lines,
  window,
  view,
  offset,
  marks,
  with_apply
)

function cases.child_exit_status()
  local failures = {}
  record_result(
    failures,
    "interrupted",
    { code = 0, signal = 15, stdout = "out\n", stderr = "err" }
  )
  record_result(failures, "failed", { code = 7, signal = 0 })
  record_result(failures, "timed out", { code = 124, signal = 15 })
  record_result(failures, "passed", { code = 0, signal = 0 })
  expect({
    "interrupted (exit 0, signal 15)\nout\nerr",
    "failed (exit 7, signal 0)\n",
    "timed out (exit 124, signal 15)\n",
  }, failures, "every unsuccessful child reaches the suite report")
end

if arg[1] then
  vim.o.columns, vim.o.lines = 140, 40
  vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 0, 0, 1
  vim.o.scrolloff, vim.o.sidescrolloff = 0, 0
  vim.o.termguicolors = false
  -- Each test process has its own window geometry and lazy theme state.
  assert(cases[arg[1]], "unknown table/tree case " .. arg[1])()
  return
end

local script = fn.fnamemodify(arg[0], ":p")
local names = vim.tbl_keys(cases)
table.sort(names)
local failures = {}
for _, name in ipairs(names) do
  local result = vim
    .system({
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "--noplugin",
      "-l",
      script,
      name,
      vim.o.runtimepath,
    }, { text = true, timeout = 10000 })
    :wait()
  record_result(failures, name, result)
end
assert(#failures == 0, table.concat(failures, "\n"))
