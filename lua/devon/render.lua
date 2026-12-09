local buf = require("devon.buf")
local theme = require("devon.theme")

local api = vim.api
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

---@type table<integer, { caches: table<integer, RenderCache>, wipeout: integer }>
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

local function is_continuation(byte)
  return byte ~= nil and byte >= 0x80 and byte <= 0xBF
end

local function is_boundary(str, offset)
  return not is_continuation(str:byte(offset + 1))
end

local function valid_utf8(str)
  local i = 1
  while i <= #str do
    local a, b, c, d = str:byte(i, i + 3)
    if a < 0x80 then
      i = i + 1
    elseif a >= 0xC2 and a <= 0xDF and is_continuation(b) then
      i = i + 2
    elseif
      a >= 0xE0
      and a <= 0xEF
      and is_continuation(b)
      and is_continuation(c)
      and not (a == 0xE0 and b < 0xA0 or a == 0xED and b >= 0xA0)
    then
      i = i + 3
    elseif
      a >= 0xF0
      and a <= 0xF4
      and is_continuation(b)
      and is_continuation(c)
      and is_continuation(d)
      and not (a == 0xF0 and b < 0x90 or a == 0xF4 and b > 0x8F)
    then
      i = i + 4
    else
      return false
    end
  end
  return true
end

local function check_highlight_name(name)
  assert(
    type(name) == "string" and #name <= 200 and name:match("^[A-Za-z0-9_.@-]+$"),
    "invalid render highlight group name"
  )
end

local function check_highlight(hl)
  if type(hl) == "string" then
    check_highlight_name(hl)
    return
  end
  assert(vim.islist(hl) and #hl > 0, "span highlight must be a string or a non-empty list")
  for _, group in ipairs(hl) do
    check_highlight_name(group)
  end
end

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
      assert(
        priority == nil or (is_integer(priority) and priority >= 0 and priority <= 0xFFFF),
        "render span priority must be an integer between 0 and 65535"
      )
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
end

local function arm_wipeout(bufnr, entry)
  local function on_wipeout()
    local check
    local function verify()
      local active = tracked[bufnr] == entry
      local valid = active and api.nvim_buf_is_valid(bufnr)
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
    -- getmarklist() uses one-based columns, and 0.11 can overflow at v:maxcol.
    local end_of_line = col == maxcol or col < 0
    if end_of_line or col <= prefix or col > last then
      if end_of_line then
        col = maxcol
      elseif col > last then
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

  -- Neovim 0.11 drops local marks on an edited row. Marks after the edit also
  -- need to follow the unaffected suffix when its byte column changes.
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
  local diff = vim.text.diff or vim.diff
  local hunks = diff(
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
---@return { writes: integer, selection: DevonSelectionSource }
function M.apply(bufnr, ns, doc, opts)
  bufnr = resolve_bufnr(bufnr)
  assert(bufnr and api.nvim_buf_is_valid(bufnr), "invalid render buffer")
  check_namespace(ns)
  local prepared = prepare(doc, opts)
  -- buf.record() snapshots the mode and writer token before any callback can run.
  local rec = authorize(bufnr, ns)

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
  }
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

return M
