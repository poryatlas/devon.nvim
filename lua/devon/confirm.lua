local buf = require("devon.buf")
local guard = require("devon.guard")
local render = require("devon.render")
local style = require("devon.style")
local text = require("devon.text")
local win = require("devon.win")

local api, fn = vim.api, vim.fn
local M = {}
local Confirm = {}
Confirm.__index = Confirm
local Review = setmetatable({}, { __index = Confirm })
Review.__index = Review
local refresh_serial = 0
local external_bindings, external_serial = {}, 0

local preview_fields = { "preview", "on_regenerate", "arm_delay_ms", "enabled", "reason" }

local function validate_presentation(opts, optional_title, review)
  if not review then
    for _, key in ipairs(preview_fields) do
      assert(
        rawget(opts, key) == nil,
        "confirm." .. key .. " requires a preview and a valid refresh"
      )
    end
  end
  style._validate_fragments("title", opts.title, optional_title)
  style._validate_fragments("message", opts.message, true)
  vim.validate("cancel_label", opts.cancel_label, "string", true)
  vim.validate("confirm_label", opts.confirm_label, "string", true)
end

local function validate(opts, done, review)
  vim.validate("confirm options", opts, "table")
  vim.validate("done", done, "function")
  validate_presentation(opts, false, review)
  local token = opts.cancel_on
  if token ~= nil then
    vim.validate("cancel_on", token, "table")
    vim.validate("cancel_on.is_cancelled", token.is_cancelled, "function")
    vim.validate("cancel_on.on_cancel", token.on_cancel, "function")
  end
  local binding = opts.bind
  if binding ~= nil then
    vim.validate("bind", binding, "table")
    vim.validate("bind.widget", binding.widget, "table")
    vim.validate("bind.widget._membership", binding.widget._membership, "function")
    vim.validate("bind.widget._on_model_change", binding.widget._on_model_change, "function")
    vim.validate("bind.id", binding.id, "string")
    vim.validate("bind.cancel_on_hidden", binding.cancel_on_hidden, "boolean", true)
  end
  return style._modal_window_opts(opts, "confirm")
end

local function message_lines(message)
  local lines, fragments = {}, {}
  if type(message) == "string" then
    message = message == "" and {} or { message }
  end
  for _, fragment in ipairs(message or {}) do
    local plain = type(fragment) == "string"
    local value = plain and fragment or fragment[1]
    local parts = vim.split(value:gsub("\r\n", "\n"), "\n", { plain = true })
    for index, part in ipairs(parts) do
      if index > 1 then
        lines[#lines + 1] = text.compile(fragments)
        fragments = {}
      end
      fragments[#fragments + 1] = plain and part or { part, fragment[2] }
    end
  end
  if #fragments > 0 then
    lines[#lines + 1] = text.compile(fragments)
  end
  return lines
end

local function option(label, selected, left)
  if selected then
    return { "[" .. label .. "]", "DevonAccent" }
  end
  return { left and (" " .. label .. " ") or ("  " .. label), "DevonMuted" }
end

local function document(presentation, choice)
  local lines = message_lines(presentation.message)
  if presentation.review then
    if presentation.reason then
      lines[#lines + 1] = text.compile({ { presentation.reason, "DevonWarn" } })
    end
    lines[#lines + 1] = text.compile({ { presentation.review.name, "DevonAccent" } })
  end
  local left = option(presentation.cancel_label, choice == "cancel", true)
  local right = option(presentation.confirm_label, choice == "confirm")
  lines[#lines + 1] = text.compile({ left, "  ", right })
  local column = choice == "cancel" and 0 or #left[1] + 2
  return { lines = lines }, column
end

local function geometry(opts, presentation, doc)
  local width = opts.width
  if width == nil or width == "auto" then
    local title = presentation.title
    local natural_width =
      text.display_width(text.compile(type(title) == "string" and { title } or title).text)
    for _, line in ipairs(doc.lines) do
      natural_width = math.max(natural_width, text.display_width(line.text))
    end
    width = { cells = natural_width + 2 * (opts.padding or 1), min = 40, max = 80 }
  end
  local config = vim.tbl_extend("force", opts, { title = presentation.title, width = width })
  local area = style.popup_opts(config, opts.setup_opts)
  local padding = math.min(area.padding, math.max(0, math.floor((area.inner_width - 1) / 2)))
  if opts.height == nil or opts.height == "auto" then
    local usable_width = math.max(1, area.inner_width - padding)
    local height = 0
    for _, line in ipairs(doc.lines) do
      height = height + math.max(1, math.ceil(text.display_width(line.text) / usable_width))
    end
    local edges = style.border_edges(area.border)
    if edges.top == 0 and edges.bottom == 0 then
      height = height + 1
    end
    config.height = height
  end
  return config, padding
end

local function visible(winid)
  return api.nvim_win_is_valid(winid) and not api.nvim_win_get_config(winid).hide
end

function Confirm:_owns_buffer()
  return self.winid ~= nil
    and self.float:is_open()
    and api.nvim_win_get_buf(self.winid) == self.bufnr
end

function Confirm:_visible()
  return self:_owns_buffer() and visible(self.winid) and visible(self.opts.owner_win)
end

function Confirm:_lose_ui()
  if self.phase == "closed" or self.cancel_requested then
    return
  end
  self.cancel_requested = true
  if self.phase == "open" then
    vim.schedule(function()
      self:_finish()
    end)
  end
end

function Confirm:is_open()
  if self.phase ~= "open" or self.cancel_requested then
    return false
  end
  if vim.in_fast_event() or self:_visible() then
    return true
  end
  -- A host can hide and show the window in a single input burst.
  -- Latch the observation now, but never close a window inside a query.
  self:_lose_ui()
  return false
end

-- Once lost, an owner cannot be reinstated by a later host callback.
function Confirm:_check_owner()
  if self.phase ~= "closed" and not vim.in_fast_event() and not visible(self.opts.owner_win) then
    self:_lose_ui()
  end
end

-- The second opening query already has a dialog. Before creation and
-- after intentional teardown only the owner participates in authorization.
function Confirm:_check_ui()
  if self.cancel_requested or vim.in_fast_event() then
    return
  end
  if self.phase == "open" or (self.phase == "opening" and self.winid) then
    if not self:_visible() then
      self:_lose_ui()
    end
  else
    self:_check_owner()
  end
end

-- An error in a query, event or cleanup must not prevent the remaining steps.
function Confirm:_attempt(callback, ...)
  local ok, value, extra = pcall(callback, ...)
  -- A query can hide another dialog or a shared owner until the next
  -- query. Check the original batch while that loss is still observable.
  if self.batch then
    for _, peer in ipairs(self.batch.peers) do
      peer:_check_ui()
    end
  else
    self:_check_ui()
  end
  if not ok and not self.failure then
    self.failure = { err = value }
    if self.batch and not self.batch.failure then
      self.batch.failure = self.failure
    end
  end
  return ok, value, extra
end

-- A query may notify observers, recreate the ID and even open a new dialog.
-- Only invalidate requests that already existed when the query began.
local function invalidate_external(binding, through, hidden_only)
  for request, serial in pairs(external_bindings) do
    local other = request.binding
    if
      serial <= through
      and rawequal(other.widget, binding.widget)
      and other.id == binding.id
      and (not hidden_only or other.cancel_on_hidden)
    then
      request.target_lost = true
    end
  end
end

function Confirm:_member(through)
  local binding = self.binding
  if not binding then
    return true
  end
  if self.target then
    return not self.target.invalid
  end
  if self.target_lost then
    return false
  end
  if self.checking_member then
    invalidate_external(binding, self.checking_member, false)
    return false -- Reentered before the previous query could establish membership.
  end
  through = through or external_serial
  self.checking_member = through
  local ok, present, visible = self:_attempt(function()
    return binding.widget:_membership(binding.id)
  end)
  self.checking_member = nil
  if not ok or present ~= true or visible ~= true then
    invalidate_external(binding, through, ok and present == true and visible == false)
  end
  return ok and not self.target_lost and not self.cancel_requested
end

function Confirm:_authorized()
  if self.cancel_requested or not self:_member() then
    return false
  end
  if self.token then
    local ok, cancelled = self:_attempt(function()
      return self.token:is_cancelled()
    end)
    if not ok or cancelled ~= false then
      return false
    end
  end
  return not self.cancel_requested
    and not self.target_lost
    and not (self.target and self.target.invalid)
end

-- A single external notification can remove several IDs. Defer delivery
-- for every old request from this source before invoking even the first
-- query: one query can cancel another request whose done() restores the IDs.
function Confirm:_model_changed(binding)
  if self.batch then
    self:_member(self.batch.through)
    return
  end
  local peers = {}
  local batch = { through = external_serial, accepted = {}, peers = peers }
  for request in pairs(external_bindings) do
    if not request.batch and rawequal(request.binding.widget, binding.widget) then
      request.batch = batch
      peers[#peers + 1] = request
    end
  end
  table.sort(peers, function(a, b)
    return external_bindings[a] < external_bindings[b]
  end)
  local checked = {}
  local function check(request)
    local id = request.binding.id
    if not checked[id] and not request.cancel_requested and not request.target_lost then
      checked[id] = true
      request:_member(batch.through)
    end
  end
  check(self)
  for _, request in ipairs(peers) do
    check(request)
  end
  for _, request in ipairs(peers) do
    request.batch = nil
  end
  -- A failed listener must not keep a sibling subscribed or hide a query error.
  for _, request in ipairs(peers) do
    local cancelled = request.target_lost or request.cancel_requested
    local accepted = batch.accepted[request]
    if cancelled or accepted then
      local ok, err = pcall(cancelled and request.cancel or request._finish, request, accepted)
      if not ok and not batch.failure then
        batch.failure = { err = err }
      end
    end
  end
  if batch.failure then
    error(batch.failure.err, 0)
  end
end

function Confirm:_observe()
  -- The dialog itself only exists for part of the authorization lifetime.
  self.augroup = api.nvim_create_augroup("DevonConfirm" .. self.registry, { clear = true })
  api.nvim_create_autocmd({
    "WinClosed",
    "WinEnter",
    "WinLeave",
    "BufEnter",
    "BufWinLeave",
    "BufUnload",
    "BufDelete",
    "BufWipeout",
  }, {
    group = self.augroup,
    callback = function()
      -- A host may restore a hidden dialog before the next key or SafeState.
      -- Check both windows while the dialog belongs to this request.
      self:_check_ui()
    end,
  })
  self:_check_owner()
  local binding = self.binding
  if binding then
    local function changed()
      -- Never query the token here: its own query may notify the model.
      if self.phase == "closed" or self.cancel_requested then
        return
      end
      if not self.target then
        self:_model_changed(binding)
      elseif not self:_member() then
        self:cancel()
      end
    end
    self.target =
      render._observe_target(binding.widget, binding.id, binding.cancel_on_hidden, changed)
    if not self.target then
      external_serial = external_serial + 1
      external_bindings[self] = external_serial
      self.unsubs[#self.unsubs + 1] = binding.widget:_on_model_change(changed)
      self:_check_owner()
    end
  end
  if self.token then
    self.unsubs[#self.unsubs + 1] = self.token:on_cancel(function()
      self:cancel()
    end)
    self:_check_owner()
  end
end

function Confirm:_dispose_ui()
  self.finish_delivery.cancel()
  self.updates.cancel()
  if self.review then
    self:_stop_wait()
    if self.regenerate then
      self.regenerate.cancel()
    end
    if self.recheck then
      self.recheck.cancel()
    end
    self:_attempt(self._drop_detail, self)
  end
  if self.float then
    self:_attempt(self.float.destroy, self.float)
    self.float = nil
  end
  if self.bufnr then
    self:_attempt(buf.destroy, self.bufnr)
  end
end

function Confirm:_unregister()
  self.phase = "closed"
  if self.augroup then
    pcall(api.nvim_del_augroup_by_id, self.augroup)
    self.augroup = nil
  end
  external_bindings[self] = nil
  guard.unregister_instance(self.registry)
  self.registry = nil
  if self.target then
    self.target.release()
    self.target = nil
  end
  self.binding, self.token = nil, nil
end

function Confirm:_unsubscribe()
  while #self.unsubs > 0 do
    self:_attempt(table.remove(self.unsubs))
  end
end

function Confirm:_finish(accepted, external)
  if self.phase ~= "open" then
    return
  end
  if external then
    self.native_closed = true
    self.cancel_requested = true
  end
  if self.batch then
    -- Enter can arrive while a peer is being checked. Keep the original
    -- wording for final validation, without letting a later Enter replace it.
    if accepted then
      local pending = self.batch.accepted
      pending[self] = pending[self] or accepted
    else
      self.cancel_requested = true
    end
    return
  end
  self.finish_delivery.run(accepted)
end

function Confirm:_settle(accepted)
  if self.batch then
    -- A delivery deferred under textlock can resume inside a model query.
    return self:_finish(accepted)
  end
  local external = self.native_closed
  if self.float and not self.float:is_open() and not external then
    self.float:_reconcile_modal_close()
    return
  end
  self.phase = "finishing"
  local was_visible = self:_visible()
  if self.review and accepted and was_visible then
    local ok, readable = self:_attempt(self._readable, self)
    was_visible = ok and readable and self.armed
  end
  local focused = api.nvim_get_current_win() == self.winid and self:_owns_buffer()
  self:_dispose_ui()
  local origin = self.origin
  if
    origin.insert
    and api.nvim_get_current_win() == origin.winid
    and api.nvim_get_current_tabpage() == origin.tabpage
    and api.nvim_get_current_buf() == origin.bufnr
    and visible(origin.winid)
    and (focused or (external and self.native_focus))
  then
    self:_attempt(vim.cmd.startinsert)
  end
  -- Both sources remain subscribed through the last reentrant query. Only
  -- internal operations may run between this decision and the first event.
  local confirmed = accepted ~= nil
    and was_visible
    and self:_authorized()
    and not self.failure
    and accepted == self.requested_presentation
    and accepted == self.presentation
    and self.choice == "confirm"
    and visible(self.opts.owner_win)
    and (not self.review or (self.armed and self:_file_valid(accepted)))
  if self.review and confirmed then
    self.approval = accepted.review
  end
  self:_unregister()
  self:_attempt(self.events.finish, confirmed and "confirm" or "cancel", confirmed)
  self:_unsubscribe()
  if self.failure then
    error(self.failure.err, 0)
  end
end

function Confirm:cancel()
  if self.phase == "closed" then
    return
  end
  self.cancel_requested = true
  if not self.checking_member then
    self:_finish()
  end
end

Confirm.close = Confirm.cancel

function Confirm:_focus_choice(row, column)
  if self:_owns_buffer() then
    api.nvim_win_set_cursor(self.winid, { row, column })
    if self.review then
      api.nvim_win_call(self.winid, function()
        fn.winrestview({ topline = 1, leftcol = 0, skipcol = 0 })
      end)
    end
  end
end

function Confirm:_render(doc, padding)
  local opts = { padding = padding, highlights = self.opts.highlights }
  if not self.review then
    render.apply(self.bufnr, self.ns, doc, opts)
    return
  end
  self.choice_tick = nil
  local _, committed = render._apply_internal(self.bufnr, self.ns, doc, opts)
  assert(committed, "Confirmation write failed")
  self.choice_tick = api.nvim_buf_get_changedtick(self.bufnr)
end

function Confirm:_select(choice)
  if self.review and choice == "confirm" and (not self.armed or not self:_readable()) then
    self.recheck.run()
    return
  end
  local presentation = self.presentation
  if self.choice == choice or presentation ~= self.requested_presentation or not self:is_open() then
    return
  end
  local doc, column = document(presentation, choice)
  if self.review then
    if not pcall(self._render, self, doc, self.padding) then
      self:cancel()
      return
    end
  else
    self:_render(doc, self.padding)
  end
  if
    self:is_open()
    and self.presentation == presentation
    and self.requested_presentation == presentation
  then
    self.choice = choice
    self:_focus_choice(#doc.lines, column + self.padding)
    self.events.emit("select", function()
      return self:is_open() and self.choice == choice
    end, choice)
  end
end

function Confirm:_apply_update(presentation)
  if not self:is_open() or self.presentation == presentation then
    return
  end
  local doc, column = document(presentation, "cancel")
  local config, padding = geometry(self.opts, presentation, doc)
  self:_render(doc, padding)
  if not self:is_open() then
    return
  end
  local changed = self.choice ~= "cancel"
  self.presentation, self.choice, self.padding = presentation, "cancel", padding
  self.float:update({ title = config.title, width = config.width, height = config.height })
  if self:is_open() then
    self:_focus_choice(#doc.lines, column + padding)
    if changed then
      self.events.emit("select", function()
        return self:is_open() and self.choice == "cancel"
      end, "cancel")
    end
  end
end

local function wording(self, patch)
  return vim.tbl_extend("force", self.requested_presentation, {
    title = vim.deepcopy(patch.title),
    message = vim.deepcopy(patch.message),
    cancel_label = patch.cancel_label and text.normalize(patch.cancel_label),
    confirm_label = patch.confirm_label and text.normalize(patch.confirm_label),
  })
end

function Confirm:update(patch)
  vim.validate("confirm update", patch, "table")
  validate_presentation(patch, true)
  if (self.phase ~= "open" and self.phase ~= "finishing") or self.cancel_requested then
    return
  end
  local presentation = wording(self, patch)
  -- Publish the requested wording before its draw can be overtaken by Enter.
  if not vim.deep_equal(self.requested_presentation, presentation) then
    self.requested_presentation = presentation
  end
  self.updates.push(self.requested_presentation)
end

-- Lua's %s only covers ASCII. Include Unicode spaces, line separators and
-- zero-width spaces without calling editor APIs in a fast-event reply.
local function nonblank(value)
  if value:find("[!-~]") then
    return true
  end
  return value
    :gsub("\194\160", "")
    :gsub("\225\154\128", "")
    :gsub("\226\128[\128-\143\168\169\175]", "")
    :gsub("\226\129[\159\160]", "")
    :gsub("\227\128\128", "")
    :gsub("\239\187\191", "")
    :find("%S") ~= nil
end

local function validate_preview(spec, target, binding)
  vim.validate("confirm preview", spec, "table")
  local review = spec.review
  vim.validate("preview.review", review, "table")
  for _, k in ipairs({ "id", "name", "version" }) do
    local value = review[k]
    assert(
      type(value) == "string" and value ~= "" and render._valid_utf8(value),
      "invalid preview.review." .. k
    )
  end
  assert(nonblank(text.normalize(review.name)), "invalid preview.review.name")
  assert(not binding or review.id == binding.id, "preview.review.id must match bind.id")
  assert(
    not target or (review.id == target.id and review.name == target.name),
    "review target changed"
  )
  if spec.bufnr ~= nil then
    local b = spec.bufnr
    assert(type(b) == "number" and b > 0 and b % 1 == 0, "invalid preview.bufnr")
    local tick = spec.changedtick
    assert(
      type(tick) == "number" and tick >= 0 and tick % 1 == 0,
      "preview.changedtick required for borrowed files"
    )
  else
    assert(spec.changedtick == nil, "preview.changedtick requires a file")
  end
  return { id = review.id, name = review.name, version = review.version }
end

local function prepare_review(opts)
  local review = validate_preview(opts.preview, nil, opts.bind)
  vim.validate("on_regenerate", opts.on_regenerate, "function", true)
  vim.validate("enabled", opts.enabled, "boolean", true)
  vim.validate("reason", opts.reason, "string", true)
  local delay = opts.arm_delay_ms
  assert(
    delay == nil or (type(delay) == "number" and delay >= 0 and delay % 1 == 0),
    "invalid arm_delay_ms"
  )
  -- Preflight before creating either display. The caller's tick, never the
  -- current tick, is the binding between a file and a business version.
  require("devon.preview")._prepare(opts.preview)
  return review
end

function Review:_file_valid(p)
  local b = p.preview.bufnr
  return not b
    or (api.nvim_buf_is_loaded(b) and api.nvim_buf_get_changedtick(b) == p.preview.changedtick)
end

function Review:_drop_detail()
  local detail = self.detail
  self.detail, self.displayed = nil, nil
  if detail then
    if self.detail_writer then
      buf.detach(self.detail_buf, self.detail_writer)
      self.detail_writer = nil
    end
    detail:destroy()
  end
end

function Review:_stop_wait()
  if self.timer then
    self.timer:close()
    self.timer = nil
  end
end

function Review:_reset()
  self:_stop_wait()
  self.armed = false
  if self.choice ~= "cancel" then
    self.changed_choice = true
    self.choice = "cancel"
  end
end

-- Lua buffer attachments cannot be removed individually until the next
-- edit. Use the modal's scoped autocmds for redraw and check the caller's
-- tick on observation too, before SafeState (or during headless use).
function Review:is_open()
  if not Confirm.is_open(self) then
    return false
  end
  if
    not vim.in_fast_event()
    and (self.armed or self.timer)
    and not self:_file_valid(self.presentation)
  then
    self:_reset()
    self.queue_check()
  end
  return true
end

local function in_editor(cfg, rect)
  if cfg.relative ~= "editor" or cfg.anchor ~= "NW" then
    return false
  end
  local edges = style.border_edges(cfg.border or "none")
  return cfg.col >= 0
    and cfg.col + cfg.width + edges.left + edges.right <= rect.width
    and cfg.row >= rect.row
    and cfg.row + cfg.height + edges.top + edges.bottom <= rect.row + rect.height
end

-- A valid handle and unchanged tick do not guarantee visible text. Compare
-- the inner text area with the outer bounds of higher floats. For equal
-- z-indices Neovim lists newly opened floats before the older ones.
local function unobstructed(id, cfg)
  local edges = style.border_edges(cfg.border or "none")
  local top, left = cfg.row + edges.top, cfg.col + edges.left
  local before = true
  for _, winid in ipairs(api.nvim_tabpage_list_wins(api.nvim_win_get_tabpage(id))) do
    if winid == id then
      before = false
    else
      local other = api.nvim_win_get_config(winid)
      if
        not other.hide
        and other.zindex
        and (other.zindex > cfg.zindex or (before and other.zindex == cfg.zindex))
      then
        local pos = api.nvim_win_get_position(winid)
        local border = style.border_edges(other.border or "none")
        if
          pos[1] < top + cfg.height
          and pos[1] + other.height + border.top + border.bottom > top
          and pos[2] < left + cfg.width
          and pos[2] + other.width + border.left + border.right > left
        then
          return false
        end
      end
    end
  end
  return true
end

-- Extmarks can change the presented words without changing changedtick.
-- Leave ordinary highlights and end-of-line annotations alone.
local function original_text(b, first, last)
  local marks = api.nvim_buf_get_extmarks(b, -1, { first - 1, 0 }, { last - 1, -1 }, {
    details = true,
    overlap = true,
  })
  for _, mark in ipairs(marks) do
    local d = mark[4]
    if d.conceal_lines or d.virt_lines or (d.virt_text and d.virt_text_pos ~= "eol") then
      return false
    end
  end
  return true
end

-- Do not change a borrowed window's view to make the review pass. A page
-- made entirely of closed folds shows only replacement text. Skip each
-- fold in one step, regardless of how large the underlying file is.
local function detail_readable(id)
  local info = fn.getwininfo(id)[1]
  if not info or info.height < 1 or info.width <= info.textoff or vim.wo[id].conceallevel > 0 then
    return false
  end
  return api.nvim_win_call(id, function()
    local view = fn.winsaveview()
    if view.leftcol ~= 0 or view.skipcol ~= 0 then
      return false
    end
    local line, last = fn.line("w0"), fn.line("w$")
    if not original_text(api.nvim_get_current_buf(), line, last) then
      return false
    end
    while line <= last do
      local finish = fn.foldclosedend(line)
      if finish == -1 then
        return true
      end
      line = finish + 1
    end
    return false
  end)
end

-- The two surfaces must belong to the same presentation. Moving through
-- the detail never changes that presentation or restarts its timer.
function Review:_readable()
  local p, detail = self.presentation, self.detail
  if
    not detail
    or not detail:is_open()
    or self.displayed ~= p
    or p.reason
    or p ~= self.requested_presentation
    or not self:_visible()
    or not self:_file_valid(p)
  then
    return false
  end
  local id = detail:winid()
  if
    not visible(id)
    or api.nvim_win_get_buf(id) ~= self.detail_buf
    or api.nvim_win_get_tabpage(id) ~= api.nvim_win_get_tabpage(self.winid)
    or api.nvim_buf_get_changedtick(self.detail_buf) ~= self.detail_tick
    or api.nvim_buf_get_changedtick(self.bufnr) ~= self.choice_tick
  then
    return false
  end
  local cfg = api.nvim_win_get_config(id)
  local choice = api.nvim_win_get_config(self.winid)
  local edges = style.border_edges(cfg.border or "none")
  local rect = style._editor_rect(api.nvim_win_get_tabpage(id))
  local info = fn.getwininfo(self.winid)[1]
  return rect.height ~= nil
    and in_editor(cfg, rect)
    and in_editor(choice, rect)
    and cfg.row + cfg.height + edges.top + edges.bottom <= choice.row
    and unobstructed(id, cfg)
    and unobstructed(self.winid, choice)
    and detail_readable(id)
    and info ~= nil
    and self.minimum_width <= info.width - info.textoff
    and api.nvim_win_text_height(self.winid, {}).all <= info.height
    and vim.wo[self.winid].conceallevel == 0
    and api.nvim_win_call(self.winid, function()
      local view, last = fn.winsaveview(), api.nvim_buf_line_count(self.bufnr)
      return view.topline == 1
        and view.skipcol == 0
        and view.leftcol == 0
        and original_text(self.bufnr, 1, last)
        and fn.foldclosed(last - 1) == -1
        and fn.foldclosed(last) == -1
    end)
    and p == self.requested_presentation
end

function Review:_wait(p)
  local function enable()
    if self.phase ~= "open" or self.cancel_requested or p ~= self.requested_presentation then
      return
    end
    if self:_readable() then
      self.armed = true
    else
      self.recheck.run()
    end
  end
  if self.delay == 0 then
    enable()
  else
    local timer = vim.uv.new_timer()
    if not timer then
      self:_disable("Approval timer unavailable. Refresh required.")
      return
    end
    self.timer = timer
    -- A busy host can leave libuv's cached loop time behind the draw.
    -- Only the elapsed monotonic time since this presentation can arm it.
    local deadline = vim.uv.hrtime() + self.delay * 1e6
    local wake
    local function start(ms)
      if not timer:start(ms, 0, wake) then
        self:_disable("Approval timer unavailable. Refresh required.")
      end
    end
    wake = vim.schedule_wrap(function()
      if self.timer ~= timer then
        return
      end
      local remaining = deadline - vim.uv.hrtime()
      if remaining > 0 then
        start(math.ceil(remaining / 1e6))
        return
      end
      self:_stop_wait()
      enable()
    end)
    vim.uv.update_time()
    start(self.delay)
  end
end

-- A borrowed file can contain many blank lines. Check in batches so the
-- usual nonempty first page needs no copy of the rest of the file.
local function nonblank_file(b)
  local count = api.nvim_buf_line_count(b)
  for first = 0, count - 1, 128 do
    for _, line in ipairs(api.nvim_buf_get_lines(b, first, math.min(first + 128, count), true)) do
      if nonblank(text.normalize(line)) then
        return true
      end
    end
  end
  return false
end

function Review:_draw(p)
  local content = require("devon.preview")._prepare(p.preview)
  assert(self:_file_valid(p), "File changed")
  if content.doc then
    assert(
      vim.iter(content.doc.lines):any(function(line)
        return nonblank(line.text)
      end),
      "Empty preview"
    )
  else
    assert(nonblank_file(content.bufnr), "Empty file")
  end
  local doc, column = document(p, "cancel")
  local config, padding = geometry(self.opts, p, doc)
  local area = style.popup_opts(config, self.opts.setup_opts)
  local rect = style._editor_rect(api.nvim_win_get_tabpage(self.winid))
  local edges = style.border_edges(area.border)
  local border_height = edges.top + edges.bottom
  local height = math.min(10, (rect.height or 0) - area.inner_height - 2 * border_height)
  self.minimum_width = padding
    + math.max(
      text.display_width(doc.lines[#doc.lines - 1].text),
      text.display_width(doc.lines[#doc.lines].text)
    )
  if height < 1 or area.inner_width < self.minimum_width or area.inner_height < #doc.lines then
    self.no_space = true
    return
  end
  local row = rect.row
    + math.floor((rect.height - height - area.inner_height - 2 * border_height) / 2)
  local detail = win.popup({
    role = content.bufnr and "code" or "confirm",
    bufnr = content.bufnr,
    attachment = content.bufnr and "borrowed_readonly" or "owned_display",
    client = self.client,
    enter = false,
    focusable = false,
    width = area.inner_width,
    height = height,
    border = area.border,
    row = row,
    owner_win = self.opts.owner_win,
    zindex_base = content.bufnr and area.zindex or config.zindex_base,
    setup_opts = config.setup_opts,
    help_key = false,
  })
  self.detail = detail
  local b = detail:bufnr()
  if content.doc then
    local writer = buf.attach(b, "owned_display", { ns = self.ns })
    self.detail_buf, self.detail_writer = b, writer
    if content.filetype then
      vim.bo[b].filetype = content.filetype
    end
    local _, committed =
      render._apply_internal(b, self.ns, content.doc, { highlights = self.opts.highlights }, writer)
    assert(committed, "Preview write failed")
  end
  if self.phase ~= "open" or self.requested_presentation ~= p then
    return
  end
  assert(self:_file_valid(p), "File changed")
  -- BufWinEnter can synchronously replace even an owned preview's contents.
  local tick = api.nvim_buf_get_changedtick(b)
  local id = assert(detail:open(), "Preview does not fit")
  assert(
    api.nvim_win_get_buf(id) == b
      and api.nvim_buf_get_changedtick(b) == tick
      and self:_file_valid(p),
    "Preview replaced"
  )
  api.nvim_win_call(id, function()
    fn.winrestview({ topline = 1, lnum = 1, col = 0, leftcol = 0 })
  end)
  if self.phase ~= "open" or self.requested_presentation ~= p then
    return
  end
  assert(detail_readable(id), "Unreadable preview")
  self.detail_buf, self.detail_tick = b, tick
  self.float:update({
    row = row + height + border_height,
    title = config.title,
    width = config.width,
    height = config.height,
  })
  self:_render(doc, padding)
  self:_focus_choice(#doc.lines, column + padding)
  assert(
    unobstructed(id, api.nvim_win_get_config(id))
      and unobstructed(self.winid, api.nvim_win_get_config(self.winid))
      and original_text(self.bufnr, 1, #doc.lines),
    "Obstructed preview"
  )
  self.padding, self.presentation, self.displayed = padding, p, p
end

function Review:_apply_update(p)
  if not self:is_open() or self.requested_presentation ~= p then
    return
  end
  local previous = self.presentation
  self:_reset()
  self:_drop_detail()
  if self.requested_presentation ~= p or not self:is_open() then
    return
  end
  self.no_space = false
  local ok = pcall(self._draw, self, p)
  if self.requested_presentation ~= p or not self:is_open() then
    return
  end
  if not ok or self.no_space or not self:_file_valid(p) then
    self:_drop_detail()
    if not self.no_space then
      -- Never publish wording or file metadata from a failed refresh. The
      -- token is spent and only a fresh request may replace this failure.
      if self.requested_presentation ~= p or not self:is_open() then
        return
      end
      p = vim.tbl_extend("force", rawequal(p.preview, previous.preview) and p or previous, {
        reason = p.reason or "Preview unavailable or file changed. Refresh required.",
      })
      self.requested_presentation = p
    end
    local disabled =
      vim.tbl_extend("force", p, { reason = p.reason or "Not enough space for preview" })
    local doc, col = document(disabled, "cancel")
    local config, padding = geometry(self.opts, disabled, doc)
    self.float:update({
      row = style.popup_opts(config, self.opts.setup_opts).config.row,
      title = config.title,
      width = config.width,
      height = config.height,
    })
    self:_render(doc, padding)
    self:_focus_choice(#doc.lines, col + padding)
    self.presentation, self.padding = p, padding
  elseif not p.reason and self:_authorized() and self:_readable() then
    self:_wait(p)
  elseif not p.reason and self.requested_presentation == p and self.phase == "open" then
    self:cancel()
  end
  if self.changed_choice and self:is_open() then
    self.changed_choice = nil
    self.events.emit("select", function()
      return self:is_open() and self.choice == "cancel"
    end, "cancel")
  end
end

function Review:_replace(p)
  self:_reset()
  self.requested_presentation = p
  self.updates.push(p)
end

function Review:_disable(reason)
  self.refresh_token = nil
  if self.phase == "finishing" then
    self.cancel_requested = true
    return
  end
  local p =
    vim.tbl_extend("force", self.requested_presentation, { reason = reason or "Review required" })
  self:_replace(p)
end

function Review:mark_stale(reason)
  if self.phase == "finishing" then
    self.cancel_requested = true
    return
  end
  if self.phase ~= "open" or self.cancel_requested then
    return
  end
  vim.validate("reason", reason, "string", true)
  refresh_serial = refresh_serial + 1
  local token = refresh_serial
  self.refresh_token = token
  self:_replace(
    vim.tbl_extend(
      "force",
      self.requested_presentation,
      { reason = reason or "Preview out of date" }
    )
  )
  if self.on_regenerate then
    self.regenerate.push(token)
  end
  return token
end

function Review:update(patch, token)
  if (self.phase ~= "open" and self.phase ~= "finishing") or self.cancel_requested then
    return
  end
  if token ~= nil then
    if self.phase ~= "open" or token ~= self.refresh_token then
      return
    end
    self.refresh_token = nil
    local previous = self.requested_presentation
    local ok, p = pcall(function()
      validate_presentation(patch, true, true)
      assert(patch.enabled == true and patch.on_regenerate == nil and patch.arm_delay_ms == nil)
      local next_p = wording(self, patch)
      next_p.review = validate_preview(patch.preview, self.review)
      next_p.preview = vim.deepcopy(patch.preview)
      next_p.reason = nil
      return next_p
    end)
    -- Even an optional field lookup can invoke a client metatable and
    -- synchronously invalidate this reply or start another refresh.
    if self.phase ~= "open" or self.cancel_requested or self.requested_presentation ~= previous then
      return
    end
    if ok then
      self:_replace(p)
    else
      local reason = type(patch) == "table" and rawget(patch, "reason")
      self:_disable(type(reason) == "string" and reason or "Refresh failed")
    end
    return
  end
  vim.validate("confirm update", patch, "table")
  if patch.preview ~= nil or patch.enabled == true then
    return
  end
  if patch.enabled == false then
    self:_disable(type(patch.reason) == "string" and patch.reason or "Disabled")
    return
  end
  validate_presentation(patch, true)
  local p = wording(self, patch)
  if not vim.deep_equal(p, self.requested_presentation) then
    if self.phase == "finishing" then
      self.cancel_requested = true
    else
      self:_replace(p)
    end
  end
end

function Confirm:mark_stale()
  return nil -- Ordinary confirmations have no preview to regenerate.
end

function Confirm:approved()
  return self.approval and vim.deepcopy(self.approval) or nil
end

function Review:_watch_review()
  self.recheck = guard._outside_textlock(function(resize)
    if not self:is_open() or self.drawing then
      return
    end
    local p = self.requested_presentation
    if not self:_file_valid(p) and not p.reason then
      self:_disable("File changed. Refresh required.")
    elseif resize then
      self:_replace(p)
    elseif self.displayed == p and not p.reason and not self:_readable() then
      self:_disable("Preview lost. Refresh required.")
    end
  end)
  self.regenerate = guard._ordered_updates(function(token)
    if self:is_open() and self.refresh_token == token then
      local ok = pcall(self.on_regenerate, self, token)
      if not ok and self.refresh_token == token then
        self:update({ enabled = false, reason = "Refresh failed" }, token)
      end
    end
  end)
  local check = guard.coalesce(function()
    self.recheck.run()
  end)
  self.queue_check = check.trigger
  self.unsubs[#self.unsubs + 1] = check.cancel
  api.nvim_create_autocmd(
    { "SafeState", "TextChanged", "TextChangedI", "BufUnload", "WinClosed" },
    {
      group = self.augroup,
      callback = function()
        if self.phase == "open" and not self.drawing then
          check.trigger()
        end
      end,
    }
  )
  api.nvim_create_autocmd("VimResized", {
    group = self.augroup,
    callback = function()
      if self.phase == "open" then
        self:_reset()
        self.recheck.run(true)
      end
    end,
  })
end

function Confirm:_bind_keys()
  local function map(keys, desc, action)
    for _, key in ipairs(keys) do
      vim.keymap.set("n", key, function()
        if api.nvim_get_current_win() == self.winid and self.phase == "open" then
          if not self:_visible() then
            self:cancel()
          elseif not self.cancel_requested then
            action()
          end
        end
      end, { buffer = self.bufnr, silent = true, desc = desc })
    end
  end
  map({ "h", "<Left>" }, "Select Cancel", function()
    self:_select("cancel")
  end)
  map({ "l", "<Right>" }, "Select Confirm", function()
    self:_select("confirm")
  end)
  map({ "<Tab>", "<S-Tab>" }, "Switch confirmation choice", function()
    self:_select(self.choice == "cancel" and "confirm" or "cancel")
  end)
  map({ "<CR>" }, "Accept confirmation choice", function()
    local accepted = self.choice == "confirm" and self.presentation or nil
    self:_finish(accepted)
  end)
  map({ "<Esc>", "q" }, "Cancel confirmation", function()
    self:cancel()
  end)
  if self.review then
    local function page(direction)
      return function()
        local detail = self.detail
        if detail and detail:is_open() then
          detail:scroll(
            direction * math.max(1, math.floor(api.nvim_win_get_height(detail:winid()) / 2))
          )
        end
      end
    end
    map({ "<C-d>" }, "Scroll preview down", page(1))
    map({ "<C-u>" }, "Scroll preview up", page(-1))
  end
end

function Confirm:_watch()
  -- Native hide leaves the handle valid and may leave keyboard focus on it.
  api.nvim_create_autocmd("SafeState", {
    group = self.augroup,
    callback = function()
      if self.phase == "open" and not self:is_open() then
        return true
      end
    end,
  })
  api.nvim_create_autocmd("BufWinLeave", {
    group = self.augroup,
    buffer = self.bufnr,
    callback = function()
      if self.phase ~= "open" then
        return
      end
      vim.schedule(function()
        if self.phase == "open" and not self:_owns_buffer() then
          self:cancel()
        end
      end)
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = self.augroup,
    pattern = tostring(self.opts.owner_win),
    once = true,
    callback = function()
      self:_lose_ui()
    end,
  })
end

---@param opts DevonConfirmOpts
---@param done fun(confirmed: boolean)
---@return DevonConfirmHandle
function M.open(opts, done)
  assert(not vim.in_fast_event(), "confirm.open requires the main loop")
  local review = type(opts) == "table" and opts.preview ~= nil
  local win_opts = validate(opts, done, review)
  local target = review and prepare_review(opts)
  win_opts.win_opts = { wrap = true, scrolloff = 0 }
  if review then
    win_opts.win_opts.conceallevel = 0
  end
  local events = guard._modal_events({ "select", "confirm", "cancel", "close" }, done)
  local self = setmetatable({
    phase = "opening",
    origin = {
      winid = api.nvim_get_current_win(),
      tabpage = api.nvim_get_current_tabpage(),
      bufnr = api.nvim_get_current_buf(),
      insert = fn.mode() == "i",
    },
    token = opts.cancel_on,
    binding = opts.bind and vim.tbl_extend("force", {}, opts.bind),
    choice = "cancel",
    presentation = {
      title = vim.deepcopy(opts.title),
      message = vim.deepcopy(opts.message),
      cancel_label = text.normalize(opts.cancel_label or "Cancel"),
      confirm_label = text.normalize(opts.confirm_label or "Confirm"),
    },
    opts = win_opts,
    events = events,
    on = events.on,
    unsubs = {},
  }, review and Review or Confirm)
  if review then
    self.review, self.client = target, opts.client
    self.presentation.preview = vim.deepcopy(opts.preview)
    self.presentation.review = target
    if opts.enabled == false then
      self.presentation.reason = opts.reason or "Disabled"
    end
    self.delay, self.on_regenerate = opts.arm_delay_ms or 0, opts.on_regenerate
  end
  self.requested_presentation = self.presentation
  self.updates = guard._ordered_updates(function(presentation)
    self.drawing = true
    local ok, err = pcall(self._apply_update, self, presentation)
    self.drawing = nil
    if not ok then
      error(err, 0)
    end
  end)
  self.finish_delivery = guard._outside_textlock(function(accepted)
    self:_settle(accepted)
  end)
  local ok, err = pcall(function()
    self.registry = guard._register_modal(opts.client, self)
    self:_observe()
    if not self:_authorized() then
      self:cancel()
      return
    end
    local doc, column = document(self.presentation, self.choice)
    local config, padding = geometry(win_opts, self.presentation, doc)
    self.padding = padding
    self.bufnr =
      buf.create_scratch({ role = "confirm", attachment = "owned_display", client = opts.client })
    self.ns = api.nvim_create_namespace("devon.confirm")
    buf.attach(self.bufnr, "owned_display", { ns = self.ns })
    self:_render(doc, padding)
    config.bufnr = self.bufnr
    config.attachment = "owned_display"
    config.on_close = function(focused)
      self.native_focus = focused
      self:_finish(nil, true)
    end
    self.float = win.popup(config)
    self.winid = assert(self.float:open(), "the confirmation does not fit")
    assert(self:_owns_buffer(), "confirmation buffer was replaced while opening")
    self.float:_watch_modal_close(self.bufnr, function()
      self:cancel()
    end)
    if api.nvim_get_current_win() == self.winid then
      vim.cmd.stopinsert()
    end
    self:_focus_choice(#doc.lines, column + padding)
    self:_watch()
    self:_bind_keys()
    if review then
      self:_watch_review()
    end
    if not self:_authorized() or not self:_visible() then
      self:cancel()
    elseif review and not self.failure and not self.cancel_requested then
      -- Include the first two-surface draw in construction rollback.
      self.phase = "open"
      self.updates.push(self.presentation)
    end
  end)
  if self.phase == "closed" then
    if not ok then
      error(err, 0)
    end
    return self
  end
  if not ok or self.failure then
    self:_unregister()
    self:_dispose_ui()
    self:_unsubscribe()
    if not ok then
      error(err, 0)
    end
    error(self.failure.err, 0)
  end
  self.phase = "open"
  if self.cancel_requested then
    self:_finish()
  end
  return self
end

return M
