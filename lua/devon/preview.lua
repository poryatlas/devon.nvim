local api = vim.api
local buf = require("devon.buf")
local guard = require("devon.guard")
local render = require("devon.render")
local text = require("devon.text")
local M = {}
local Controller = {}
Controller.__index = Controller

-- Shared preflight for follow and confirm. Never silently move an existing span.
function M._prepare(spec)
  assert(type(spec) == "table", "preview must be a table")
  local count = 0
  for _, k in ipairs({ "lines", "doc", "bufnr" }) do
    if spec[k] ~= nil then
      count = count + 1
    end
  end
  assert(count == 1, "preview requires exactly one content source")
  if spec.bufnr ~= nil then
    local b = spec.bufnr
    assert(
      type(b) == "number"
        and b > 0
        and b % 1 == 0
        and api.nvim_buf_is_loaded(b)
        and vim.bo[b].buftype == ""
        and spec.filetype == nil,
      "expected a loaded file buffer"
    )
    return { bufnr = b }
  end
  vim.validate("preview filetype", spec.filetype, "string", true)
  assert(not spec.filetype or not spec.filetype:find("[^%w_.-]"), "invalid preview filetype")
  local doc = { lines = {} }
  if spec.lines ~= nil then
    assert(vim.islist(spec.lines), "preview lines must be a list")
    for i, line in ipairs(spec.lines) do
      doc.lines[i] = { text = text.normalize(line) }
    end
  else
    assert(type(spec.doc) == "table" and vim.islist(spec.doc.lines), "invalid preview doc")
    doc = vim.deepcopy(spec.doc)
    for _, line in ipairs(doc.lines) do
      local clean = text.normalize(line.text)
      for _, span in ipairs(line.spans or {}) do
        assert(clean == line.text and span[1] < span[2], "invalid preview span")
      end
      line.text = clean
    end
  end
  render._validate_doc(doc)
  return { doc = doc, filetype = spec.filetype }
end

local function same(a, b)
  return a and b and a.binding == b.binding and a.id == b.id and a.selection == b.selection
end

local function snapshot(self, prior)
  local s = self.source.snapshot(nil, prior)
  if not s or s.winid then
    return s
  end
  -- Only the target's own layout can vouch for a collapsed source pane.
  for _, pane in pairs(self.target._layout.panes) do
    if pane.selection_binding and pane.selection_binding == s.binding then
      return s
    end
  end
end

local function visible(ctx)
  return ctx
    and ctx.winid
    and api.nvim_win_is_valid(ctx.winid)
    and api.nvim_win_get_tabpage(ctx.winid) == api.nvim_get_current_tabpage()
    and not api.nvim_win_get_config(ctx.winid).hide
end

local function live(self)
  local ctx = self.ctx
  return not self.destroyed
    and ctx
    and ctx.winid
    and self.target._pane.widget == self
    and self.target:winid() == ctx.winid
    and self.target:bufnr() == ctx.bufnr
    and self.ctx == ctx
    and visible(ctx)
    and api.nvim_win_get_buf(ctx.winid) == ctx.bufnr
    and (
      ctx.bufnr == self.borrowed
      or (self.writer and (buf.record(ctx.bufnr) or {}).writer_token == self.writer)
    )
end

function Controller:_detach_keys()
  if self.keys then
    self.keys.detach()
    self.keys = nil
  end
end

function Controller:_keys(s)
  if self.keys and s and self.keywin == s.winid and self.keybuf == s.bufnr then
    return
  end
  self:_detach_keys()
  if self.scroll_keys and s and s.winid then
    assert(s.winid ~= self.target:winid(), "preview cannot follow its own window")
    local function page(direction)
      return function()
        if live(self) then
          self:scroll(
            direction * math.max(1, math.floor(api.nvim_win_get_height(self.ctx.winid) / 2))
          )
        end
      end
    end
    if self.keybuf ~= s.bufnr then
      self.mapping_state = {}
    end
    self.keys = require("devon.actions").attach(s.bufnr, {
      { key = "<C-d>", desc = "Scroll preview down", run = page(1) },
      { key = "<C-u>", desc = "Scroll preview up", run = page(-1) },
    }, { winid = s.winid, help_key = false, _mapping_state = self.mapping_state })
    self.keywin, self.keybuf = s.winid, s.bufnr
  end
end

function Controller:scroll(delta)
  if live(self) and self.showing then
    self.target:scroll(delta)
  end
end

function Controller:_watch_file(b)
  if self.loan_watch then
    pcall(api.nvim_del_autocmd, self.loan_watch)
    self.loan_watch = nil
  end
  if not b then
    return
  end
  -- A native :bdelete can close the window before BufUnload. Restore the
  -- hidden pane's home so a later open never tries to display a dead file.
  local id
  id = api.nvim_create_autocmd({ "BufUnload", "BufWipeout" }, {
    buffer = b,
    callback = function()
      vim.schedule(function()
        if
          self.loan_watch ~= id
          or self.borrowed ~= b
          or self.destroyed
          or api.nvim_buf_is_loaded(b)
        then
          return
        end
        self:_invalidate()
        if self.target._pane.widget == self and self.target:bufnr() == b then
          assert(self:_swap(nil), "preview return blocked")
          self.showing = false
        end
      end)
    end,
  })
  self.loan_watch = id
end

function Controller:_swap(b)
  local target = b or self.home
  if self.target:bufnr() == target then
    return true
  end
  local old = self.borrowed
  self.switching = true
  self.borrowed = b
  local ok, result = pcall(
    self.target.set_buf,
    self.target,
    target,
    { attachment = b and "borrowed_readonly" or self.mode }
  )
  self.switching = nil
  if self.read_after_swap and not self.destroyed then
    self.read_after_swap = nil
    self.queued.trigger()
  end
  -- The native swap and attach may already have succeeded when the host's
  -- rebind hook throws. Keep the actual loan recoverable in that case.
  local swapped = self.target:bufnr() == target and self.target._pane.widget == self
  if swapped then
    self:_watch_file(b)
    if b then
      self.showing = true
    end
  else
    self.borrowed = old
  end
  if not ok then
    error(result, 0)
  end
  return swapped and result
end

function Controller:_remember()
  if self.showing and live(self) then
    self.top = api.nvim_win_call(self.ctx.winid, vim.fn.winsaveview).topline
  end
end

function Controller:_paint(spec, current)
  if not live(self) then
    return
  end
  self:_remember()
  if not self:_swap(spec.bufnr) then
    assert(self.displaced or not self.borrowed, "preview return blocked")
    return false
  end
  if not live(self) then
    return
  end
  -- A model change can run inside a buffer or filetype autocmd. Keep the
  -- output eligible for withdrawal until the complete write is verified.
  self.showing = true
  if not current() then
    return
  end
  local ctx = self.ctx
  if spec.doc then
    if
      ctx.attachment == "owned_display" and vim.bo[ctx.bufnr].filetype ~= (spec.filetype or "")
    then
      vim.bo[ctx.bufnr].filetype = spec.filetype or ""
    end
    if not live(self) or self.ctx ~= ctx or not current() then
      return
    end
    local _, ok = render._apply_internal(ctx.bufnr, self.ns, spec.doc, nil, self.writer)
    if not ok then
      return false
    end
    if not live(self) or self.ctx ~= ctx or not current() then
      return
    end
    if #spec.doc.lines == 0 then
      self.showing = false
      return
    end
  end
  local first = self.top or 1
  local count = api.nvim_buf_line_count(ctx.bufnr)
  if first > count then
    first = math.max(1, count - api.nvim_win_get_height(ctx.winid) + 1)
  end
  api.nvim_win_call(ctx.winid, function()
    vim.fn.winrestview({ topline = first, lnum = first, col = 0 })
  end)
end

function Controller:_clear()
  if self.showing and live(self) then
    local token = self.guard.default_token
    self:_paint({ doc = { lines = {} } }, function()
      return self.guard:is_current(token)
    end)
  end
end

function Controller:_stop_timer()
  if self.timer then
    self.timer:close()
    self.timer = nil
  end
end

function Controller:_read()
  if self.destroyed then
    return
  end
  if self.switching then
    -- A nested renderer could otherwise borrow a second file while the
    -- original loan is still being reconciled with the layout.
    self.read_after_swap = true
    self.guard:cancel()
    return
  end
  if self.displaced or self.target._pane.widget ~= self then
    self:destroy()
    return
  end
  -- Returning a file can invoke on_pane_rebind and select another row.
  -- Reserve the request before touching the display so a nested read wins.
  local token = self.guard:next()
  local prior = self.last
  local s = snapshot(self, prior)
  if not self.guard:is_current(token) then
    return
  end
  self:_keys(live(self) and s or nil)
  if not s then
    self:_clear()
    return
  end
  if not same(prior, s) then
    self.due = nil
    self:_stop_timer()
    self:_clear()
    if not self.guard:is_current(token) then
      return
    end
    self.top = nil
  end
  self.last = s
  if not live(self) then
    self:_stop_timer()
    return
  end
  self.hidden_tick = not s.winid and api.nvim_buf_get_changedtick(s.bufnr) or nil
  if self.delay > 0 and not self.due then
    self:_clear()
    if self.guard:is_current(token) and not self.timer then
      local timer = assert(vim.uv.new_timer())
      self.timer = timer
      vim.uv.update_time()
      timer:start(
        self.delay,
        0,
        vim.schedule_wrap(function()
          if self.timer ~= timer then
            return
          end
          self:_stop_timer()
          self.due = true
          self.refresh.run()
        end)
      )
    end
    return
  end
  self.due = nil
  local function current()
    if self.destroyed or not self.guard:is_current(token) then
      return false
    end
    local now = snapshot(self, s)
    return self.guard:is_current(token)
      and same(s, now)
      and now.generation == s.generation
      and now.content == s.content
      and now.bufnr == s.bufnr
      and now.winid == s.winid
  end
  local completed = false
  local function done(value)
    if completed then
      return
    end
    completed = true
    -- The producer can reuse its reply as soon as done returns. Snapshot
    -- deferred values before yielding, leaving validation to the main loop.
    if self.guard:is_current(token) and (vim.in_fast_event() or guard._textlocked()) then
      local copied, frozen = pcall(vim.deepcopy, value)
      value = copied and frozen or nil
    end
    if self.guard:is_current(token) then
      self.delivery.run({ spec = value, current = current })
    end
  end
  local ok, result = pcall(
    self.render,
    s.id,
    { item = s.item, winid = s.winid, bufnr = s.bufnr, token = token },
    done
  )
  if not ok then
    done(nil)
  elseif result ~= nil then
    done(result)
  end
  if not completed and current() then
    self:_clear()
  end
end

function Controller:_invalidate()
  self.hidden_tick = nil
  self.guard:cancel()
  self.delivery.cancel()
  self.queued.trigger()
end

function Controller:attach(ctx)
  if self.destroyed and not self.switching then
    return
  end
  if ctx.bufnr ~= self.home and ctx.bufnr ~= self.borrowed then
    self.displaced = true
    self:_invalidate()
    return
  end
  if self.displaced then
    return
  end
  self.ctx = ctx
  self.visible = visible(ctx)
  if ctx.bufnr == self.home then
    self.writer = buf.attach(ctx.bufnr, self.mode, { ns = self.ns, _widget = self })
  end
  if not self.switching then
    self:_invalidate()
  end
end

function Controller:detach(ctx)
  if ctx ~= self.ctx then
    return
  end
  if self.writer then
    buf.detach(ctx.bufnr, self.writer)
    self.writer = nil
  end
  self.ctx = nil
  if not self.switching then
    self:_invalidate()
  end
end

function Controller:destroy()
  if self.closed then
    return
  end
  self.destroyed = true
  self.guard:cancel()
  self:_stop_timer()
  self.queued.cancel()
  self.delivery.cancel()
  self.refresh.cancel()
  if self.visibility_watch then
    pcall(api.nvim_del_autocmd, self.visibility_watch)
    self.visibility_watch = nil
  end
  if self.unsubscribe then
    self.unsubscribe()
    self.unsubscribe = nil
  end
  self:_detach_keys()
  local pane = self.target
  local layout = pane._layout
  if not layout.destroying and layout.state ~= "destroyed" and pane._pane.widget == self then
    if self.borrowed and pane:bufnr() == self.borrowed then
      assert(self:_swap(nil), "preview return blocked")
    end
    if
      self.writer
      and self.ctx
      and self.ctx.bufnr == self.home
      and (buf.record(self.home) or {}).writer_token == self.writer
    then
      render._apply_internal(self.home, self.ns, { lines = {} }, nil, self.writer)
    end
    pane:mount(nil)
  end
  self:_watch_file(nil)
  guard.unregister_instance(self.registry)
  self.closed = true
end

---@param source DevonObservedSource
---@param target DevonPane
---@param render_fn DevonPreviewRenderer
---@param opts? DevonFollowOpts
---@return DevonPreviewController
function M.follow(source, target, render_fn, opts)
  assert(not vim.in_fast_event(), "follow must be constructed on the main loop")
  vim.validate("preview options", opts, "table", true)
  opts = opts or {}
  vim.validate("preview renderer", render_fn, "function")
  vim.validate("scroll_keys", opts.scroll_keys, "boolean", true)
  local delay = opts.debounce_ms == nil and 0 or opts.debounce_ms
  assert(type(delay) == "number" and delay >= 0 and delay % 1 == 0, "invalid preview delay")
  assert(
    type(source.snapshot) == "function" and type(source.observe) == "function",
    "selection observation required"
  )
  local initial = source.snapshot()
  assert(
    not initial or not initial.winid or initial.winid ~= target:winid(),
    "preview cannot follow its own window"
  )
  local home = target:bufnr()
  local mode = target._pane.attachment
  assert(
    target._layout.state ~= "destroyed"
      and target._pane.opts.role ~= "code"
      and not target._pane.widget
      and not target._pane.lease
      and (mode == "owned_display" or mode == "lent_display")
      and not (buf.record(home) or {}).writer_token,
    "preview requires an unused display"
  )
  local self = setmetatable({
    source = source,
    target = target,
    render = render_fn,
    home = home,
    mode = mode,
    guard = guard.new(),
    ns = api.nvim_create_namespace(""),
    delay = delay,
    scroll_keys = opts.scroll_keys ~= false,
  }, Controller)
  self.refresh = guard._outside_textlock(function()
    self:_read()
  end)
  self.delivery = guard._outside_textlock(function(reply)
    if not reply.current() or not live(self) then
      return
    end
    local ok, spec = pcall(M._prepare, reply.spec)
    if not reply.current() or not live(self) then
      return
    end
    if not ok or (spec.filetype and self.mode ~= "owned_display") then
      self:_clear()
      return
    end
    local painted, result = pcall(self._paint, self, spec, reply.current)
    if (not painted or result == false) and reply.current() then
      self:_clear()
    end
    if not painted then
      error(result, 0)
    end
  end)
  self.queued = guard.coalesce(function()
    self.refresh.run()
  end)
  local ok, err = pcall(function()
    -- Check the complete mapping batch before claiming the target writer.
    if target:winid() then
      self:_keys(initial)
    end
    local mounted = false
    local unsubscribe = source.observe(function(event)
      if event == "destroy" then
        guard.schedule(function()
          self:destroy()
        end)
      elseif not mounted then
        -- The first read after mount samples all synchronous source changes.
        return
      elseif event == "invalidate" then
        self:_invalidate()
      elseif event == "read" then
        self.queued.cancel()
        self.refresh.run()
      end
    end)
    if self.destroyed then
      unsubscribe()
      return
    end
    self.unsubscribe = unsubscribe
    target:mount(self)
    mounted = true
    if self.destroyed then
      return
    end
    -- A host can hide a float or edit a collapsed source without any model
    -- event. Compare the native tick before asking for another snapshot.
    self.visibility_watch = api.nvim_create_autocmd({ "TabEnter", "SafeState" }, {
      callback = function()
        local shown = visible(self.ctx)
        if self.destroyed or not self.ctx then
          return
        end
        if shown ~= self.visible then
          self.visible = shown
          self:_invalidate()
        elseif self.hidden_tick then
          local b = self.last.bufnr
          if
            not api.nvim_buf_is_loaded(b) or api.nvim_buf_get_changedtick(b) ~= self.hidden_tick
          then
            self:_invalidate()
          end
        end
      end,
    })
    self.queued.cancel()
    self.refresh.run()
    if self.destroyed then
      return
    end
    self.registry = guard.register_instance({
      client = target._layout.client,
      owned_scratch = mode == "owned_display",
      destroy = function()
        self:destroy()
      end,
    })
  end)
  if not ok then
    pcall(self.destroy, self)
    error(err, 0)
  end
  return self
end

return M
