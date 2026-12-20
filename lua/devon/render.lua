local buf = require("devon.buf")
local guard = require("devon.guard")
local text = require("devon.text")
local theme = require("devon.theme")

local api, fn = vim.api, vim.fn
local M = {}
-- nvim_buf_set_extmark's native highlight priority when none is supplied.
local default_priority = 4096

---@class RenderSpan: DevonSpan
---@field ids? integer[]
---@field stack_group? string

---@class RenderCache
---@field prev_lines string[]
---@field prev_spans RenderSpan[][]
---@field changedtick integer
---@field id_to_row table<string, integer>
---@field row_to_id table<integer, string>
---@field row_meta table<integer, table>

---@type table<integer, { caches: table<integer, RenderCache>, wipeout: integer, lifetime: DevonBufferLifetime }>
local tracked = {}
local stack_groups = {}
local stack_refresh_registered = false

local function is_integer(value)
  return type(value) == "number" and value % 1 == 0
end

local function resolve_bufnr(bufnr)
  if bufnr == 0 then
    return api.nvim_get_current_buf()
  end
  if is_integer(bufnr) and bufnr > 0 then
    return bufnr
  end
end

local function check_namespace(ns)
  -- Extmark namespaces are uint32_t, with the last value reserved for all namespaces.
  assert(is_integer(ns) and ns > 0 and ns < 0xFFFFFFFF, "invalid render namespace")
end

local function render_record(bufnr)
  local rec = buf.record(bufnr)
  assert(rec or not buf._pending_borrow(bufnr), "buffer does not allow render text writes")
  return rec
end

local function authorize(bufnr, ns)
  local rec = render_record(bufnr)
  if rec then
    assert(
      rec.mode == "owned_display" or rec.mode == "owned_editable" or rec.mode == "lent_display",
      "buffer does not allow render text writes"
    )
    assert(rec.text_writer == ns, "render namespace is not the buffer's text writer")
    assert(rec.writer_token ~= nil, "render buffer has no writer grant")
  else
    assert(vim.bo[bufnr].modifiable, "unregistered render buffer must be modifiable")
  end
  return rec
end

local function same_grant(live, ns, expected)
  if not expected then
    return live == nil
  end
  return live
    and live.mode == expected.mode
    and live.text_writer == ns
    and rawequal(live.writer_token, expected.writer_token)
end

local is_boundary = text._is_boundary
local valid_utf8 = text._valid_utf8
local check_highlight = text._check_highlight

M._check_highlight = check_highlight
M._valid_utf8 = valid_utf8

local function prepare(doc, opts)
  assert(type(doc) == "table" and vim.islist(doc.lines), "render doc.lines must be a list")
  assert(opts == nil or type(opts) == "table", "render options must be a table")
  opts = opts or {}
  local padding = opts.padding
  if padding == nil then
    padding = 0
  end
  assert(is_integer(padding) and padding >= 0 and padding < 0x80000000, "invalid render padding")
  local highlights = opts.highlights
  if highlights ~= nil then
    assert(type(highlights) == "table", "render highlights must be a remap table")
    for from, to in pairs(highlights) do
      assert(
        type(from) == "string" and type(to) == "string",
        "render highlight remaps must use strings"
      )
    end
  end

  local lines, spans_by_row = {}, {}
  local id_to_row, row_to_id, row_meta = {}, {}, {}
  local leading
  for row, line in ipairs(doc.lines) do
    assert(type(line) == "table" and type(line.text) == "string", "render line must contain text")
    local str = line.text
    assert(not str:find("[%z\r\n]"), "render line contains a line break or NUL")
    assert(valid_utf8(str), "render line must be valid UTF-8")

    local id = line.id
    if id ~= nil then
      assert(type(id) == "string", "render line id must be a string")
      assert(not id_to_row[id], "duplicate render line id: " .. id)
      id_to_row[id], row_to_id[row] = row, id
    end
    assert(line.depth == nil or is_integer(line.depth), "render line depth must be an integer")
    assert(line.meta == nil or type(line.meta) == "table", "render line meta must be a table")
    row_meta[row] = line.meta

    local offset = 0
    if str ~= "" and padding > 0 then
      leading = leading or string.rep(" ", padding)
      offset = #leading
    end
    lines[row] = offset > 0 and leading .. str or str

    local spans = line.spans
    assert(spans == nil or vim.islist(spans), "render line spans must be a list")
    local applied = {}
    for _, span in ipairs(spans or {}) do
      assert(type(span) == "table", "render span must be a table")
      local first, last = span[1], span[2]
      assert(
        is_integer(first) and is_integer(last) and 0 <= first and first <= last and last <= #str,
        "render span has an invalid byte range"
      )
      assert(
        is_boundary(str, first) and is_boundary(str, last),
        "render span splits a UTF-8 character"
      )
      check_highlight(span.hl)
      local hl = theme.resolve_hl(span.hl, highlights)
      check_highlight(hl)
      local priority = span.priority
      text._check_priority(priority)
      if first < last then
        applied[#applied + 1] = { first + offset, last + offset, hl = hl, priority = priority }
      end
    end
    spans_by_row[row] = applied
  end

  if #lines == 0 then
    lines[1], spans_by_row[1] = "", {}
  end
  return {
    lines = lines,
    spans = spans_by_row,
    id_to_row = id_to_row,
    row_to_id = row_to_id,
    row_meta = row_meta,
  }
end

-- A composed display must validate the entire document before changing buffers.
function M._validate_doc(doc)
  prepare(doc)
end

local attributes =
  { "bold", "standout", "strikethrough", "italic", "reverse", "altfont", "nocombine" }
local underlines = { "underline", "undercurl", "underdouble", "underdotted", "underdashed" }

local function merge_attributes(result, layer)
  if layer.nocombine then
    result = {}
  end
  for _, attr in ipairs(attributes) do
    if layer[attr] then
      result[attr] = true
    end
  end
  for _, attr in ipairs(underlines) do
    if layer[attr] then
      for _, previous in ipairs(underlines) do
        result[previous] = nil
      end
      result[attr] = true
      break
    end
  end
  return result
end

local function refresh_stack(name, groups)
  local colors, gui, cterm = {}, {}, {}
  for _, group in ipairs(groups) do
    local layer = api.nvim_get_hl(0, { name = group, link = false, create = false })
    gui = merge_attributes(gui, layer)
    cterm = merge_attributes(cterm, layer.cterm or {})
    for _, attr in ipairs({ "fg", "bg", "sp", "ctermfg", "ctermbg", "blend" }) do
      if layer[attr] ~= nil then
        colors[attr] = layer[attr]
      end
    end
    if layer.fg ~= nil or layer.ctermfg ~= nil or layer.nocombine then
      colors.fg_indexed = layer.fg_indexed
    end
    if layer.bg ~= nil or layer.ctermbg ~= nil or layer.nocombine then
      colors.bg_indexed = layer.bg_indexed
    end
    colors.url = colors.url or layer.url
  end
  local attrs = vim.tbl_extend("force", colors, gui, { cterm = cterm })
  local live = api.nvim_get_hl(0, { name = name, link = true, create = false })
  live.cterm = live.cterm or {}
  if not vim.deep_equal(live, attrs) then
    api.nvim_set_hl(0, name, vim.tbl_extend("force", attrs, { force = true }))
  end
end

local function composed_group(groups)
  local key = table.concat(groups, ":"):lower()
  if stack_groups[key] then
    return stack_groups[key]
  end
  local prefix = "_devon_span_" .. vim.fn.sha256(key)
  local name, suffix = prefix, 0
  while vim.fn.hlexists(name) == 1 do
    suffix = suffix + 1
    name = prefix .. "_" .. suffix
  end
  stack_groups[key] = name
  if not stack_refresh_registered then
    theme._on_theme_change(function()
      local seen = {}
      for _, entry in pairs(tracked) do
        for _, cache in pairs(entry.caches) do
          for _, spans in ipairs(cache.prev_spans) do
            for _, span in ipairs(spans) do
              local name = span.stack_group
              if name and not seen[name] then
                refresh_stack(name, span.hl)
                seen[name] = true
              end
            end
          end
        end
      end
    end)
    stack_refresh_registered = true
  end
  return name
end

local function untrack(bufnr, entry)
  tracked[bufnr] = nil
  pcall(api.nvim_del_autocmd, entry.wipeout)
  buf._unpin_buffer(entry.lifetime, entry)
end

local function arm_wipeout(bufnr, entry)
  local function on_wipeout()
    local check
    local function verify()
      local active = tracked[bufnr] == entry
      local valid = active and buf._same_buffer(entry.lifetime)
      -- A later handler can drain scheduled callbacks while the autocmd is still running.
      if valid and vim.fn.state("x") ~= "" then
        check = check or vim.uv.new_check()
        if check then
          check:start(function()
            check:stop()
            vim.schedule(verify)
          end)
        end
        return
      end
      if check then
        check:close()
      end
      if not active then
        return
      end
      if not valid then
        untrack(bufnr, entry)
        return
      end
      for _, autocmd in ipairs(api.nvim_get_autocmds({ event = "BufWipeout", buffer = bufnr })) do
        if autocmd.id == entry.wipeout then
          return
        end
      end
      -- A veto can leave the buffer valid after Neovim removes its local autocmds.
      arm_wipeout(bufnr, entry)
    end
    vim.schedule(verify)
  end

  entry.wipeout = api.nvim_create_autocmd("BufWipeout", {
    buffer = bufnr,
    desc = "Clear Devon render cache",
    callback = on_wipeout,
  })
end

local function invalidate(bufnr, ns)
  local entry = tracked[bufnr]
  if entry then
    entry.caches[ns] = nil
    if not next(entry.caches) then
      untrack(bufnr, entry)
    end
  end
end

local function first_changed(old, new)
  for row = 1, math.max(#old, #new) do
    if old[row] ~= new[row] then
      return row
    end
  end
end

local function named_marks_by_row(bufnr)
  local rows = {}
  local function collect(marks)
    for _, mark in ipairs(marks) do
      local pos = mark.pos
      if pos[1] == bufnr and mark.mark:match("^'[A-Za-z]$") then
        rows[pos[2]] = rows[pos[2]] or {}
        table.insert(rows[pos[2]], mark)
      end
    end
  end
  collect(vim.fn.getmarklist(bufnr))
  collect(vim.fn.getmarklist())
  return rows
end

local function restore_named_marks(bufnr, row, marks, prefix, last, byte_delta)
  local maxcol = vim.v.maxcol
  for _, mark in ipairs(marks) do
    local col = mark.pos[3]
    -- getmarklist() uses one-based columns except for the end-of-line sentinel.
    local end_of_line = col == maxcol
    if end_of_line or col <= prefix or col > last then
      if not end_of_line and col > last then
        col = col + byte_delta
      end
      local live = api.nvim_buf_get_mark(bufnr, mark.mark:sub(2))
      if live[1] ~= row or live[2] ~= (end_of_line and maxcol or col - 1) then
        assert(
          vim.fn.setpos(mark.mark, { bufnr, row, col, mark.pos[4] }) == 0,
          "could not restore render mark"
        )
      end
    end
  end
end

local function patch_row(bufnr, row, old, new, marks, check_access)
  local limit = math.min(#old, #new)
  local prefix = 0
  while prefix < limit and old:byte(prefix + 1) == new:byte(prefix + 1) do
    prefix = prefix + 1
  end
  while prefix > 0 and not (is_boundary(old, prefix) and is_boundary(new, prefix)) do
    prefix = prefix - 1
  end

  local suffix = 0
  while suffix < limit - prefix and old:byte(#old - suffix) == new:byte(#new - suffix) do
    suffix = suffix + 1
  end
  while suffix > 0 and not (is_boundary(old, #old - suffix) and is_boundary(new, #new - suffix)) do
    suffix = suffix - 1
  end

  local last = #old - suffix
  check_access(true)
  api.nvim_buf_set_text(bufnr, row - 1, prefix, row - 1, last, {
    new:sub(prefix + 1, #new - suffix),
  })
  check_access()

  -- Named marks must follow the unaffected suffix when its byte column changes.
  if marks then
    restore_named_marks(bufnr, row, marks, prefix, last, #new - #old)
  end
end

local function slice(lines, first, last)
  local result = {}
  for row = first, last do
    result[#result + 1] = lines[row]
  end
  return result
end

local function diff_runs(old, new, first)
  local old_last, new_last = #old, #new
  while old_last >= first and new_last >= first and old[old_last] == new[new_last] do
    old_last, new_last = old_last - 1, new_last - 1
  end
  if old_last < first or new_last < first then
    return { { first, old_last - first + 1, first, new_last - first + 1 } }
  end

  -- Diff the remaining rows so separated edits leave the rows between them intact.
  local hunks = vim.text.diff(
    table.concat(old, "\n", first, old_last) .. "\n",
    table.concat(new, "\n", first, new_last) .. "\n",
    { result_type = "indices" }
  )
  -- Diff reports an empty side by the row preceding it. Normalize both starts.
  for _, hunk in ipairs(hunks) do
    hunk[1] = first - 1 + hunk[1] + (hunk[2] == 0 and 1 or 0)
    hunk[3] = first - 1 + hunk[3] + (hunk[4] == 0 and 1 or 0)
  end
  return hunks
end

local function patch_runs(bufnr, new, hunks, check_access)
  for i = #hunks, 1, -1 do
    local old_row, old_count, new_row, new_count = unpack(hunks[i])
    local start = old_row - 1
    check_access(true)
    api.nvim_buf_set_lines(
      bufnr,
      start,
      start + old_count,
      true,
      slice(new, new_row, new_row + new_count - 1)
    )
    check_access()
  end
  return #hunks
end

local function patch_rows(bufnr, old, new, first, check_access)
  local marks = named_marks_by_row(bufnr)
  local writes = 0
  for row = first, #new do
    if old[row] ~= new[row] then
      patch_row(bufnr, row, old[row], new[row], marks[row], check_access)
      writes = writes + 1
    end
  end
  return writes
end

local function write_text(bufnr, ns, rec, tick, check_access, patch)
  local function sync_undo()
    api.nvim_buf_call(bufnr, function()
      check_access()
      vim.cmd("noautocmd let &l:undolevels = &l:undolevels")
    end)
  end

  local lent = rec and rec.mode == "lent_display"
  if lent then
    -- Bracket the patch with undo boundaries while the lent grant is live.
    sync_undo()
  end
  check_access()
  local options = vim.bo[bufnr]
  local unlock = not options.modifiable
  local ok, count, tick_after_writes = pcall(function()
    if unlock then
      options.modifiable = true
    end
    check_access(true)
    assert(api.nvim_buf_get_changedtick(bufnr) == tick, "render buffer changed before text patch")
    return patch(), api.nvim_buf_get_changedtick(bufnr)
  end)
  local restored, restore_error = pcall(function()
    if not (unlock or lent) or not api.nvim_buf_is_valid(bufnr) then
      return
    end
    local live = buf.record(bufnr)
    local has_grant = same_grant(live, ns, rec)
    -- An OptionSet handler can replace the writer on a display buffer mid-unlock.
    local owned_display = live and live.owned and live.mode == "owned_display"
    local owned_without_writer = rec
      and rec.owned
      and live
      and live.owned
      and live.mode == rec.mode
      and not live.writer_token
    if unlock and (has_grant or owned_display or owned_without_writer) and options.modifiable then
      options.modifiable = false
    end
    if lent and has_grant and api.nvim_buf_is_loaded(bufnr) then
      check_access()
      sync_undo()
    end
  end)
  if not ok then
    error(count, 0)
  end
  if not restored then
    error(restore_error, 0)
  end
  return count, tick_after_writes
end

local function span_key(row, first, last, span)
  local groups = type(span.hl) == "table" and table.concat(span.hl, ":") or span.hl
  local priority = span.priority or default_priority
  return ("%d:%d:%d:%d:%s"):format(row, first, last, priority, groups:lower())
end

local function stack_matches(span, anchor, marks, mark_index_by_id)
  local groups = span.stack_group or span.hl
  local priority = span.priority or default_priority
  local last_index = 0
  for layer, id in ipairs(span.ids) do
    local index = mark_index_by_id[id]
    if not index or index <= last_index then
      return false
    end
    local mark = marks[index]
    local detail = mark[4]
    local group = groups
    if type(groups) == "table" then
      -- A native array reports only the last highlight group.
      group = groups[#span.ids == 1 and #groups or layer]
    end
    if
      mark[2] ~= anchor[2]
      or mark[3] ~= anchor[3]
      or detail.end_row ~= anchor[2]
      or detail.end_col ~= anchor[4].end_col
      or detail.priority ~= priority
      or type(detail.hl_group) ~= "string"
      or detail.hl_group:lower() ~= group:lower()
      or detail.invalid
      or detail.hl_eol
      or not detail.right_gravity
      or detail.end_right_gravity
    then
      return false
    end
    last_index = index
  end
  return true
end

local function reuse_spans(bufnr, ns, spans_by_row, previous, check_access)
  local marks = api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { details = true })
  local mark_index_by_id = {}
  for index, mark in ipairs(marks) do
    mark_index_by_id[mark[1]] = index
  end

  -- Index cached spans at their live positions after the buffer's edits.
  -- Walk backward so duplicate spans can be reused in their original order.
  local reusable, next_match = {}, {}
  for row = #previous, 1, -1 do
    local spans = previous[row]
    for i = #spans, 1, -1 do
      local span = spans[i]
      local anchor = marks[mark_index_by_id[span.ids[1]]]
      local last = anchor and anchor[4].end_col
      if last and anchor[3] < last and stack_matches(span, anchor, marks, mark_index_by_id) then
        local key = span_key(anchor[2], anchor[3], last, span)
        next_match[span], reusable[key] = reusable[key], span
      end
    end
  end
  for row, spans in ipairs(spans_by_row) do
    for _, span in ipairs(spans) do
      local key = span_key(row - 1, span[1], span[2], span)
      local match = reusable[key]
      if match then
        reusable[key] = next_match[match]
        span.ids, span.stack_group = match.ids, match.stack_group
        for _, id in ipairs(span.ids) do
          mark_index_by_id[id] = nil
        end
      end
    end
  end
  for _, mark in ipairs(marks) do
    local id = mark[1]
    if mark_index_by_id[id] then
      check_access()
      api.nvim_buf_del_extmark(bufnr, ns, id)
    end
  end
end

local function write_span(bufnr, ns, row, span, check_access)
  local function put(group)
    check_access()
    return api.nvim_buf_set_extmark(bufnr, ns, row, span[1], {
      end_row = row,
      end_col = span[2],
      hl_group = group,
      priority = span.priority,
    })
  end

  local groups = span.hl
  if
    not span.priority
    or span.priority == default_priority
    or type(groups) == "string"
    or #groups == 1
  then
    return { put(groups) }
  end

  -- Native arrays assign only their first layer the supplied priority.
  -- Equal-priority ranges combine in mark-tree traversal order, which can vary for tied keys.
  -- Use native groups when the order matches so window-local palettes still apply.
  local ids, layers = {}, {}
  ids[1] = put(groups[1])
  layers[ids[1]] = groups[1]
  for i = #groups, 2, -1 do
    ids[i] = put(groups[i])
    layers[ids[i]] = groups[i]
  end
  local position = { row, span[1] }
  local ordered = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(bufnr, ns, position, position, {})) do
    local group = layers[mark[1]]
    if group then
      if group ~= groups[#ordered + 1] then
        break
      end
      ordered[#ordered + 1] = mark[1]
    end
  end
  if #ordered == #groups then
    return ordered
  end

  -- When tied keys land in a different order, a single composed group keeps
  -- every attribute at the requested priority regardless of tree shape.
  for _, id in ipairs(ids) do
    check_access()
    api.nvim_buf_del_extmark(bufnr, ns, id)
  end
  span.stack_group = composed_group(groups)
  return { put(span.stack_group) }
end

local function write_spans(bufnr, ns, spans_by_row, prev_spans, check_access)
  if prev_spans then
    reuse_spans(bufnr, ns, spans_by_row, prev_spans, check_access)
  else
    check_access()
    api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  end
  local refreshed = {}
  for row, spans in ipairs(spans_by_row) do
    for _, span in ipairs(spans) do
      if not span.ids then
        span.ids = write_span(bufnr, ns, row - 1, span, check_access)
      end
      local name = span.stack_group
      if name and not refreshed[name] then
        refresh_stack(name, span.hl)
        refreshed[name] = true
      end
    end
  end
end

---@param bufnr integer
---@param ns integer
---@param doc DevonDoc
---@param opts? { padding?: integer, highlights?: table<string, string> }
---@param writer_token? table Expected exact grant for an engine-owned paint.
---@return { writes: integer, selection: DevonSelectionSource }
---@return boolean committed
local function apply_internal(bufnr, ns, doc, opts, writer_token)
  bufnr = resolve_bufnr(bufnr)
  assert(bufnr and api.nvim_buf_is_valid(bufnr), "invalid render buffer")
  check_namespace(ns)
  local prepared = prepare(doc, opts)
  -- buf.record() snapshots the mode and writer token before any callback can run.
  local rec = authorize(bufnr, ns)
  assert(
    writer_token == nil or (rec and rawequal(rec.writer_token, writer_token)),
    "render buffer writer grant changed"
  )

  local function check_access(needs_modifiable)
    assert(api.nvim_buf_is_loaded(bufnr), "render buffer is no longer loaded")
    assert(same_grant(render_record(bufnr), ns, rec), "render buffer writer grant changed")
    if needs_modifiable or not rec then
      assert(vim.bo[bufnr].modifiable, "render buffer is not modifiable")
    end
  end

  local ok, writes, committed = pcall(function()
    if not api.nvim_buf_is_loaded(bufnr) then
      api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { limit = 0 })
      vim.fn.bufload(bufnr)
    end
    check_access()
    local entry = tracked[bufnr]
    if entry and not buf._same_buffer(entry.lifetime) then
      untrack(bufnr, entry)
      entry = nil
    end
    local cache = entry and entry.caches[ns]
    local tick = api.nvim_buf_get_changedtick(bufnr)
    local tick_matches = cache and cache.changedtick == tick
    local current = tick_matches and cache.prev_lines or api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local first = first_changed(current, prepared.lines)
    local hunks = first
      and #current ~= #prepared.lines
      and diff_runs(current, prepared.lines, first)

    -- Validate a new namespace before making any changes.
    if not cache then
      api.nvim_buf_get_extmarks(bufnr, ns, 0, -1, { limit = 0 })
    end
    local prev_spans = cache and cache.prev_spans

    theme.ensure_highlights()
    local count, tick_after_writes = 0, tick
    if first then
      count, tick_after_writes = write_text(bufnr, ns, rec, tick, check_access, function()
        if hunks then
          return patch_runs(bufnr, prepared.lines, hunks, check_access)
        end
        return patch_rows(bufnr, current, prepared.lines, first, check_access)
      end)
    end

    check_access()
    if
      api.nvim_buf_get_changedtick(bufnr) ~= tick_after_writes
      or (first and not vim.deep_equal(api.nvim_buf_get_lines(bufnr, 0, -1, false), prepared.lines))
    then
      return count, false
    end
    entry = tracked[bufnr]
    if prev_spans and (not entry or entry.caches[ns] ~= cache) then
      -- A text-write callback can clear or replace the cached namespace.
      prev_spans = nil
    end
    write_spans(bufnr, ns, prepared.spans, prev_spans, check_access)
    check_access()
    if api.nvim_buf_get_changedtick(bufnr) ~= tick_after_writes then
      return count, false
    end

    entry = tracked[bufnr]
    if not entry then
      entry = { caches = {}, wipeout = 0 }
      arm_wipeout(bufnr, entry)
      entry.lifetime = buf._pin_buffer(bufnr, entry)
      tracked[bufnr] = entry
    end
    entry.caches[ns] = {
      prev_lines = prepared.lines,
      prev_spans = prepared.spans,
      changedtick = tick_after_writes,
      id_to_row = prepared.id_to_row,
      row_to_id = prepared.row_to_id,
      row_meta = prepared.row_meta,
    }
    return count, true
  end)
  if not committed then
    invalidate(bufnr, ns)
  end
  if not ok then
    error(writes, 0)
  end

  -- A callback may have replaced the document while the write was finishing.
  local row_to_id = committed and prepared.row_to_id or {}
  local row_meta = committed and prepared.row_meta or {}
  return {
    writes = writes,
    selection = {
      id_at = function(row)
        return row_to_id[row]
      end,
      item_at = function(row)
        return row_meta[row]
      end,
    },
  },
    committed
end

M._apply_internal = apply_internal

---@param bufnr integer
---@param ns integer
---@param doc DevonDoc
---@param opts? { padding?: integer, highlights?: table<string, string> }
---@return { writes: integer, selection: DevonSelectionSource }
function M.apply(bufnr, ns, doc, opts)
  local result = apply_internal(bufnr, ns, doc, opts)
  return result
end

local function select_rank(values, rank)
  if #values <= 5 then
    table.sort(values)
    return values[rank]
  end

  -- Median-of-medians bounds the work even when every priority is distinct.
  local medians = {}
  for first = 1, #values, 5 do
    local group = slice(values, first, math.min(first + 4, #values))
    table.sort(group)
    medians[#medians + 1] = group[math.ceil(#group / 2)]
  end
  local pivot = select_rank(medians, math.ceil(#medians / 2))
  local lower, higher = {}, {}
  for _, value in ipairs(values) do
    if value < pivot then
      lower[#lower + 1] = value
    elseif value > pivot then
      higher[#higher + 1] = value
    end
  end
  if rank <= #lower then
    return select_rank(lower, rank)
  elseif rank > #values - #higher then
    return select_rank(higher, rank - (#values - #higher))
  end
  return pivot
end

local function median(entries, field)
  local values = {}
  for i, entry in ipairs(entries) do
    values[i] = entry[field]
  end
  return select_rank(values, math.ceil(#values / 2))
end

local function consume_lowest_priority(candidates, excess, consume)
  while excess > 0 and #candidates > 0 do
    local pivot = median(candidates, "priority")
    local lower, tied, higher = {}, {}, {}
    local lower_cost = 0
    for _, entry in ipairs(candidates) do
      if entry.priority < pivot then
        lower[#lower + 1] = entry
        lower_cost = lower_cost + entry.cost
      elseif entry.priority == pivot then
        tied[#tied + 1] = entry
      else
        higher[#higher + 1] = entry
      end
    end
    if lower_cost >= excess then
      candidates = lower
    else
      for _, entry in ipairs(lower) do
        consume(entry, entry.cost)
      end
      excess = excess - lower_cost
      for i = #tied, 1, -1 do
        if excess <= 0 then
          break
        end
        local entry = tied[i]
        consume(entry, math.min(excess, entry.cost))
        excess = excess - entry.cost
      end
      candidates = higher
    end
  end
end

local function flex_units(weight, scale)
  if scale == math.huge then
    return weight == math.huge and 1 or 0
  end
  return weight / scale
end

local function sum_flex(entries, units, scale)
  for _, entry in ipairs(entries) do
    local weight = entry.flex
    if weight > scale then
      local _, exponent = math.frexp(weight)
      local unit = weight == math.huge and weight or math.ldexp(1, exponent - 1)
      units, scale = units * (scale / unit), unit
    end
    units = units + flex_units(weight, scale)
  end
  return units, scale
end

local function grow_flex(entries, budget)
  local candidates = {}
  for _, entry in ipairs(entries) do
    local room = math.min(budget, entry.limit - entry.width)
    if room > 0 and entry.flex > 0 then
      entry.room = room
      -- Compare cap rates without overflowing for very small weights.
      entry.rate = math.log(room) - math.log(entry.flex)
      candidates[#candidates + 1] = entry
    end
  end

  local free_weight, free_scale = 0, 0
  while budget > 0 and #candidates > 0 do
    local pivot = median(candidates, "rate")
    local lower, tied, higher = {}, {}, {}
    local capped = 0
    for _, entry in ipairs(candidates) do
      if entry.rate < pivot then
        lower[#lower + 1] = entry
        capped = capped + entry.room
      elseif entry.rate == pivot then
        tied[#tied + 1] = entry
        capped = capped + entry.room
      else
        higher[#higher + 1] = entry
      end
    end

    -- At this rate the lower and tied columns have hit their caps. Discard
    -- one side of the median depending on whether that fits the budget.
    local uncapped_weight, uncapped_scale = sum_flex(higher, free_weight, free_scale)
    local at_pivot = tied[1]
    local used = capped
      + at_pivot.room * flex_units(uncapped_scale, at_pivot.flex) * uncapped_weight
    if used <= budget then
      for _, entry in ipairs(vim.list_extend(lower, tied)) do
        entry.width = entry.width + entry.room
        entry.room = nil
      end
      budget = budget - capped
      candidates = higher
    else
      free_weight, free_scale = sum_flex(tied, uncapped_weight, uncapped_scale)
      candidates = lower
    end
  end

  if budget == 0 or free_weight == 0 then
    return
  end
  local remaining = budget
  local fractions = {}
  for _, entry in ipairs(entries) do
    if entry.room then
      local quota = budget * flex_units(entry.flex, free_scale)
      local share = math.min(entry.room, remaining, math.floor(quota / free_weight))
      entry.width = entry.width + share
      remaining = remaining - share
      if share < entry.room then
        entry.fraction = quota - share * free_weight
        fractions[#fractions + 1] = entry.fraction
      end
    end
  end
  if remaining > 0 and #fractions > 0 then
    -- Round by largest remainder, breaking ties in the original column order.
    local cutoff = select_rank(fractions, math.max(1, #fractions - remaining + 1))
    for _, entry in ipairs(entries) do
      if entry.fraction and entry.fraction > cutoff then
        entry.width = entry.width + 1
        remaining = remaining - 1
      end
    end
    for _, entry in ipairs(entries) do
      if remaining == 0 then
        break
      end
      if entry.fraction == cutoff then
        entry.width = entry.width + 1
        remaining = remaining - 1
      end
    end
  end
end

---@param columns DevonColumnSpec[]
---@param raw_widths table<string | integer, integer> Pre-measured display widths
---@param avail_width integer
---@param opts? { gap?: integer, sep_width?: integer, indicator_width?: integer, title_widths?: table<string | integer, integer> }
---@return { visible: DevonColumnSpec[], hidden_count: integer, widths: table<string | integer, integer> }
function M.allocate_columns(columns, raw_widths, avail_width, opts)
  local seen = {}
  for i, col in ipairs(columns) do
    local key = col.id or i
    assert(not seen[key], "duplicate render column id")
    seen[key] = true
  end

  local visible, widths = {}, {}
  if #columns == 0 or avail_width <= 0 then
    return { visible = visible, hidden_count = #columns, widths = widths }
  end

  opts = opts or {}
  local title_widths = opts.title_widths or {}
  local gap = math.max(0, opts.gap or opts.sep_width or 1)
  local total = -gap
  local entries = {}
  for i, col in ipairs(columns) do
    local key = col.id or i
    local fixed = col.width
    local limit = math.max(0, fixed or col.max_width or math.huge)
    local minimum, natural = limit, limit
    if fixed == nil then
      local title_width = title_widths[key] or title_widths[i]
      local raw_width = raw_widths[key] or raw_widths[i] or title_width or 0
      minimum = col.min_width or math.min(4, math.max(1, title_width or raw_width))
      minimum = math.min(limit, math.max(0, minimum))
      natural = math.min(limit, math.max(raw_width, minimum))
    end
    entries[i] = {
      key = key,
      width = minimum,
      natural = natural,
      limit = limit,
      cost = minimum + gap,
      priority = col.priority or 0,
      flex = col.flex or (i == 1 and fixed == nil and 1 or 0),
    }
    total = total + entries[i].cost
  end

  if total > avail_width and #entries > 1 then
    -- The chrome normally owns the indicator. Reserve space when the caller
    -- supplies its width and there is still room for the required column.
    local indicator = math.max(0, opts.indicator_width or 0)
    if indicator < avail_width then
      avail_width = avail_width - indicator
    end
    consume_lowest_priority(slice(entries, 2, #entries), total - avail_width, function(entry)
      entry.hidden = true
    end)
  end

  local kept = {}
  local remaining = avail_width + gap
  for i, entry in ipairs(entries) do
    if not entry.hidden then
      visible[#visible + 1] = columns[i]
      kept[#kept + 1] = entry
      entry.width = math.min(entry.width, avail_width)
      entry.cost = math.max(0, entry.natural - entry.width)
      entry.width = entry.width + entry.cost
      remaining = remaining - entry.width - gap
    end
  end
  if remaining < 0 then
    consume_lowest_priority(kept, -remaining, function(entry, shrink)
      entry.width = entry.width - shrink
    end)
  end
  if remaining > 0 then
    grow_flex(kept, remaining)
  end
  for _, entry in ipairs(kept) do
    widths[entry.key] = entry.width
  end
  return { visible = visible, hidden_count = #columns - #visible, widths = widths }
end

---@param bufnr integer
---@param ns integer
function M.clear(bufnr, ns)
  bufnr = resolve_bufnr(bufnr)
  if not bufnr then
    return
  end
  check_namespace(ns)
  invalidate(bufnr, ns)
  if api.nvim_buf_is_valid(bufnr) then
    api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
  end
end

---@alias RowInput DevonRowSpec | DevonTreeNode

---@class AcceptedDataset
---@field ordered_inputs RowInput[]
---@field items_by_id table<string, RowInput>
---@field parent_by_id table<string, string>
---@field expanded_by_id table<string, boolean>
---@field instances table<string, table> Tree branch identities across accepted datasets.
---@field visible_ids table<string, boolean>
---@field state_kind DevonStateKind
---@field state_msg? string | DevonFragment[]

---@class RowEngineAdapter
---@field kind "table" | "tree"
---@field opts? DevonDisplayOpts | DevonTableOpts | DevonTreeOpts
---@field lazy? boolean
---@field invalidate_requests? fun(dataset: AcceptedDataset)
---@field validate_item? fun(item: RowInput) Raise for invalid widget-specific fields.
---@field build_doc fun(dataset: AcceptedDataset, ctx: { width: integer, icons: table<string, string> }): DevonDoc, integer? Return ready lines and the number of hidden columns, if any.
---@field raw_chrome? fun(winid: integer, bufnr: integer, owner: table): fun(fragments: DevonFragment[] | nil) Return a binding-scoped setter. Nil fragments withdraw its contribution.

local RowEngine = {}
RowEngine.__index = RowEngine

local overlays = {
  loading = { "Loading", "DevonInfo" },
  empty = { "No items", "DevonDim" },
  error = { "Error", "DevonError" },
}

function M._validate_columns(columns, kind)
  kind = kind or "table"
  assert(vim.islist(columns) and #columns > 0, kind .. " columns must be a non-empty list")
  local by_id = {}
  for _, column in ipairs(columns) do
    assert(type(column) == "table" and type(column.id) == "string", "column id must be a string")
    assert(not by_id[column.id], "duplicate " .. kind .. " column id: " .. column.id)
    vim.validate("column title", column.title, "string")
    assert(valid_utf8(column.title), "invalid column title")
    for _, key in ipairs({ "width", "min_width", "max_width" }) do
      local value = column[key]
      assert(
        value == nil or (type(value) == "number" and value >= 0 and value % 1 == 0),
        kind .. " column " .. key .. " must be a nonnegative integer"
      )
    end
    local priority, flex = column.priority, column.flex
    assert(
      priority == nil or (type(priority) == "number" and priority % 1 == 0),
      kind .. " column priority must be an integer"
    )
    assert(
      flex == nil or (type(flex) == "number" and flex >= 0 and flex < math.huge),
      kind .. " column flex must be a finite nonnegative number"
    )
    assert(
      column.align == nil or column.align == "left" or column.align == "right",
      kind .. " column align must be left or right"
    )
    by_id[column.id] = column
  end
  return by_id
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

M._highlight_stack = highlight_stack

function M._validate_cell(cell, kind)
  if type(cell) ~= "string" then
    assert(type(cell) == "table" and type(cell.text) == "string", kind .. " cell must contain text")
    assert(
      cell.align == nil or cell.align == "left" or cell.align == "right",
      kind .. " cell align must be left or right"
    )
    if cell.hl ~= nil then
      check_highlight(cell.hl)
    end
    cell = cell.text
  end
  assert(valid_utf8(cell), "invalid " .. kind .. " cell text")
end

function M._append_cell(fragments, cell, width, column_align, base, icons, has_next)
  local align = (type(cell) == "table" and cell.align) or column_align or "left"
  local hl = type(cell) == "table" and cell.hl or nil
  local fitted = text.fit(
    { { type(cell) == "table" and cell.text or cell or "", highlight_stack(base, hl) } },
    width,
    {
      icons = icons,
      truncate_hl = highlight_stack(base, hl, "DevonDim"),
    }
  )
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

local function empty_dataset()
  return {
    ordered_inputs = {},
    items_by_id = {},
    parent_by_id = {},
    expanded_by_id = {},
    instances = {},
    visible_ids = {},
    state_kind = "ready",
  }
end

local function subscribe(listeners, callback)
  vim.validate("listener", callback, "function")
  local listener = { callback = callback }
  listeners[#listeners + 1] = listener
  return function()
    if listener.callback then
      listener.callback = nil
      for i, entry in ipairs(listeners) do
        if entry == listener then
          table.remove(listeners, i)
          break
        end
      end
    end
  end
end

-- Keep settling other listeners and resources even if one callback raises.
local function attempt(errors, callback, ...)
  local ok, err = pcall(callback, ...)
  if not ok and not errors.failed then
    errors.failed, errors.first = true, err
  end
end

local function raise_first(errors)
  if errors.failed then
    error(errors.first, 0)
  end
end

local function emit(listeners, ...)
  local errors = {}
  for _, listener in ipairs(vim.list_extend({}, listeners)) do
    if listener.callback then
      attempt(errors, listener.callback, ...)
    end
  end
  raise_first(errors)
end

local function snapshot_item(engine, item)
  assert(type(item) == "table" and type(item.id) == "string", "row or node id must be a string")
  if engine.adapter.validate_item then
    engine.adapter.validate_item(item)
  end
  local copy = {}
  for key, value in pairs(item) do
    if key ~= "children" or engine.adapter.kind == "table" then
      -- Backend payloads are opaque and retain their identity in both snapshots.
      copy[key] = key ~= "data" and type(value) == "table" and vim.deepcopy(value) or value
    end
  end
  return copy
end

local function same_item(item, old, tree)
  if not old or not rawequal(item.data, old.data) then
    return false
  end
  for key, value in pairs(item) do
    if
      key ~= "data"
      and (key ~= "children" or not tree)
      and not vim.deep_equal(value, old[key])
    then
      return false
    end
  end
  for key in pairs(old) do
    if (key ~= "children" or not tree) and item[key] == nil then
      return false
    end
  end
  return true
end

local function index_items(engine, dataset, inputs, previous, parent)
  assert(vim.islist(inputs), "rows or tree nodes must be a list")
  local tree = engine.adapter.kind == "tree"
  local items, unchanged = {}, #inputs == #previous
  for i, input in ipairs(inputs) do
    local item = snapshot_item(engine, input)
    local id, old = item.id, previous[i]
    assert(dataset.items_by_id[id] == nil, "duplicate row or node id: " .. id)
    dataset.items_by_id[id], items[i] = item, item
    unchanged = unchanged and same_item(item, old, tree)
    if tree then
      assert(
        item.expanded == nil or type(item.expanded) == "boolean",
        "node expanded must be boolean"
      )
      dataset.parent_by_id[id] = parent
      if dataset.expanded_by_id[id] == nil then
        dataset.expanded_by_id[id] = item.expanded == true
      end
      local prior = engine.dataset
      local source = prior.items_by_id[id]
      local continuous = source
        and prior.parent_by_id[id] == parent
        and (not parent or prior.instances[parent] == dataset.instances[parent])
        and source.load_key == item.load_key
        and (source.has_children == true) == (item.has_children == true)
      dataset.instances[id] = continuous and prior.instances[id] or {}
      local children = input.children
      if engine.adapter.lazy and item.has_children and continuous and children == nil then
        children = source.children
      end
      if children ~= nil then
        local same_children
        item.children, same_children =
          index_items(engine, dataset, children, old and old.children or {}, id)
        unchanged = unchanged and old.children ~= nil and same_children
      else
        unchanged = unchanged and old.children == nil
      end
    end
  end
  return items, unchanged
end

-- Reading caller tables can reenter even for synchronous replies. Validate
-- and index once, before choosing the live dataset to merge into.
function RowEngine:_snapshot_children(id, inputs)
  local children = empty_dataset()
  children.ordered_inputs = index_items(self, children, inputs, {}, id)
  return children
end

local function index_visible(items, expanded, visible)
  for _, item in ipairs(items) do
    visible[item.id] = true
    if expanded[item.id] and item.children then
      index_visible(item.children, expanded, visible)
    end
  end
end

function RowEngine:_request_paint()
  self.paint_pending = true
  self.coalescer.trigger()
end

-- A listener can synchronously put a removed ID back. Mark every old binding
-- before notifying anyone, without retaining a history of inactive IDs.
local function lost_target(dataset, target)
  return dataset.items_by_id[target.id] == nil
    or (target.cancel_on_hidden and not dataset.visible_ids[target.id])
end

local function invalidate_targets(self)
  for target in pairs(self.targets) do
    if lost_target(self.dataset, target) then
      target.invalid = true
    end
  end
end

function M._observe_target(widget, id, cancel_on_hidden, on_change)
  if getmetatable(widget) ~= RowEngine then
    return nil -- External models provide their own change notifications.
  end
  local targets = widget.targets
  local target = { id = id, cancel_on_hidden = cancel_on_hidden == true }
  target.invalid = lost_target(widget.dataset, target)
  targets[target] = true
  local unsubscribe = on_change and subscribe(widget.model_listeners, on_change)
  function target.release()
    targets[target] = nil
    if unsubscribe then
      unsubscribe()
    end
  end
  return target
end

local function invalidate_selection(self, dataset)
  self.content_version = self.content_version + 1
  for _, reader in pairs(self.readers) do
    local id = reader.id
    if
      id and (not dataset.items_by_id[id] or self.dataset.instances[id] ~= dataset.instances[id])
    then
      reader.selection = reader.selection + 1
      reader.id = nil
    end
  end
end

function RowEngine:_accept(dataset)
  invalidate_selection(self, dataset)
  self.dataset = dataset
  self.input_version = self.input_version + 1
  invalidate_targets(self)
  if self.adapter.invalidate_requests then
    self.adapter.invalidate_requests(dataset)
  end
  self:_request_paint()
  local errors = {}
  attempt(errors, emit, self.selection_observers, "invalidate")
  attempt(errors, emit, self.model_listeners)
  raise_first(errors)
end

-- Opaque data can be edited in place and resubmitted. Expire snapshots
-- without renewing the paint recovery budget for identical row inputs.
function RowEngine:_refresh_payload()
  invalidate_selection(self, self.dataset)
  self:_request_paint()
  emit(self.selection_observers, "invalidate")
end

function RowEngine:render(inputs)
  assert(not self.destroyed, "cannot render a destroyed row widget")
  local previous = self.dataset
  local dataset = empty_dataset()
  dataset.expanded_by_id = vim.tbl_extend("force", {}, previous.expanded_by_id)
  local unchanged
  dataset.ordered_inputs, unchanged = index_items(self, dataset, inputs, previous.ordered_inputs)
  if unchanged and previous.state_kind == "ready" then
    for _, item in pairs(previous.items_by_id) do
      if type(item.data) == "table" then
        return self:_refresh_payload()
      end
    end
    -- An explicit render also lets a live width or icon change take effect.
    self:_request_paint()
    return
  end
  index_visible(dataset.ordered_inputs, dataset.expanded_by_id, dataset.visible_ids)
  self:_accept(dataset)
end

function RowEngine:get(id)
  return self.dataset.items_by_id[id]
end

function RowEngine:_membership(id)
  return self:get(id) ~= nil, self.dataset.visible_ids[id] == true
end

function RowEngine:_on_model_change(callback)
  return subscribe(self.model_listeners, callback)
end

-- Table adapter: replace the existing row with this ID, preserving the state overlay.
function RowEngine:_replace_row(row)
  assert(not self.destroyed and self.adapter.kind == "table", "table row widget required")
  local item = snapshot_item(self, row)
  local current = assert(self:get(item.id), "unknown row id: " .. item.id)
  if same_item(item, current, false) then
    return
  end
  local dataset = vim.tbl_extend("force", {}, self.dataset)
  dataset.ordered_inputs = vim.list_extend({}, dataset.ordered_inputs)
  dataset.items_by_id = vim.tbl_extend("force", {}, dataset.items_by_id, { [item.id] = item })
  for i, previous in ipairs(dataset.ordered_inputs) do
    if previous == current then
      dataset.ordered_inputs[i] = item
      break
    end
  end
  self:_accept(dataset)
end

-- Path-copy the edited node and its ancestors. The previous projection may
-- still expose the old child lists until the next successful paint. A lazy
-- reply may only add descendants to a node without a current list.
function RowEngine:_prepare_node(node, children)
  local prior = self.dataset
  local current = assert(prior.items_by_id[node.id], "unknown tree node")
  local replacement = children and vim.tbl_extend("force", {}, current) or snapshot_item(self, node)
  if children == nil and same_item(replacement, current, true) then
    return
  end
  local dataset = vim.tbl_extend("force", {}, prior)
  dataset.items_by_id = vim.tbl_extend("force", {}, prior.items_by_id)
  replacement.children = current.children
  if children ~= nil then
    assert(not current.children, "lazy children already present")
    for _, key in ipairs({ "instances", "expanded_by_id", "parent_by_id", "visible_ids" }) do
      dataset[key] = vim.tbl_extend("force", {}, prior[key])
    end
    -- The branch may have waited under textlock or another branch may have
    -- settled while parsing. Check conflicts and preferences against prior.
    for id, item in pairs(children.items_by_id) do
      assert(not prior.items_by_id[id], "duplicate row or node id: " .. id)
      dataset.items_by_id[id] = item
      dataset.instances[id] = children.instances[id]
      dataset.parent_by_id[id] = children.parent_by_id[id]
      if dataset.expanded_by_id[id] == nil then
        dataset.expanded_by_id[id] = children.expanded_by_id[id]
      end
    end
    replacement.children = children.ordered_inputs
    if dataset.visible_ids[current.id] and dataset.expanded_by_id[current.id] then
      index_visible(replacement.children, dataset.expanded_by_id, dataset.visible_ids)
    end
  end
  while true do
    dataset.items_by_id[current.id] = replacement
    local parent = prior.items_by_id[prior.parent_by_id[current.id]]
    local siblings = vim.list_extend({}, parent and parent.children or prior.ordered_inputs)
    for i, item in ipairs(siblings) do
      if item == current then
        siblings[i] = replacement
        break
      end
    end
    if not parent then
      dataset.ordered_inputs = siblings
      return dataset
    end
    current = parent
    replacement = vim.tbl_extend("force", {}, parent, { children = siblings })
  end
end

-- Tree adapter: pass nil for the active row ID or for a toggle, respectively.
function RowEngine:_set_expanded(id, expanded)
  assert(not self.destroyed and self.adapter.kind == "tree", "tree row widget required")
  assert(id == nil or type(id) == "string", "tree node id must be a string")
  assert(expanded == nil or type(expanded) == "boolean", "node expanded must be boolean")
  id = id or self:current_id()
  local item = self:get(id)
  if
    not item
    or (
      not (self.adapter.lazy and item.has_children) and (not item.children or #item.children == 0)
    )
  then
    return
  end
  local dataset = self.dataset
  if expanded == nil then
    expanded = not dataset.expanded_by_id[id]
  end
  if expanded == dataset.expanded_by_id[id] then
    return
  end
  dataset = vim.tbl_extend("force", {}, dataset, {
    expanded_by_id = vim.tbl_extend("force", {}, dataset.expanded_by_id, { [id] = expanded }),
    visible_ids = {},
  })
  index_visible(dataset.ordered_inputs, dataset.expanded_by_id, dataset.visible_ids)
  self:_accept(dataset)
end

function RowEngine:set_state(kind, message)
  assert(not self.destroyed, "cannot set state on a destroyed row widget")
  assert(kind == "ready" or overlays[kind] ~= nil, "invalid row widget state")
  if kind == "ready" then
    message = nil
  elseif message ~= nil and type(message) ~= "string" then
    assert(vim.islist(message), "state message must be a string or a fragment list")
    text.compile(message)
    message = vim.deepcopy(message)
  end
  if self.dataset.state_kind ~= kind or not vim.deep_equal(self.dataset.state_msg, message) then
    local dataset = vim.tbl_extend("force", {}, self.dataset)
    dataset.state_kind, dataset.state_msg = kind, message
    self:_accept(dataset)
  end
end

function RowEngine:batch(work)
  self.coalescer.batch(work)
end

---@class CommittedProjection
---@field row_to_id table<integer, string>
---@field id_to_row table<string, integer>
---@field row_meta table<integer, any>
---@field hidden_cols integer
---@field live_selection DevonSelectionSource
---@field state_kind? DevonStateKind
---@field changedtick? integer

local function empty_projection(selection)
  return {
    row_to_id = {},
    id_to_row = {},
    row_meta = {},
    hidden_cols = 0,
    live_selection = selection,
  }
end

local function displays(participant)
  local winid = participant.winid
  return winid and api.nvim_win_is_valid(winid) and api.nvim_win_get_buf(winid) == participant.bufnr
end

local function is_visible(participant, tabpage)
  return not participant.disposed
    and not participant.mounting
    and displays(participant)
    and (not tabpage or api.nvim_win_get_tabpage(participant.winid) == tabpage)
    and not api.nvim_win_get_config(participant.winid).hide
end

function RowEngine:_refresh_geometry(tabpage)
  tabpage = tabpage or api.nvim_get_current_tabpage()
  self.geometry_tabpage = tabpage
  local visible, min_width, changed = {}, nil, false
  local chrome_resized = false
  local padding = self.opts.padding or 1
  for _, participant in pairs(self.participants) do
    local participating = is_visible(participant, tabpage) == true
    if participating ~= participant.visible then
      changed = true
      participant.visible = participating
    end
    if participating then
      local winid = participant.winid
      local width, win_width = buf._text_width(winid)
      participant.text_width = width
      -- Keep the view and chrome active when only the gutter is visible.
      -- Only windows with text cells constrain the shared projection.
      if width > 0 then
        min_width = math.min(min_width or width, width)
      end
      visible[#visible + 1] = participant
      if
        width > 0
        and self.opts.padding == nil
        and api.nvim_win_get_config(winid).relative == ""
      then
        padding = 0
      end
      if participant.kind == "raw" and participant.set_right_chrome then
        local win_height = api.nvim_win_get_height(winid)
        if participant.chrome_width ~= win_width or participant.chrome_height ~= win_height then
          participant.chrome_width, participant.chrome_height = win_width, win_height
          chrome_resized = true
        end
      end
    end
  end
  if changed then
    self.attachment_generation = self.attachment_generation + 1
  end
  -- Text and leading padding are shared, including when one participant is tiny.
  if not min_width or min_width - 2 * padding < 1 then
    padding = 0
  end
  local width = min_width and min_width - 2 * padding or (#visible > 0 and 0 or nil)
  if self.effective_width ~= width or self.effective_padding ~= padding or chrome_resized then
    self.effective_width, self.effective_padding = width, padding
    self.input_version = self.input_version + 1
    changed = true
  end
  return visible, changed
end

-- A logical reader survives a collapsed pane, but not an explicit remount.
-- Do not use input_version here: it also advances for geometry-only changes.
local function reader_key(p)
  return p.key._selection_binding or p
end

local function record_selection(self, p)
  if not is_visible(p) or self.projection.content ~= self.content_version then
    return
  end
  local key = reader_key(p)
  local reader = self.readers[key] or { selection = 0 }
  self.readers[key] = reader
  local id = self.projection.row_to_id[api.nvim_win_get_cursor(p.winid)[1]]
  local changed = reader.id ~= id
  if changed then
    reader.selection = reader.selection + 1
  end
  reader.id, reader.content = id, self.content_version
  reader.changedtick = self.projection.changedtick
  return changed
end

local function cursor_changed(self, p)
  local changed = record_selection(self, p)
  local active = api.nvim_get_current_win() == p.winid and p
  if changed or (active and self.active_reader ~= active) then
    if active then
      self.active_reader = active
    end
    local errors = {}
    attempt(errors, emit, self.selection_observers, "invalidate")
    attempt(errors, emit, self.selection_observers, "read")
    raise_first(errors)
  end
end

local function selection_snapshot(self, winid, prior)
  if self.destroyed or self.dataset.state_kind ~= "ready" then
    return
  end
  local active, tabpage = api.nvim_get_current_win(), api.nvim_get_current_tabpage()
  local chosen, previous, single, count = nil, nil, nil, 0
  for _, p in pairs(self.participants) do
    if is_visible(p, tabpage) then
      count, single = count + 1, p
      if p.winid == (winid or active) then
        chosen = p
      end
    end
    if prior and reader_key(p) == prior.binding then
      previous = p
    end
  end
  if not winid and not chosen then
    -- Moving focus to a detail pane should allow a new subscriber to use
    -- the last participating reader. Never substitute for an explicit prior.
    if prior then
      chosen = previous
    elseif self.active_reader and is_visible(self.active_reader, tabpage) then
      chosen = self.active_reader
    elseif count == 1 then
      chosen = single
    end
  end
  if not chosen then
    return
  end
  local key = reader_key(chosen)
  local reader = self.readers[key]
  if not reader or not reader.id or reader.content ~= self.content_version then
    return
  end
  if chosen.winid then
    if
      not is_visible(chosen, api.nvim_get_current_tabpage())
      or self.projection.content ~= reader.content
      or self.projection.changedtick ~= api.nvim_buf_get_changedtick(chosen.bufnr)
      or self:current_id(chosen.winid) ~= reader.id
    then
      return
    end
  elseif
    not prior
    or prior.binding ~= key
    or prior.id ~= reader.id
    or prior.content ~= reader.content
    or prior.bufnr ~= chosen.bufnr
    or prior.selection ~= reader.selection
    or not api.nvim_buf_is_loaded(chosen.bufnr)
    or reader.changedtick ~= api.nvim_buf_get_changedtick(chosen.bufnr)
  then
    return
  end
  local item = self.dataset.items_by_id[reader.id]
  if not item then
    return
  end
  return {
    id = reader.id,
    item = item.data == nil and item or item.data,
    binding = key,
    content = reader.content,
    selection = reader.selection,
    generation = self.attachment_generation,
    winid = chosen.winid,
    bufnr = chosen.bufnr,
  }
end

---@return DevonObservedSource
function RowEngine:selection_source()
  local widget = self
  if not widget.observed_source then
    widget.observed_source = vim.tbl_extend("force", widget.live_selection, {
      snapshot = function(winid, prior)
        return selection_snapshot(widget, winid, prior)
      end,
      observe = function(callback)
        assert(not widget.destroyed, "destroyed selection source")
        return subscribe(widget.selection_observers, callback)
      end,
    })
  end
  return widget.observed_source
end

local function save_view(participant, projection)
  local view = api.nvim_win_call(participant.winid, fn.winsaveview)
  return {
    view = view,
    anchor_id = projection.row_to_id[view.lnum],
    rel_offset = view.lnum - view.topline,
  }
end

local function clamp_column(bufnr, row, col)
  local line = api.nvim_buf_get_lines(bufnr, row - 1, row, true)[1]
  col = math.min(col, #line)
  while not is_boundary(line, col) do
    col = col - 1
  end
  return col
end

local function restore_row(participant, saved, projection, dataset)
  local row, id = nil, saved.anchor_id
  while id do
    row = projection.id_to_row[id]
    if row then
      break
    end
    id = dataset.parent_by_id[id]
  end
  if not row then
    row = math.min(saved.view.lnum, api.nvim_buf_line_count(participant.bufnr))
    -- A removed item's ordinal should land on the nearest selectable row.
    if saved.anchor_id and not projection.row_to_id[row] then
      local distance = math.huge
      for candidate in pairs(projection.row_to_id) do
        local delta = math.abs(candidate - saved.view.lnum)
        if delta < distance or (delta == distance and candidate < row) then
          row, distance = candidate, delta
        end
      end
    end
  end
  local col = clamp_column(participant.bufnr, row, saved.view.col)
  local view = vim.tbl_extend("force", {}, saved.view, {
    lnum = row,
    topline = math.max(1, row - saved.rel_offset),
    col = col,
    coladd = col == saved.view.col and saved.view.coladd or 0,
  })
  api.nvim_win_call(participant.winid, function()
    fn.winrestview(view)
  end)
end

local function overlay_doc(dataset, context)
  local kind = dataset.state_kind
  local label, hl = unpack(overlays[kind])
  local message = dataset.state_msg or label
  local fragments = type(message) == "string" and { { message, hl } } or message
  if kind == "loading" and context.icons.loading ~= "" then
    fragments = vim.list_extend({ { context.icons.loading .. " ", hl } }, fragments)
  end
  local fitted = text.fit(fragments, context.width, { icons = context.icons })
  return { lines = { text.compile(fitted) } }, 0
end

local function project(selection, dataset, doc, hidden_cols)
  local projection = empty_projection(selection)
  projection.state_kind = dataset.state_kind
  assert(
    hidden_cols == nil or (is_integer(hidden_cols) and hidden_cols >= 0),
    "invalid hidden column count"
  )
  projection.hidden_cols = hidden_cols or 0
  for row, line in ipairs(doc.lines) do
    local id = line.id
    if id ~= nil then
      assert(dataset.visible_ids[id], "painted row id is not visible in the accepted dataset")
      local item = dataset.items_by_id[id]
      local payload = item.data
      if payload == nil then
        payload = item
      end
      projection.row_to_id[row], projection.id_to_row[id], projection.row_meta[row] =
        id, row, payload
    end
  end
  return projection
end

local function live_writer(bufnr, ns, attachment, token)
  local rec = bufnr and token and buf.record(bufnr)
  return rec
    and rec.mode == attachment
    and rec.text_writer == ns
    and rawequal(rec.writer_token, token)
end

function RowEngine:_owns_writer(attempted)
  return self.bound_bufnr == attempted.bufnr
    and rawequal(self.writer_token, attempted.token)
    and live_writer(attempted.bufnr, self.ns, self.attachment, attempted.token)
end

function RowEngine:_same_inputs(attempted)
  return attempted
    and attempted.input_version == self.input_version
    and attempted.attachment_generation == self.attachment_generation
end

function RowEngine:_paint(visible, context, tabpage, retry)
  local attempted = {
    content = self.content_version,
    input_version = self.input_version,
    attachment_generation = self.attachment_generation,
    token = self.writer_token,
    bufnr = self.bound_bufnr,
  }
  if not self:_owns_writer(attempted) then
    self.projection = empty_projection(self.live_selection)
    emit(self.selection_observers, "invalidate")
    return false
  end
  local dataset, views = self.dataset, {}
  local ready = dataset.state_kind == "ready"
  local ok, projected = pcall(function()
    for _, participant in pairs(self.participants) do
      if not participant.mounting and displays(participant) then
        views[participant] = participant.saved_ready_view
          or (retry and retry.views[participant])
          or save_view(participant, self.projection)
      end
    end
    local build_doc = ready and self.adapter.build_doc or overlay_doc
    local doc, hidden_cols = build_doc(dataset, context)
    if not self:_same_inputs(attempted) or not self:_owns_writer(attempted) then
      -- Formatting may call user Lua, which can supersede this pending paint.
      return nil
    end
    -- A formatter can hide or resize a native window before resize or visibility events run.
    local current_tabpage = api.nvim_get_current_tabpage()
    local current, geometry_changed = self:_refresh_geometry(current_tabpage)
    if #current == 0 then
      return nil
    end
    if geometry_changed or current_tabpage ~= tabpage then
      self:_request_paint()
      return nil
    end
    local next_projection = project(self.live_selection, dataset, doc, hidden_cols)
    -- A shared-buffer write can move even an off-tab cursor. Keep its view
    -- across paints and overlays until that window has a visible ready commit.
    if ready or self.projection.state_kind == "ready" then
      for participant, saved in pairs(views) do
        participant.saved_ready_view = saved
      end
    end
    local _, committed = M._apply_internal(attempted.bufnr, self.ns, doc, {
      padding = self.effective_padding,
      highlights = self.opts.highlights,
    }, attempted.token)
    if not committed or not self:_owns_writer(attempted) then
      return false
    end
    next_projection.changedtick = api.nvim_buf_get_changedtick(attempted.bufnr)
    return next_projection
  end)

  if not ok or projected == false then
    local errors = { failed = not ok, first = projected }
    if self.bound_bufnr == attempted.bufnr then
      self.projection = empty_projection(self.live_selection)
      attempt(errors, emit, self.selection_observers, "invalidate")
    end
    if
      self:_same_inputs(attempted)
      and not self:_same_inputs(self.recovery_for)
      and self:_owns_writer(attempted)
    then
      self.recovery_for = attempted
      self.pending_recovery = { paint = attempted, views = views }
      self.coalescer.trigger()
    end
    raise_first(errors)
    return false
  end
  if not projected then
    return false
  end

  projected.content = attempted.content
  self.projection = projected
  -- Adding or removing the hidden-column winbar can move the native topline.
  -- Restore each reader only once its final text area is known.
  local errors = {}
  for _, participant in ipairs(visible) do
    if participant.set_right_chrome and is_visible(participant, api.nvim_get_current_tabpage()) then
      local count = projected.hidden_cols
      local fragments = count > 0 and { { ("+%d cols"):format(count), "DevonDim" } } or nil
      attempt(errors, participant.set_right_chrome, fragments)
    end
  end
  for _, participant in ipairs(visible) do
    if ready and is_visible(participant, api.nvim_get_current_tabpage()) then
      restore_row(participant, views[participant], projected, dataset)
      participant.saved_ready_view = nil
    end
  end
  raise_first(errors)
  for _, p in ipairs(visible) do
    record_selection(self, p)
    if p.winid == api.nvim_get_current_win() then
      self.active_reader = p
    end
  end
  return true
end

function RowEngine:_entry_at(winid)
  for _, participant in pairs(self.participants) do
    if participant.winid == winid and is_visible(participant) then
      return participant
    end
  end
end

function RowEngine:current_id(winid)
  winid = (winid == nil or winid == 0) and api.nvim_get_current_win() or winid
  if self:_entry_at(winid) then
    return self.projection.row_to_id[api.nvim_win_get_cursor(winid)[1]]
  end
end

function RowEngine:select_by_id(id, winid)
  winid = (winid == nil or winid == 0) and api.nvim_get_current_win() or winid
  local participant, row = self:_entry_at(winid), self.projection.id_to_row[id]
  if not (participant and row) then
    return false
  end
  local col = clamp_column(participant.bufnr, row, api.nvim_win_get_cursor(winid)[2])
  api.nvim_win_set_cursor(winid, { row, col })
  participant.saved_ready_view = nil
  self:_request_cursor()
  cursor_changed(self, participant)
  return true
end

function RowEngine:on(event, callback)
  assert(event == "cursor", "unknown row widget event: " .. tostring(event))
  return subscribe(self.cursor_listeners, callback)
end

function RowEngine:_request_cursor()
  if #self.cursor_listeners > 0 then
    self.cursor_pending = true
    self.coalescer.trigger()
  end
end

function RowEngine:_deliver_cursor()
  local winid = api.nvim_get_current_win()
  local participant = self:_entry_at(winid)
  if not participant or #self.cursor_listeners == 0 then
    return
  end
  local row = api.nvim_win_get_cursor(winid)[1]
  local id = self.projection.row_to_id[row]
  if self.last_cursor_winid ~= winid or self.last_cursor_id ~= id then
    self.last_cursor_winid, self.last_cursor_id = winid, id
    emit(
      self.cursor_listeners,
      id,
      { winid = winid, bufnr = participant.bufnr, item = self.projection.row_meta[row] }
    )
  end
end

function RowEngine:_drain()
  local requested, retry = self.paint_pending, self.pending_recovery
  self.paint_pending, self.pending_recovery = false, nil
  local committed = false
  if requested or retry then
    local tabpage = api.nvim_get_current_tabpage()
    local visible = self:_refresh_geometry(tabpage)
    if
      #visible > 0
      and (requested or (self:_same_inputs(retry.paint) and self:_owns_writer(retry.paint)))
    then
      local ambiwidth, cellwidths = theme._widths(self)
      local inputs = {
        icons = theme._measure_icons(self.opts.icons),
        ambiwidth = ambiwidth,
        cellwidths = cellwidths,
      }
      if self.format_inputs and not vim.deep_equal(self.format_inputs, inputs) then
        self.input_version = self.input_version + 1
      end
      self.format_inputs = inputs
      local context = { width = self.effective_width, icons = inputs.icons }
      if retry and self:_same_inputs(retry.paint) and self:_owns_writer(retry.paint) then
        committed = self:_paint(visible, context, tabpage, retry)
      elseif
        requested and (not self:_same_inputs(self.recovery_for) or self.projection.state_kind)
      then
        committed = self:_paint(visible, context, tabpage)
      end
    end
  end
  if committed or self.cursor_pending then
    local errors = {}
    if committed then
      attempt(errors, emit, self.selection_observers, "read")
    end
    self.cursor_pending = false
    attempt(errors, self._deliver_cursor, self)
    raise_first(errors)
  end
end

---@class ParticipantEntry
---@field key table
---@field kind "pane" | "raw"
---@field bufnr integer
---@field winid? integer
---@field set_right_chrome? fun(fragments: DevonFragment[] | nil)
---@field saved_ready_view? table
---@field previous? integer
---@field view? table
---@field cursor_autocmd? integer
---@field resize_autocmd? integer
---@field close_autocmd? integer
---@field visibility_autocmd? integer
---@field unwatch_raw? fun()
---@field disposed? boolean

local function display_mode(mode)
  return mode == "owned_display" or mode == "lent_display"
end

function RowEngine:_attachment_for(info, releasing_writer)
  local bufnr = info.bufnr
  if
    self.destroyed
    or self.creating_scratch
    or info.role == "code"
    or not (is_integer(bufnr) and bufnr > 0 and api.nvim_buf_is_valid(bufnr))
  then
    return
  end
  local rec = buf.record(bufnr)
  local mode = info.attachment or self.opts.attachment or (rec and rec.mode) or "lent_display"
  if
    not display_mode(mode)
    or (self.preferred_bufnr and self.preferred_bufnr ~= bufnr)
    or (self.preferred_lifetime and not buf._same_buffer(self.preferred_lifetime))
    or (self.opts.attachment and self.opts.attachment ~= mode)
    or (next(self.participants) and (self.bound_bufnr ~= bufnr or self.attachment ~= mode))
    or (rec and (rec.role == "code" or (rec.mode and rec.mode ~= mode)))
    or (mode == "owned_display" and not (rec and rec.owned))
    or (not rec and buf._pending_borrow(bufnr))
  then
    return
  end
  local token = rec and rec.writer_token
  -- A second reader may only join the existing grant, never replace it.
  if next(self.participants) and not rawequal(token, self.writer_token) then
    return
  end
  if token and not (self.bound_bufnr == bufnr and rawequal(self.writer_token, token)) then
    if rawequal(token, releasing_writer) then
      return mode
    end
    return
  end
  return mode, token
end

function RowEngine:_writer_released_on_detach(ctx)
  local participant = self.participants[ctx]
  if
    participant
    and next(self.participants) == ctx
    and not next(self.participants, ctx)
    and live_writer(participant.bufnr, self.ns, self.attachment, self.writer_token)
  then
    return self.writer_token
  end
end

function RowEngine:_claim(participant, info)
  local bufnr = participant.bufnr
  local mode, token = self:_attachment_for(info)
  assert(mode, "incompatible row widget display buffer or writer grant")
  self.ns = self.ns or api.nvim_create_namespace("")
  token = token
    or buf.attach(bufnr, mode, { ns = self.ns, client = self.opts.client, _widget = self })
  if self.preferred_bufnr then
    self.scratch_bufnr = buf._hold_display(bufnr, self)
  elseif not info._layout_managed and bufnr ~= self.scratch_bufnr then
    -- The display belongs to the direct attachment, not to future mounts.
    buf._reserve_display(self, bufnr)
  end
  if self.bound_bufnr ~= bufnr or self.attachment ~= mode then
    self.ready_views = {}
    self.projection = empty_projection(self.live_selection)
  elseif self.projection.changedtick ~= api.nvim_buf_get_changedtick(bufnr) then
    self.projection = empty_projection(self.live_selection)
  end
  self.bound_bufnr, self.attachment, self.writer_token = bufnr, mode, token
  self.participants[participant.key] = participant
  self.attachment_generation = self.attachment_generation + 1
  -- Both on_dispose and the raw window swap can synchronously close us.
  self:_register()
end

function RowEngine:_release_writer()
  local bufnr, token = self.bound_bufnr, self.writer_token
  self.writer_token = nil
  if token then
    local ok, err = pcall(function()
      if live_writer(bufnr, self.ns, self.attachment, token) then
        M.clear(bufnr, self.ns)
      end
    end)
    buf.detach(bufnr, token)
    if not ok then
      error(err, 0)
    end
  end
end

local function stop_watching(participant)
  local fields = { "cursor_autocmd", "resize_autocmd", "close_autocmd", "visibility_autocmd" }
  for _, field in ipairs(fields) do
    local id = participant[field]
    if id then
      pcall(api.nvim_del_autocmd, id)
      participant[field] = nil
    end
  end
  if participant.unwatch_raw then
    pcall(participant.unwatch_raw)
    participant.unwatch_raw = nil
  end
end

function RowEngine:_watch(participant)
  local winid = participant.winid
  if not winid then
    return
  end
  participant.cursor_autocmd = api.nvim_create_autocmd(
    { "WinEnter", "CursorMoved", "BufWinEnter" },
    {
      buffer = participant.bufnr,
      callback = function(event)
        if participant.disposed or api.nvim_get_current_win() ~= winid then
          return
        end
        if
          event.event == "BufWinEnter"
          or (event.event == "WinEnter" and participant.kind == "raw" and not participant.visible)
        then
          self:on_resize(participant.kind == "pane" and participant.key or nil)
        end
        self:_request_cursor()
        cursor_changed(self, participant)
      end,
    }
  )
  participant.resize_autocmd = api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    callback = function(event)
      local windows = vim.v.event.windows
      if event.event == "VimResized" or not windows or vim.tbl_contains(windows, winid) then
        self:on_resize(participant.kind == "pane" and participant.key or nil)
      end
    end,
  })
  participant.close_autocmd = api.nvim_create_autocmd("WinClosed", {
    pattern = tostring(winid),
    callback = function()
      self:_dispose(participant, false)
    end,
  })
  local function refresh_visibility(visible)
    local in_tab = visible and api.nvim_win_get_tabpage(winid) == api.nvim_get_current_tabpage()
    if
      participant.visible ~= in_tab or (in_tab and participant.text_width ~= buf._text_width(winid))
    then
      self:on_resize(participant.kind == "pane" and participant.key or nil)
    end
  end
  if participant.kind == "raw" then
    participant.unwatch_raw = buf._watch_raw_window(participant, function()
      self:_dispose(participant, false)
    end, refresh_visibility)
  else
    participant.visibility_autocmd = api.nvim_create_autocmd("SafeState", {
      callback = function()
        -- Hide/reveal and gutter changes can leave physical dimensions intact.
        refresh_visibility(is_visible(participant) == true)
      end,
    })
  end
end

function RowEngine:_register()
  local owned = self.creating_scratch == true
    or self.scratch_bufnr ~= nil
    or self.display_holds ~= nil
  if self.registry_id then
    guard._set_owned_scratch(self.registry_id, owned)
    return
  end
  self.registry_id = guard.register_instance({
    client = self.opts.client,
    owned_scratch = owned,
    destroy = function()
      self:destroy()
    end,
  })
end

-- A host can hide a reader or replace its buffer before the next paint.
-- Diagnostics must inspect current bindings without refreshing geometry.
local function has_visible_reader(self)
  if
    self.destroyed or not live_writer(self.bound_bufnr, self.ns, self.attachment, self.writer_token)
  then
    return false
  end
  for _, participant in pairs(self.participants) do
    if is_visible(participant) then
      return true
    end
  end
  return false
end

function RowEngine:_finish_attach(participant)
  if participant.disposed then
    return
  end
  participant.mounting = nil
  self:_watch(participant)
  self.tab_autocmd = self.tab_autocmd
    or api.nvim_create_autocmd({ "TabEnter", "SafeState" }, {
      callback = function()
        -- Recheck on the coalesced drain, after any host tab or window callbacks.
        if self.geometry_tabpage ~= api.nvim_get_current_tabpage() then
          self:_request_paint()
        end
      end,
    })
  theme._set_active_icons(self, self.opts.icons, has_visible_reader)
  theme._watch_widths(self, RowEngine._request_paint)
  local visible, changed = self:_refresh_geometry()
  if participant.visible or changed or (#visible > 0 and not self.projection.state_kind) then
    self:_request_paint()
  end
  if not participant.winid then
    emit(self.selection_observers, "read")
  end
end

local function rollback_claim(self, prior, registered)
  if self.pending_restores then
    return
  end
  if self.scratch_bufnr and self.scratch_bufnr ~= prior and not next(self.participants) then
    if pcall(buf._release_display, self.scratch_bufnr, self) then
      self.scratch_bufnr = nil
    else
      self:_register() -- A vetoed cleanup must remain reachable by close_all.
    end
  end
  if not self.destroyed and not next(self.participants) and not self.scratch_bufnr then
    if registered or self.display_holds then
      self:_register()
    else
      guard.unregister_instance(self.registry_id)
      self.registry_id = nil
    end
  end
end

---@param ctx DevonAttachmentContext
function RowEngine:attach(ctx)
  if self.participants[ctx] then
    self:on_resize(ctx)
    return
  end
  local participant = {
    key = ctx,
    kind = "pane",
    bufnr = ctx.bufnr,
    winid = ctx.winid,
    visible = false,
    set_right_chrome = ctx._set_right_chrome,
  }
  local prior, registered = self.scratch_bufnr, self.registry_id
  self:_claim(participant, ctx)
  if ctx.winid then
    participant.saved_ready_view = self.ready_views[ctx.winid]
    self.ready_views[ctx.winid] = nil
  end
  local ok, err = pcall(function()
    if ctx.on_dispose then
      local unsubscribe = ctx.on_dispose(function()
        self:_dispose(participant, false)
      end)
      if participant.disposed then
        if unsubscribe then
          unsubscribe()
        end
      else
        participant.unsubscribe = unsubscribe
      end
    end
    self:_finish_attach(participant)
  end)
  if not ok then
    pcall(self._dispose, self, participant, false)
    rollback_claim(self, prior, registered)
    error(err, 0)
  elseif participant.disposed then
    rollback_claim(self, prior, registered)
  end
end

function RowEngine:on_resize(ctx)
  local participant = ctx and self.participants[ctx]
  if self.destroyed or (ctx and not participant) then
    return
  end
  local generation = self.attachment_generation
  local rebound = participant and participant.winid ~= ctx.winid
  if rebound then
    stop_watching(participant)
    participant.winid = ctx.winid
    self.attachment_generation = self.attachment_generation + 1
    self:_watch(participant)
  end
  local visible, changed = self:_refresh_geometry()
  if (changed or rebound) and #visible > 0 then
    self:_request_paint()
  end
  if generation ~= self.attachment_generation then
    emit(self.selection_observers, "invalidate")
  end
end

function RowEngine:_restore_raw(participant)
  local winid, previous = participant.winid, participant.previous
  if not (previous and api.nvim_buf_is_valid(previous) and displays(participant)) then
    return
  end
  for _, other in pairs(self.participants) do
    if other.winid == winid then
      return
    end
  end
  if previous ~= participant.bufnr then
    buf._swap_display_buffer(winid, participant.bufnr, previous)
  end
  if api.nvim_win_is_valid(winid) and api.nvim_win_get_buf(winid) == previous then
    api.nvim_win_call(winid, function()
      fn.winrestview(participant.view)
    end)
  end
end

function RowEngine:_dispose(participant, restore_raw)
  if participant.disposed or self.participants[participant.key] ~= participant then
    return
  end
  participant.disposed = true
  self.participants[participant.key] = nil
  self.attachment_generation = self.attachment_generation + 1
  if self.active_reader == participant then
    self.active_reader = nil
  end
  if participant.kind == "pane" and participant.saved_ready_view and displays(participant) then
    self.ready_views[participant.winid] = participant.saved_ready_view
  end
  stop_watching(participant)

  local errors = {}
  attempt(errors, emit, self.selection_observers, "invalidate")
  if not next(self.participants) then
    self.drain_delivery.cancel()
    if self.tab_autocmd then
      pcall(api.nvim_del_autocmd, self.tab_autocmd)
      self.tab_autocmd = nil
    end
    theme._set_active_icons(self, nil)
    theme._watch_widths(self, nil)
    attempt(errors, self._release_writer, self)
  end
  if participant.unsubscribe then
    attempt(errors, participant.unsubscribe)
  end
  if participant.set_right_chrome then
    attempt(errors, participant.set_right_chrome, nil)
  end
  if participant.kind == "raw" then
    attempt(errors, buf._restore_display, self, participant, restore_raw)
  end
  if
    self.display_holds
    and not self.pending_restores
    and not self.destroyed
    and not next(self.participants)
  then
    attempt(errors, buf._sync_displays, self, nil)
    guard._set_owned_scratch(
      self.registry_id,
      self.scratch_bufnr ~= nil or self.display_holds ~= nil
    )
  end
  local visible, changed = self:_refresh_geometry()
  if not self.destroyed and #visible > 0 and (changed or not self.projection.state_kind) then
    self:_request_paint()
  end
  self:_request_cursor()
  raise_first(errors)
end

---@param ctx? DevonAttachmentContext
function RowEngine:detach(ctx)
  if ctx then
    local participant = self.participants[ctx]
    if participant then
      self:_dispose(participant, true)
    end
    return
  end
  local errors = {}
  attempt(errors, buf._retry_restores, self)
  for _, participant in pairs(vim.tbl_extend("force", {}, self.participants)) do
    attempt(errors, self._dispose, self, participant, true)
  end
  raise_first(errors)
end

function RowEngine:mount(target)
  assert(not self.destroyed, "cannot mount a destroyed row widget")
  assert(not self.creating_scratch, "row scratch creation is already in progress")
  if type(target) == "table" then
    return target:mount(self)
  end
  local winid = target == 0 and api.nvim_get_current_win() or target
  assert(is_integer(winid) and api.nvim_win_is_valid(winid), "invalid raw mount window")
  for _, participant in pairs(self.participants) do
    if participant.kind == "raw" and participant.winid == winid then
      if participant.mounting then
        return
      end
      if displays(participant) then
        self:on_resize()
        return
      end
      self:_dispose(participant, false)
    end
  end

  local bufnr = self.preferred_bufnr
    or (next(self.participants) and self.bound_bufnr)
    or self.scratch_bufnr
  local participant = {
    key = {},
    kind = "raw",
    winid = winid,
    mounting = true,
    visible = false,
    previous = api.nvim_win_get_buf(winid),
    view = api.nvim_win_call(winid, fn.winsaveview),
  }
  local prior, registered = self.scratch_bufnr, self.registry_id
  local ok, err = pcall(function()
    if
      not self.preferred_bufnr
      and (not bufnr or (bufnr == prior and not api.nvim_buf_is_valid(bufnr)))
    then
      assert(self.opts.attachment ~= "lent_display", "lent raw mount requires a display buffer")
      -- BufNew can run default or client cleanup before creation returns.
      self.creating_scratch = true
      self:_register()
      bufnr =
        buf.create_scratch({ role = self.adapter.kind, client = self.opts.client, _owner = self })
      self.creating_scratch = nil
      -- Roll back only this claim if BufFilePost already handed off the display.
      self.scratch_bufnr = bufnr
      assert(not self.destroyed, "row widget was destroyed during raw mount")
    end
    assert(
      api.nvim_win_is_valid(winid) and api.nvim_win_get_buf(winid) == participant.previous,
      "raw mount window changed during setup"
    )
    participant.bufnr = bufnr
    self:_claim(participant, { bufnr = bufnr })
    local token = self.writer_token
    buf._link_restore(participant)
    if not displays(participant) then
      buf._swap_display_buffer(winid, participant.previous, bufnr)
    end
    if not participant.disposed and self.adapter.raw_chrome and displays(participant) then
      local setter = self.adapter.raw_chrome(winid, bufnr, participant.key)
      if setter and participant.disposed then
        setter(nil)
      else
        participant.set_right_chrome = setter
      end
    end
    assert(
      not participant.disposed
        and displays(participant)
        and rawequal(self.writer_token, token)
        and live_writer(bufnr, self.ns, self.attachment, token),
      "raw mount lost its window, buffer, or writer grant"
    )
    self:_finish_attach(participant)
    if not participant.disposed then
      buf._inherit_restore(participant)
    end
  end)
  if not ok then
    self.creating_scratch = nil
    pcall(self._dispose, self, participant, true)
    rollback_claim(self, prior, registered)
    error(err, 0)
  end
end

function RowEngine:destroy()
  local first = not self.destroyed
  if
    self.destroying
    or not (first or self.scratch_bufnr or self.display_holds or self.pending_restores)
  then
    return
  end
  self.destroying, self.destroyed = true, true
  self.dataset = empty_dataset()
  if self.adapter and self.adapter.invalidate_requests then
    self.adapter.invalidate_requests(self.dataset)
  end
  self.adapter = nil
  invalidate_targets(self)
  self.projection = empty_projection(self.live_selection)
  self.cursor_listeners, self.ready_views = {}, {}
  self.paint_pending, self.cursor_pending = false, false
  self.pending_recovery, self.recovery_for = nil, nil
  self.coalescer.cancel()
  self.drain_delivery.cancel()
  local errors = {}
  attempt(errors, self.detach, self)
  if self.preferred_lifetime then
    buf._unpin_buffer(self.preferred_lifetime, self)
    self.preferred_lifetime = nil
  end
  if self.scratch_bufnr and not self.pending_restores then
    attempt(errors, function()
      buf._release_display(self.scratch_bufnr, self)
      self.scratch_bufnr = nil
    end)
  end
  if not self.pending_restores then
    attempt(errors, buf._sync_displays, self, nil)
  end
  if not self.scratch_bufnr and not self.display_holds and not self.pending_restores then
    guard.unregister_instance(self.registry_id)
    self.registry_id = nil
  end
  if first then
    local observers = self.selection_observers
    self.selection_observers = {}
    attempt(errors, emit, observers, "destroy")
    local listeners = self.model_listeners
    self.model_listeners = {}
    attempt(errors, emit, listeners)
  end
  self.destroying = nil
  raise_first(errors)
end

---Layer 2 uses this engine as the widget and adds its own cell or expansion methods.
---Treat the accepted model and get(id) items as read-only. build_doc compiles ready
---rows only, with each selectable DevonLine.id drawn from dataset.visible_ids.
---Tree adapters can traverse ordered_inputs/children using expanded_by_id. The
---engine handles overlays, window participation, cursor events and publication.
---Call _can_attach(info) without self for layout preflight. A normal pane
---replacement can pass the exact writer grant the departing context will release.
---The confirm membership hooks and widget methods use self. A raw_chrome setter
---must scope its changes to the supplied owner so a successor keeps its chrome.
---@param adapter RowEngineAdapter
function M._new_row_engine(adapter)
  assert(adapter.kind == "table" or adapter.kind == "tree", "invalid row adapter kind")
  vim.validate("adapter.build_doc", adapter.build_doc, "function")
  local opts = vim.tbl_extend("force", {}, adapter.opts or {})
  assert(opts.attachment == nil or display_mode(opts.attachment), "invalid row widget attachment")
  assert(
    opts.padding == nil or (is_integer(opts.padding) and opts.padding >= 0),
    "invalid row widget padding"
  )
  local preferred_bufnr
  if opts.bufnr ~= nil then
    preferred_bufnr = resolve_bufnr(opts.bufnr)
    assert(preferred_bufnr and api.nvim_buf_is_valid(preferred_bufnr), "invalid row widget buffer")
  end
  local engine = setmetatable({
    adapter = adapter,
    opts = opts,
    preferred_bufnr = preferred_bufnr,
    dataset = empty_dataset(),
    participants = {},
    ready_views = {},
    targets = {},
    model_listeners = {},
    selection_observers = {},
    readers = setmetatable({}, { __mode = "k" }),
    content_version = 0,
    cursor_listeners = {},
    effective_padding = 0,
    input_version = 0,
    attachment_generation = 0,
  }, RowEngine)
  if preferred_bufnr then
    engine.preferred_lifetime = buf._pin_buffer(preferred_bufnr, engine)
  end
  engine._can_attach = function(info, releasing_writer)
    local mode, token = engine:_attachment_for(info, releasing_writer)
    return mode ~= nil, token
  end
  engine.live_selection = {
    id_at = function(row)
      return engine.projection.row_to_id[row]
    end,
    item_at = function(row)
      return engine.projection.row_meta[row]
    end,
  }
  engine.projection = empty_projection(engine.live_selection)
  -- A host can drain scheduled work under textlock. Keep the committed rows
  -- and the retry budget intact until a paint can actually run.
  engine.drain_delivery = guard._outside_textlock(function()
    engine:_drain()
  end)
  engine.coalescer = guard.coalesce(function()
    if next(engine.participants) then
      engine.drain_delivery.run()
    else
      engine:_drain()
    end
  end)
  if opts.on_cursor then
    engine:on("cursor", opts.on_cursor)
  end
  return engine
end

return M
