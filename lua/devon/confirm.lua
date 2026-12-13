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
local external_bindings, external_serial = {}, 0

local reserved = { "preview", "on_regenerate", "arm_delay_ms", "enabled", "reason" }

local function validate_presentation(opts, optional_title)
  for _, key in ipairs(reserved) do
    assert(rawget(opts, key) == nil, "confirm." .. key .. " requires v0.2.0")
  end
  style._validate_fragments("title", opts.title, optional_title)
  style._validate_fragments("message", opts.message, true)
  vim.validate("cancel_label", opts.cancel_label, "string", true)
  vim.validate("confirm_label", opts.confirm_label, "string", true)
end

local function validate(opts, done)
  vim.validate("confirm options", opts, "table")
  vim.validate("done", done, "function")
  validate_presentation(opts, false)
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
    invalidate_external(binding, through, ok and present == true)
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
  end
end

function Confirm:_render(doc, padding)
  render.apply(self.bufnr, self.ns, doc, { padding = padding, highlights = self.opts.highlights })
end

function Confirm:_select(choice)
  local presentation = self.presentation
  if self.choice == choice or presentation ~= self.requested_presentation or not self:is_open() then
    return
  end
  local doc, column = document(presentation, choice)
  self:_render(doc, self.padding)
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

function Confirm:update(patch)
  vim.validate("confirm update", patch, "table")
  validate_presentation(patch, true)
  if (self.phase ~= "open" and self.phase ~= "finishing") or self.cancel_requested then
    return
  end
  local presentation = vim.tbl_extend("force", self.requested_presentation, {
    title = vim.deepcopy(patch.title),
    message = vim.deepcopy(patch.message),
    cancel_label = patch.cancel_label and text.normalize(patch.cancel_label),
    confirm_label = patch.confirm_label and text.normalize(patch.confirm_label),
  })
  -- Publish the requested wording before its draw can be overtaken by Enter.
  if not vim.deep_equal(self.requested_presentation, presentation) then
    self.requested_presentation = presentation
  end
  self.updates.push(self.requested_presentation)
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
  local win_opts = validate(opts, done)
  win_opts.win_opts = { wrap = true, scrolloff = 0 }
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
  }, Confirm)
  self.requested_presentation = self.presentation
  self.updates = guard._ordered_updates(function(presentation)
    self:_apply_update(presentation)
  end)
  self.finish_delivery = guard._outside_textlock(function(accepted)
    self:_settle(accepted)
  end)
  local ok, err = pcall(function()
    self.registry = guard.register_instance({
      client = opts.client,
      owned_scratch = true,
      destroy = function()
        self:cancel()
        return self.phase == "closed"
      end,
    })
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
    if not self:_authorized() or not self:_visible() then
      self:cancel()
    end
  end)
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
