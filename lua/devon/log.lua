local buf = require("devon.buf")
local guard = require("devon.guard")
local render = require("devon.render")
local text = require("devon.text")
local theme = require("devon.theme")

local api, fn = vim.api, vim.fn
local M = {}

---@class DevonLogParser
---@field partial string
---@field ansi_mode "text" | "esc" | "csi" | "osc" | "osc_esc"
---@field pending_cr boolean
---@field clamped? boolean
---@field esc_intermediate? boolean
---@field utf8? string
---@field utf8_width? integer

---@class DevonLogState
---@field bufnr? integer
---@field attachment "owned_display" | "lent_display"
---@field max_lines integer
---@field max_queue_bytes integer
---@field max_partial_bytes integer
---@field flush_ms integer
---@field follow boolean
---@field parser DevonLogParser
---@field queue table<integer, string>
---@field queue_head integer
---@field queue_count integer
---@field queued_bytes integer
---@field state_kind DevonStateKind
---@field ring_lines string[]
---@field record_numbers integer[] Original stream ordinals of retained lines.
---@field last_record integer
---@field interval? { start: integer, truncated: boolean }
---@field destroyed boolean

---@class DevonLogImpl: DevonLog
---@field state DevonLogState
local Log = {}
Log.__index = Log

local overlays = {
  loading = { "Loading", "DevonInfo" },
  empty = { "No output", "DevonDim" },
  error = { "Error", "DevonError" },
}

local keep_tabs = { keep_tabs = true }
local replacement = "�"

local function new_parser()
  return { partial = "", ansi_mode = "text", pending_cr = false }
end

local function integer(value, minimum)
  return type(value) == "number" and value >= minimum and value % 1 == 0
end

local function display_mode(mode)
  return mode == "owned_display" or mode == "lent_display"
end

local function continuation(byte)
  return byte ~= nil and byte >= 0x80 and byte <= 0xBF
end

-- The input is already valid UTF-8. Back up over a codepoint cut by the cap.
local function clamp_bytes(line, limit)
  if #line <= limit then
    return line
  end
  while continuation(line:byte(limit + 1)) do
    limit = limit - 1
  end
  return line:sub(1, limit)
end

local function queue_index(state, offset)
  return (state.queue_head + offset - 1) % state.max_queue_bytes + 1
end

local function enqueue(state, line)
  state.last_record = state.last_record + 1
  local interval = state.interval
  if interval and (state.parser.clamped or #line >= state.max_queue_bytes) then
    interval.truncated = true
  end
  line = clamp_bytes(line, state.max_queue_bytes - 1)
  local charge = #line + 1
  while state.queued_bytes + charge > state.max_queue_bytes do
    if interval then
      interval.truncated = true
    end
    local head = state.queue_head
    state.queued_bytes = state.queued_bytes - (#state.queue[head] + 1)
    state.queue[head] = nil
    state.queue_head = queue_index(state, 1)
    state.queue_count = state.queue_count - 1
  end
  state.queue[queue_index(state, state.queue_count)] = line
  state.queue_count = state.queue_count + 1
  state.queued_bytes = state.queued_bytes + charge
end

local function empty_queue(state)
  state.queue, state.queue_head = {}, 1
  state.queue_count, state.queued_bytes = 0, 0
end

local function utf8_width(byte)
  if byte >= 0xC2 and byte <= 0xDF then
    return 2
  elseif byte >= 0xE0 and byte <= 0xEF then
    return 3
  elseif byte >= 0xF0 and byte <= 0xF4 then
    return 4
  end
end

local function utf8_continues(prefix, byte)
  if not continuation(byte) then
    return false
  end
  if #prefix > 1 then
    return true
  end
  local lead = prefix:byte()
  return not (
    (lead == 0xE0 and byte < 0xA0)
    or (lead == 0xED and byte >= 0xA0)
    or (lead == 0xF0 and byte < 0x90)
    or (lead == 0xF4 and byte > 0x8F)
  )
end

-- A malformed ESC/CSI prefix must leave the next text byte available to parse.
local function strip_escape(parser, byte)
  local mode = parser.ansi_mode
  if mode == "osc" or mode == "osc_esc" then
    -- OSC ends on BEL or ST and aborts on CAN or SUB.
    if byte == 7 or byte == 24 or byte == 26 or (mode == "osc_esc" and byte == 92) then
      parser.ansi_mode = "text"
    elseif byte == 27 then
      parser.ansi_mode = "osc_esc"
    elseif mode == "osc_esc" then
      -- The preceding ESC starts a new sequence when it does not form ST.
      parser.ansi_mode, parser.esc_intermediate = "esc", nil
      return false
    end
  elseif byte == 27 then
    parser.ansi_mode, parser.esc_intermediate = "esc", nil
  elseif mode == "csi" then
    if byte == 10 or byte == 13 or byte >= 128 then
      -- Preserve line boundaries and UTF-8 after a malformed sequence.
      parser.ansi_mode = "text"
      return false
    elseif byte == 24 or byte == 26 or (byte >= 64 and byte <= 126) then
      parser.ansi_mode = "text"
    end
  elseif not parser.esc_intermediate and (byte == 91 or byte == 93) then
    parser.ansi_mode = byte == 91 and "csi" or "osc"
  elseif byte >= 32 and byte <= 47 then
    parser.esc_intermediate = true
  else
    parser.ansi_mode = "text"
    return byte >= 48 and byte <= 126
  end
  return true
end

local function parse(state, chunks)
  local parser = state.parser
  local parts, bytes = { parser.partial }, #parser.partial

  local function truncate()
    parser.clamped = true
    if state.interval then
      state.interval.truncated = true
    end
  end

  local function retain(value)
    if parser.clamped or bytes + #value > state.max_partial_bytes then
      truncate()
    else
      parts[#parts + 1] = value
      bytes = bytes + #value
    end
  end

  local function reset_line()
    parts, bytes, parser.clamped = {}, 0, nil
  end

  for _, chunk in ipairs(chunks) do
    local index = 1
    while index <= #chunk do
      local byte = chunk:byte(index)
      if parser.utf8 then
        if utf8_continues(parser.utf8, byte) then
          parser.utf8 = parser.utf8 .. string.char(byte)
          if #parser.utf8 == parser.utf8_width then
            if parser.clamped then
              truncate()
            else
              retain(text.normalize(parser.utf8, keep_tabs))
            end
            parser.utf8 = nil
          end
          index = index + 1
        else
          retain(replacement)
          parser.utf8 = nil
        end
      elseif parser.ansi_mode ~= "text" then
        if strip_escape(parser, byte) then
          index = index + 1
        end
      elseif byte == 27 then
        parser.ansi_mode, parser.esc_intermediate = "esc", nil
        index = index + 1
      else
        if parser.pending_cr and byte ~= 10 and byte ~= 13 then
          reset_line()
        end
        parser.pending_cr = byte == 13
        if byte == 10 then
          enqueue(state, table.concat(parts))
          reset_line()
        elseif byte >= 0x80 then
          parser.utf8_width = utf8_width(byte)
          if parser.utf8_width then
            parser.utf8 = string.char(byte)
          else
            retain(replacement)
          end
        elseif byte ~= 13 then
          -- Normalize ASCII runs without copying bytes beyond the partial cap.
          local stop = chunk:find("[\n\r\27\128-\255]", index) or #chunk + 1
          if parser.clamped then
            truncate()
          else
            local length = math.min(stop - index, state.max_partial_bytes - bytes)
            if length > 0 then
              retain(text.normalize(chunk:sub(index, index + length - 1), keep_tabs))
            end
            if length < stop - index then
              truncate()
            end
          end
          index = stop - 1
        end
        index = index + 1
      end
    end
  end
  parser.partial = table.concat(parts)
end

local function shows(winid, bufnr)
  return winid and api.nvim_win_is_valid(winid) and api.nvim_win_get_buf(winid) == bufnr
end

local function save_view(winid)
  return api.nvim_win_call(winid, fn.winsaveview)
end

local function restore_view(winid, view)
  api.nvim_win_call(winid, function()
    fn.winrestview(view)
  end)
end

-- A dropped record lands on its next surviving line, or the tail if none follows.
local function retained_row(records, target)
  local first, last = 1, #records
  while first < last do
    local mid = math.floor((first + last) / 2)
    if records[mid] < target then
      first = mid + 1
    else
      last = mid
    end
  end
  return first
end

local function live_grant(bufnr, ns, token)
  local record = token and buf.record(bufnr)
  return record and record.text_writer == ns and rawequal(record.writer_token, token)
end

local function release_writer(bufnr, ns, token)
  if not token then
    return
  end
  local ok, err = true, nil
  if live_grant(bufnr, ns, token) then
    ok, err = pcall(render.clear, bufnr, ns)
  end
  buf.detach(bufnr, token)
  if not ok then
    error(err, 0)
  end
end

local function attempt(errors, work, ...)
  local ok, err = pcall(work, ...)
  if not ok then
    errors[1] = errors[1] or err
  end
end

function Log:_register()
  local owned = self.creating_scratch == true or self.scratch ~= nil or self.display_holds ~= nil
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

function Log:_writer_released_on_detach(ctx)
  if
    self.contexts[ctx]
    and next(self.contexts) == ctx
    and not next(self.contexts, ctx)
    and live_grant(ctx.bufnr, self.ns, self.writer)
  then
    return self.writer
  end
end

function Log:_attachment_for(info, releasing_writer)
  local state, bufnr = self.state, info.bufnr
  if
    state.destroyed
    or info.role == "code"
    or not (integer(bufnr, 1) and api.nvim_buf_is_valid(bufnr))
    or (self.preferred_bufnr and self.preferred_bufnr ~= bufnr)
    or (self.preferred_lifetime and not buf._same_buffer(self.preferred_lifetime))
  then
    return
  end

  local record = buf.record(bufnr)
  local mode = info.attachment or self.opts.attachment or (record and record.mode) or "lent_display"
  if
    not display_mode(mode)
    or (self.opts.attachment and self.opts.attachment ~= mode)
    or (next(self.contexts) and (state.bufnr ~= bufnr or state.attachment ~= mode))
    or (record and (record.role == "code" or (record.mode and record.mode ~= mode)))
    or (mode == "owned_display" and not (record and record.owned))
    or (not record and buf._pending_borrow(bufnr))
  then
    return
  end

  local token = record and record.writer_token
  -- A second reader may only join the existing grant, never replace it.
  if next(self.contexts) and not rawequal(token, self.writer) then
    return
  end
  if
    token
    and not (state.bufnr == bufnr and state.attachment == mode and rawequal(self.writer, token))
  then
    if rawequal(releasing_writer, token) then
      return mode
    end
    return
  end
  return mode, token
end

-- Diagnostics count only visible readers. On window loss a hidden reader
-- also keeps the standalone buffer live, and WinClosed still lists the exit.
local function has_reader(self, departing)
  local bufnr = self.state.bufnr
  if live_grant(bufnr, self.ns, self.writer) then
    for _, id in ipairs(fn.win_findbuf(bufnr)) do
      if
        id ~= departing
        and shows(id, bufnr)
        and (departing or not api.nvim_win_get_config(id).hide)
      then
        return true
      end
    end
  end
  return false
end

function Log:_claim(info)
  local state = self.state
  local mode, token = self:_attachment_for(info)
  assert(mode, "incompatible log buffer attachment or writer grant")
  self.ns = self.ns or api.nvim_create_namespace("")
  token = token
    or buf.attach(info.bufnr, mode, { ns = self.ns, client = self.opts.client, _widget = self })
  if self.preferred_bufnr then
    self.scratch = buf._hold_display(info.bufnr, self)
  elseif not info._layout_managed and info.bufnr ~= self.scratch then
    -- Direct contexts have no pane to keep the display alive. This
    -- temporary grant must not replace the log's own standalone scratch.
    buf._reserve_display(self, info.bufnr)
  end
  local previous, previous_token = state.bufnr, self.writer
  -- The first pane or raw mount can share an existing standalone grant.
  -- Keep its identity across subsequent mounts, in either disposal order.
  if self.standalone then
    local shared = rawequal(previous_token, token) or self.reader_bufnr == info.bufnr
    self.standalone_writer = shared and token or nil
  end
  if previous ~= info.bufnr then
    self.projection, self.ready_views = nil, {}
  end
  state.bufnr, state.attachment, self.writer = info.bufnr, mode, token
  -- Direct readers and mounted readers share one projection and icon source.
  theme._set_active_icons(self, self.opts.icons, has_reader)
  if previous_token and not rawequal(token, previous_token) then
    release_writer(previous, self.ns, previous_token)
  end
  self:_register()
end

function Log:_scratch()
  if not self.scratch or not api.nvim_buf_is_valid(self.scratch) then
    assert(not self.creating_scratch, "log scratch creation is already in progress")
    -- BufNew can synchronously close the client before a first direct
    -- reader or raw mount has acquired a buffer or a writer.
    local registered = self.registry_id
    self.creating_scratch = true
    self:_register()
    local ok, created =
      pcall(buf.create_scratch, { role = "log", client = self.opts.client, _owner = self })
    self.creating_scratch = nil
    if not ok then
      if
        not registered
        and not self.has_content
        and not self.stream_started
        and not self.writer
        and not self.display_holds
      then
        guard.unregister_instance(self.registry_id)
        self.registry_id = nil
      elseif self.registry_id then
        self:_register()
      end
      error(created, 0)
    end
    self.scratch = created
    self:_register()
    if self.state.destroyed then
      -- Keep a failed wipeout reachable for a later cleanup retry.
      self:destroy()
      return nil
    end
  end
  return self.scratch
end

function Log:_standalone_buffer()
  local state = self.state
  if self.preferred_lifetime and not buf._same_buffer(self.preferred_lifetime) then
    return
  end
  if state.bufnr and api.nvim_buf_is_valid(state.bufnr) then
    return state.bufnr
  end
  if not self.preferred_bufnr and self.opts.attachment ~= "lent_display" and self.standalone then
    local scratch = self:_scratch()
    if not self.standalone then
      return state.bufnr
    end
    self.writer, self.projection, self.ready_views = nil, nil, {}
    state.bufnr, state.attachment = scratch, "owned_display"
    return scratch
  end
end

local function view_width(windows, closing)
  local current = api.nvim_get_current_tabpage()
  local width, background, empty
  for _, winid in ipairs(windows) do
    if
      winid ~= closing
      and api.nvim_win_is_valid(winid)
      and not api.nvim_win_get_config(winid).hide
    then
      local available = buf._text_width(winid)
      if available == 0 then
        empty = 0
      elseif api.nvim_win_get_tabpage(winid) == current then
        width = math.min(width or available, available)
      else
        background = math.min(background or available, available)
      end
    end
  end
  return width or background or empty or vim.o.columns
end

-- A reader may simply display log:bufnr() without mounting a widget.
-- Observe the shared width once per log, including native hide/reveal.
function Log:_watch_readers(width)
  self.reader_width = width
  if not width then
    if self.reader_watch then
      pcall(api.nvim_del_autocmd, self.reader_watch)
      self.reader_watch = nil
    end
  elseif not self.reader_watch then
    self.reader_watch = api.nvim_create_autocmd(
      { "WinResized", "VimResized", "WinClosed", "TabEnter", "SafeState" },
      {
        callback = function(ev)
          local bufnr = self.state.bufnr
          if not live_grant(bufnr, self.ns, self.writer) then
            self:_stop_paint()
            return
          end
          local closing = ev.event == "WinClosed" and tonumber(ev.match)
          if view_width(fn.win_findbuf(bufnr), closing) ~= self.reader_width then
            self:_request_paint()
          end
        end,
      }
    )
  end
end

local function overlay_line(kind, message, icons_spec, width)
  local label, highlight = unpack(overlays[kind])
  message = message or label
  local fragments = type(message) == "string" and { { message, highlight } } or message
  local icons = theme._measure_icons(icons_spec)
  if kind == "loading" and icons.loading ~= "" then
    fragments = vim.list_extend({ { icons.loading .. " ", highlight } }, fragments)
  end
  return text.compile(text.fit(fragments, width, { icons = icons }))
end

function Log:_draw()
  local state = self.state
  local bufnr = state.bufnr
  -- A flush can be queued by the host before the window loss observer runs.
  for ctx, entry in pairs(self.contexts) do
    local raw = entry.raw
    if raw and not raw.mounting and not shows(raw.winid, raw.bufnr) then
      self:_detach(ctx, false)
    end
  end
  if not self.writer and self.standalone and self:_attachment_for({ bufnr = bufnr }) then
    self:_claim({ bufnr = bufnr })
  end
  local token = self.writer
  if not live_grant(bufnr, self.ns, token) then
    return
  end

  local kind, revision = state.state_kind, self.stream_revision
  local records = state.record_numbers
  local ready = kind == "ready"
  local projection = self.projection
  local was_ready = projection and projection.kind == "ready"
  local new_output = not was_ready or projection.revision ~= revision
  local ready_source = not projection or was_ready
  local old_count = ready_source and api.nvim_buf_line_count(bufnr) or 0
  local old_records = was_ready and projection.records
  local old_tail = old_records and (old_records[#old_records] or 0) or old_count
  local windows, views = fn.win_findbuf(bufnr), {}
  for _, winid in ipairs(windows) do
    if shows(winid, bufnr) then
      local saved = ready and self.ready_views[winid]
      if not saved then
        local view = save_view(winid)
        saved = {
          view = view,
          tail = view.lnum >= old_count and old_tail or nil,
        }
        -- Before the first ready projection, the lent buffer's original rows
        -- already have stream ordinals. Later views refer to the painted ring.
        if old_records then
          view.lnum = old_records[view.lnum] or view.lnum
          view.topline = old_records[view.topline] or view.topline
        end
      end
      views[winid] = saved
    end
  end

  local padding = self.opts.padding or 0
  local width = (not ready or padding > 0) and view_width(windows)
  if padding > 0 and width <= 2 * padding then
    padding = 0
  end
  local doc = { lines = {} }
  if ready then
    for row, line in ipairs(state.ring_lines) do
      doc.lines[row] = { text = line, spans = {} }
    end
  else
    doc.lines[1] = overlay_line(kind, self.message, self.opts.icons, width - 2 * padding)
  end

  if state.attachment == "owned_display" and vim.bo[bufnr].undolevels ~= -1 then
    vim.bo[bufnr].undolevels = -1
  end
  if
    self.repaint
    or state.destroyed
    or self.writer ~= token
    or not live_grant(bufnr, self.ns, token)
  then
    return
  end
  local result, committed = render._apply_internal(bufnr, self.ns, doc, {
    padding = padding,
    highlights = self.opts.highlights,
  }, token)
  if not committed or self.writer ~= token or not live_grant(bufnr, self.ns, token) then
    return
  end

  -- Only overlays contain fitted text. Their reflow must not replace the
  -- saved views of readers who were following or reviewing the real log.
  theme._watch_widths(self, not ready and Log._request_paint or nil)
  self:_watch_readers(width)
  self.projection = { kind = kind, records = ready and records or nil, revision = revision }
  if not ready then
    if ready_source then
      self.ready_views = views
    end
    return
  end

  self.ready_views = {}
  -- An identical first paint establishes the projection without moving any view.
  local tail = records[#records] or 0
  if result.writes == 0 and (not new_output or (not projection and tail == #records)) then
    return
  end
  local count = math.max(1, #doc.lines)
  for winid, saved in pairs(views) do
    if shows(winid, bufnr) then
      if new_output and state.follow and saved.tail and saved.tail ~= tail then
        api.nvim_win_set_cursor(winid, { count, 0 })
      else
        local view = saved.view
        view.lnum = retained_row(records, view.lnum)
        view.topline = retained_row(records, view.topline)
        restore_view(winid, view)
      end
    end
  end
end

function Log:_request_paint()
  if self.painting then
    self.repaint = true
  elseif not self.paint_pending and not self.state.destroyed then
    self.paint_pending = true
    vim.schedule(function()
      if self.paint_pending then
        self.paint_pending = false
        self.paint_delivery.run()
      end
    end)
  end
end

function Log:_paint()
  local state = self.state
  if state.destroyed or not self.has_content or self.creating_scratch then
    return
  end
  -- Only allocate after textlock, and let BufNew updates feed this same paint.
  if self.standalone and #state.ring_lines > 0 then
    self:_standalone_buffer()
  end
  if state.destroyed or not state.bufnr or not api.nvim_buf_is_valid(state.bufnr) then
    return
  end
  if self.painting then
    self.repaint = true
    return
  end
  self.painting = true
  local ok, err = pcall(self._draw, self)
  self.painting = false
  if self.repaint then
    self.repaint = nil
    self:_request_paint()
  end
  if not ok then
    error(err, 0)
  end
end

local function set_notice(self, notice)
  if notice == self.notice then
    return
  end
  self.notice = notice
  self.notice_record = notice and self.state.last_record
  self.notice_delivery.run()
end

function Log:_merge_queue()
  local state = self.state
  if state.queue_count == 0 then
    return
  end
  local count = #state.ring_lines
  local total = count + state.queue_count
  local trimmed = math.max(0, total - state.max_lines)
  local retained, records = {}, {}
  for row = trimmed + 1, total do
    retained[#retained + 1] = row <= count and state.ring_lines[row]
      or state.queue[queue_index(state, row - count - 1)]
    records[#retained] = row <= count and state.record_numbers[row]
      or state.last_record - (total - row)
  end
  state.ring_lines, state.record_numbers = retained, records
  empty_queue(state)
  self.stream_revision = self.stream_revision + 1
  self.has_content = true
  -- A deferred resume can drain its own records and newer output together.
  if self.notice_record ~= state.last_record then
    set_notice(self, nil)
  end
end

function Log:_cancel_flush()
  self.flush_guard:cancel()
  self.flush_delivery.cancel()
  self.flush_pending = nil
  local timer = self.timer
  self.timer = nil
  if timer then
    timer:stop()
    timer:close()
  end
end

-- A pause freezes the projected ring. Keep parsing into the same bounded
-- queue, including pending pre-pause records, until the shared resume.
local function pause(self)
  local state = self.state
  if state.destroyed or state.interval then
    return
  end
  self:_cancel_flush()
  state.interval = { start = state.last_record, truncated = false }
  set_notice(self, nil)
end

-- Use the cancellable stream drain even for an immediate flush. The queue
-- stays bounded and the displayed ring stays frozen if pause wins the race
-- to the main loop. Detaching a reader cannot cancel the merge.
local function flush_now(self)
  self:_cancel_flush()
  self.flush_pending = true
  self.flush_delivery.run(self.flush_guard:next())
end

local function resume(self)
  local state = self.state
  local interval = state.interval
  if state.destroyed or not interval then
    return { unread = 0, truncated = false }
  end
  state.interval = nil
  local unread = state.last_record - interval.start
  local truncated = interval.truncated or unread > state.max_lines
  local notice = { { unread .. " unread", "DevonInfo" } }
  if truncated then
    notice[#notice + 1] = { " truncated", "DevonWarn" }
  end
  set_notice(self, notice)
  if not state.destroyed and not state.interval and state.queue_count > 0 then
    flush_now(self)
  end
  return { unread = unread, truncated = truncated }
end

function Log:_schedule_flush()
  if self.flush_pending then
    return
  end
  self.flush_pending = true
  local token = self.flush_guard:next()
  local function current()
    return not self.state.destroyed and self.flush_guard:is_current(token)
  end
  local function flush()
    if current() then
      self.flush_delivery.run(token)
    end
  end
  vim.schedule(function()
    if not current() then
      return
    end
    local delay = self.state.flush_ms
    if delay == 0 then
      flush()
      return
    end
    local timer, err = vim.uv.new_timer()
    if not timer then
      self:_cancel_flush()
      error(err, 0)
    end
    self.timer = timer
    local ok, started, failure = pcall(timer.start, timer, delay, 0, flush)
    if not ok or not started then
      self:_cancel_flush()
      error(ok and failure or started, 0)
    end
  end)
end

function Log:append(chunks)
  local state = self.state
  if state.destroyed then
    return
  end
  if type(chunks) == "string" then
    chunks = { chunks }
  end
  assert(type(chunks) == "table", "log chunks must be a string or a list of strings")
  local received = false
  for _, chunk in ipairs(chunks) do
    assert(type(chunk) == "string", "log chunks must be strings")
    received = received or chunk ~= ""
  end
  if not received then
    return
  end
  -- A partial line or escape sequence is already client-owned work,
  -- even though it requires neither a timer nor a buffer yet.
  self.stream_started = true
  self:_register()
  parse(state, chunks)
  if not state.interval and state.queue_count > 0 then
    self:_schedule_flush()
  end
end

function Log:clear()
  local state = self.state
  if state.destroyed then
    return
  end
  self:_register()
  self:_cancel_flush()
  empty_queue(state)
  state.ring_lines, state.record_numbers, state.last_record = {}, {}, 0
  state.parser = new_parser()
  if state.interval then
    state.interval = { start = 0, truncated = false }
  end
  set_notice(self, nil)
  self.ready_views = {}
  self.stream_revision = self.stream_revision + 1
  self.has_content = true
  if state.state_kind == "ready" then
    self.paint_delivery.run()
  end
end

function Log:set_follow(enabled)
  vim.validate("log follow", enabled, "boolean")
  self.state.follow = enabled
end

function Log:set_state(kind, message)
  local state = self.state
  assert(not state.destroyed, "cannot set state on a destroyed log")
  assert(kind == "ready" or overlays[kind], "invalid log state")
  if kind == "ready" then
    message = nil
  elseif message ~= nil and type(message) ~= "string" then
    assert(vim.islist(message), "log state message must be a string or a fragment list")
    text.compile(message)
    message = vim.deepcopy(message)
  end
  if kind ~= state.state_kind or not vim.deep_equal(message, self.message) then
    state.state_kind, self.message = kind, message
    self.has_content = true
  end
  if kind == "ready" and not state.interval and state.queue_count > 0 then
    flush_now(self)
  elseif self.has_content then
    self:_register()
    self.paint_delivery.run()
  end
end

function Log:bufnr()
  assert(not self.state.destroyed, "cannot get the buffer of a destroyed log")
  assert(not vim.in_fast_event(), "log:bufnr() requires the main loop")
  local previous = self.state.bufnr
  local bufnr = assert(self:_standalone_buffer(), "log requires a live display buffer")
  -- A caller can display this buffer before the first paint acquires a
  -- writer. Remember the buffer, but still require a live reader on detach.
  if self.standalone then
    self.reader_bufnr = bufnr
  elseif
    (bufnr == self.preferred_bufnr or bufnr == self.scratch)
    and live_grant(bufnr, self.ns, self.writer)
  then
    -- A direct reader can arrive after a mount acquired the writer. Keep
    -- only this grant eligible for continuation, never a successor's.
    self.standalone_writer = self.writer
  end
  if previous ~= bufnr and self.has_content then
    self:_request_paint()
  end
  return bufnr
end

-- Preserve the caller's buffer even if it would normally be wiped when hidden.
function Log:_restore_raw(raw)
  if not shows(raw.winid, raw.bufnr) or not api.nvim_buf_is_valid(raw.previous) then
    return
  end
  for ctx in pairs(self.contexts) do
    if ctx.winid == raw.winid then
      return
    end
  end
  if raw.previous ~= raw.bufnr then
    buf._swap_display_buffer(raw.winid, raw.bufnr, raw.previous)
  end
  if shows(raw.winid, raw.previous) then
    restore_view(raw.winid, raw.view)
  end
end

function Log:_stop_paint()
  self.standalone_writer, self.reader_bufnr = nil, nil
  theme._set_active_icons(self, nil)
  self.paint_pending, self.repaint = false, nil
  self.paint_delivery.cancel()
  self:_watch_readers(nil)
  theme._watch_widths(self, nil)
end

function Log:_detach(ctx, restore)
  local entry = self.contexts[ctx]
  if not entry then
    return
  end
  self.contexts[ctx] = nil
  local errors, token = {}, self.writer
  local prior = entry.prior
  if self.notice and ctx._set_right_chrome then
    attempt(errors, ctx._set_right_chrome, nil)
  end
  if entry.raw then
    for _, id in ipairs(entry.raw.autocmds) do
      pcall(api.nvim_del_autocmd, id)
    end
    if entry.raw.unwatch then
      pcall(entry.raw.unwatch)
    end
  end
  if not next(self.contexts) then
    if
      prior
      and prior.bufnr == self.state.bufnr
      and token
      and not live_grant(self.state.bufnr, self.ns, token)
    then
      prior.revoked = true
    end
    if
      prior
      and not prior.revoked
      and prior.detach_generation == self.detach_generation
      and prior.writer
      and rawequal(prior.writer, token)
      and not self.state.destroyed
    then
      self.standalone = true
    elseif
      not prior
      and not restore
      and not ctx._replacing_widget
      and not self.state.destroyed
      and token
      and ((entry.raw and ctx.bufnr == self.scratch) or rawequal(token, self.standalone_writer))
      and has_reader(self, ctx.winid)
    then
      self.standalone = true
      if self.reader_width and not self.painting then
        self:_request_paint()
      end
    else
      self:_stop_paint()
      self.writer = nil
      attempt(errors, release_writer, self.state.bufnr, self.ns, token)
    end
  end
  if entry.unsubscribe then
    attempt(errors, entry.unsubscribe)
  end
  if entry.raw then
    attempt(errors, buf._restore_display, self, entry.raw, restore)
  end
  if
    self.display_holds
    and not self.pending_restores
    and not self.state.destroyed
    and not next(self.contexts)
  then
    attempt(errors, buf._sync_displays, self, nil)
    guard._set_owned_scratch(self.registry_id, self.scratch ~= nil or self.display_holds ~= nil)
  end
  if errors[1] then
    error(errors[1], 0)
  end
end

local function prior_claim(self)
  local bufnr = self.state.bufnr
  local writer = self.standalone and self.writer
  -- An expired writer cannot resume as an unclaimed standalone reader.
  local revoked = writer and not live_grant(bufnr, self.ns, writer)
  return {
    bufnr = bufnr,
    attachment = self.state.attachment,
    standalone = self.standalone,
    detach_generation = self.detach_generation,
    scratch = self.scratch,
    registered = self.registry_id,
    writer = not revoked and writer or nil,
    revoked = revoked,
    reader_bufnr = self.reader_bufnr,
  }
end

local function rollback_claim(self, prior)
  if self.state.destroyed or self.pending_restores or next(self.contexts) then
    return
  end
  -- A failed implicit mount must not redirect subsequent standalone output.
  self.standalone = prior.standalone
    and not prior.revoked
    and prior.detach_generation == self.detach_generation
  self.reader_bufnr = self.standalone and prior.reader_bufnr or nil
  if self.state.bufnr ~= prior.bufnr then
    self.projection, self.ready_views = nil, {}
  end
  self.state.bufnr, self.state.attachment = prior.bufnr, prior.attachment
  if self.scratch and self.scratch ~= prior.scratch then
    -- If deletion is vetoed, keep both the claim and its cleanup registration.
    buf._release_display(self.scratch, self)
    self.scratch = prior.scratch
  end
  if self.standalone and prior.writer and not self.writer and self:_attachment_for(prior) then
    self:_claim(prior)
    if self.has_content then
      self:_request_paint()
    end
  end
  if prior.registered or self.has_content or self.stream_started or self.display_holds then
    self:_register()
  else
    guard.unregister_instance(self.registry_id)
    self.registry_id = nil
  end
end

function Log:attach(ctx)
  if self.contexts[ctx] then
    return self:on_resize(ctx)
  end
  local prior = prior_claim(self)
  local entry = { prior = prior }
  self:_claim(ctx)
  self.contexts[ctx], self.standalone = entry, false
  local ok, err = pcall(function()
    if ctx.on_dispose then
      local unsubscribe = ctx.on_dispose(function()
        self:_detach(ctx, false)
      end)
      if self.contexts[ctx] == entry then
        entry.unsubscribe = unsubscribe
      elseif unsubscribe then
        unsubscribe()
      end
    end
    if self.contexts[ctx] == entry and self.notice and ctx._set_right_chrome then
      ctx._set_right_chrome(self.notice)
    end
    if self.contexts[ctx] == entry and self.has_content then
      self:_request_paint()
    end
  end)
  if not ok then
    pcall(self._detach, self, ctx, false)
    pcall(rollback_claim, self, prior)
    error(err, 0)
  end
  entry.prior = nil
  if self.contexts[ctx] ~= entry then
    rollback_claim(self, prior)
  end
end

function Log:detach(ctx)
  if ctx then
    return self:_detach(ctx, true)
  end
  -- A full detach also withdraws standalone claims saved by in-flight
  -- mounts, even before their first paint or after disposal of the context.
  self.detach_generation = self.detach_generation + 1
  local errors = {}
  attempt(errors, buf._retry_restores, self)
  for _, bound in ipairs(vim.tbl_keys(self.contexts)) do
    attempt(errors, self._detach, self, bound, true)
  end
  if self.standalone then
    self:_stop_paint()
    local token = self.writer
    self.standalone, self.writer = false, nil
    attempt(errors, release_writer, self.state.bufnr, self.ns, token)
  end
  if errors[1] then
    error(errors[1], 0)
  end
end

function Log:on_resize(ctx)
  if self.contexts[ctx] and (self.state.state_kind ~= "ready" or (self.opts.padding or 0) > 0) then
    self:_request_paint()
  end
end

function Log:mount(target)
  assert(not self.state.destroyed, "cannot mount a destroyed log")
  if type(target) == "table" then
    return target:mount(self)
  end

  local winid = target == 0 and api.nvim_get_current_win() or target
  assert(integer(winid, 1) and api.nvim_win_is_valid(winid), "invalid raw log window")
  for ctx, entry in pairs(self.contexts) do
    if ctx.winid == winid then
      if shows(winid, ctx.bufnr) or not entry.raw or entry.raw.mounting then
        return
      end
      self:_detach(ctx, false)
      break
    end
  end

  local state, previous_scratch = self.state, self.scratch
  local bufnr = self.preferred_bufnr or (next(self.contexts) and state.bufnr) or previous_scratch
  local previous = api.nvim_win_get_buf(winid)
  assert(previous == bufnr or not vim.wo[winid].winfixbuf, "raw log window has winfixbuf enabled")
  local ctx, prior = { winid = winid }, prior_claim(self)
  local ok, err = pcall(function()
    if
      not self.preferred_bufnr
      and (not bufnr or (bufnr == previous_scratch and not api.nvim_buf_is_valid(bufnr)))
    then
      assert(self.opts.attachment ~= "lent_display", "lent log mount requires a display buffer")
      bufnr = assert(self:_scratch(), "log was destroyed while creating its buffer")
    end
    assert(shows(winid, previous), "raw log window changed during mount")
    ctx.bufnr = bufnr
    local raw = {
      winid = winid,
      bufnr = bufnr,
      previous = previous,
      view = save_view(winid),
      autocmds = {},
      mounting = true,
    }
    self:_claim(ctx)
    local entry = { raw = raw, prior = prior }
    self.contexts[ctx], self.standalone = entry, false
    local token = self.writer
    buf._link_restore(raw)
    if previous ~= bufnr then
      buf._swap_display_buffer(winid, previous, bufnr)
    end
    assert(
      self.contexts[ctx] and shows(winid, bufnr) and live_grant(bufnr, self.ns, token),
      "raw log mount lost its window, buffer, or writer grant"
    )
    raw.mounting = nil
    raw.autocmds[1] = api.nvim_create_autocmd("WinClosed", {
      pattern = tostring(winid),
      callback = function()
        self:_detach(ctx, false)
      end,
    })
    raw.unwatch = buf._watch_raw_window(raw, function()
      self:_detach(ctx, false)
    end)
    buf._inherit_restore(raw)
    entry.prior = nil
    if self.has_content then
      self:_request_paint()
    end
  end)
  if not ok then
    pcall(self._detach, self, ctx, true)
    pcall(rollback_claim, self, prior)
    error(err, 0)
  end
end

function Log:destroy()
  local state = self.state
  if
    self.destroying
    or (
      state.destroyed
      and not self.scratch
      and not self.display_holds
      and not self.pending_restores
    )
  then
    return
  end
  self.destroying, state.destroyed = true, true
  local errors = {}
  self:_stop_paint()
  attempt(errors, self._cancel_flush, self)
  empty_queue(state)
  state.ring_lines, state.record_numbers = {}, {}
  state.parser = new_parser()
  self.ready_views, self.projection, self.message = {}, nil, nil
  self.notice_delivery.cancel()
  attempt(errors, self.detach, self)
  state.interval, self.notice = nil, nil
  state.bufnr = nil
  if self.preferred_lifetime then
    buf._unpin_buffer(self.preferred_lifetime, self)
    self.preferred_lifetime = nil
  end
  if self.pending_restores then
    self.destroying = nil
    error(errors[1], 0)
  end
  if self.scratch then
    attempt(errors, function()
      buf._release_display(self.scratch, self)
      self.scratch = nil
    end)
  end
  attempt(errors, buf._sync_displays, self, nil)
  if not self.scratch and not self.display_holds then
    guard.unregister_instance(self.registry_id)
    self.registry_id = nil
  end
  self.destroying = nil
  if errors[1] then
    error(errors[1], 0)
  end
end

---@param opts? DevonLogOpts
---@return DevonLog
function M.new(opts)
  vim.validate("log options", opts, "table", true)
  opts = vim.tbl_extend("force", {}, opts or {})
  assert(opts.attachment == nil or display_mode(opts.attachment), "invalid log display attachment")
  assert(opts.padding == nil or integer(opts.padding, 0), "invalid log padding")
  vim.validate("log follow", opts.follow, "boolean", true)
  vim.validate("log client", opts.client, "string", true)
  local function limit(name, default, minimum)
    local value = opts[name]
    if value == nil then
      return default
    end
    assert(integer(value, minimum), "invalid log " .. name)
    return value
  end

  local preferred = opts.bufnr
  if preferred == 0 then
    preferred = api.nvim_get_current_buf()
  end
  local state = {
    bufnr = preferred,
    attachment = opts.attachment or "owned_display",
    max_lines = limit("max_lines", 2000, 1),
    max_queue_bytes = limit("max_queue_bytes", 262144, 1),
    max_partial_bytes = limit("max_partial_bytes", 16384, 1),
    flush_ms = limit("flush_ms", 50, 0),
    follow = opts.follow ~= false,
    parser = new_parser(),
    state_kind = "ready",
    ring_lines = {},
    record_numbers = {},
    last_record = 0,
    destroyed = false,
  }
  empty_queue(state)
  local self = setmetatable({
    state = state,
    opts = opts,
    preferred_bufnr = preferred,
    standalone = true,
    detach_generation = 0,
    contexts = {},
    ready_views = {},
    flush_guard = guard.new(),
    stream_revision = 0,
  }, Log)
  -- Initial mount, resize, clear and state changes can paint independently
  -- of the stream timer. Always draw the latest state after the lock lifts.
  self.paint_delivery = guard._outside_textlock(function()
    self:_paint()
  end)
  self.flush_delivery = guard._outside_textlock(function(token)
    if state.destroyed or not self.flush_guard:is_current(token) then
      return
    end
    -- Keep accepted lines in the bounded queue until the drain can paint.
    self:_cancel_flush()
    self:_merge_queue()
    if state.state_kind == "ready" or not self.projection then
      self.paint_delivery.cancel()
      self:_paint()
    end
  end)
  if preferred ~= nil then
    state.attachment =
      assert(self:_attachment_for({ bufnr = preferred }), "invalid log display buffer")
    self.preferred_lifetime = buf._pin_buffer(preferred, self)
  end
  self._can_attach = function(info, releasing_writer)
    local mode, token = self:_attachment_for(info, releasing_writer)
    return mode ~= nil, token
  end
  self.pause, self.resume = pause, resume
  self.notice_delivery = guard._outside_textlock(function()
    for ctx in pairs(self.contexts) do
      if not self.state.destroyed and ctx._set_right_chrome then
        ctx._set_right_chrome(self.notice)
      end
    end
  end)
  return self
end

return M
