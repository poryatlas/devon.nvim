local buf = require("devon.buf")
local chrome = require("devon.chrome")
local guard = require("devon.guard")
local style = require("devon.style")
local text = require("devon.text")
local theme = require("devon.theme")
local win = require("devon.win")

local api, fn = vim.api, vim.fn
local M = {}
local Prompt = {}
Prompt.__index = Prompt

local function visible(winid)
  return api.nvim_win_is_valid(winid) and not api.nvim_win_get_config(winid).hide
end

function Prompt:_active()
  return self.phase == "open" or self.phase == "commit_requested"
end

-- A hidden window cannot submit, but it may still own Insert mode.
function Prompt:_has_input()
  return api.nvim_get_current_win() == self.winid and api.nvim_get_current_buf() == self.bufnr
end

function Prompt:_owns_buffer()
  return self.winid ~= nil
    and visible(self.winid)
    and api.nvim_win_get_buf(self.winid) == self.bufnr
    and (not self.lease or self.lease:is_current())
end

function Prompt:is_open()
  if self.cancel_requested or not self:_active() then
    return false
  end
  if
    vim.in_fast_event() or (self:_owns_buffer() and (not self.owner_win or visible(self.owner_win)))
  then
    return true
  end
  self.cancel_requested = true
  vim.schedule(function()
    self:_finish(nil)
  end)
  return false
end

function Prompt:_read()
  return table.concat(api.nvim_buf_get_lines(self.bufnr, 0, -1, true), self.join_newlines)
end

function Prompt:_render_prefix(icons, width)
  icons = icons or theme._measure_icons(self.icon_spec)
  width = math.max(1, width or buf._text_width(self.winid))
  local padding = math.min(self.padding, math.floor((width - 1) / 2))
  local prefix = string.rep(" ", padding) .. (self.prefix or icons.prompt)
  local fitted = text.fit({ prefix }, width - 1, { icons = icons })
  self.prefix_mark = api.nvim_buf_set_extmark(self.bufnr, self.ns, 0, 0, {
    id = self.prefix_mark,
    virt_text = { { text.compile(fitted).text, self.prefix_hl } },
    virt_text_pos = "inline",
    right_gravity = false,
  })
end

function Prompt:_set_title(title)
  if self.lease then
    local surface = self.lease.window
    local next_title = type(title) == "string" and { title } or vim.deepcopy(title)
    -- An unchanged slot keeps its identity, including the lease's restore token.
    if vim.deep_equal(surface.chrome_slots.left, next_title) then
      return
    end
    if not rawequal(surface.chrome_slots.left, self.lease.title_override) then
      self.lease.prior_title = surface.chrome_slots.left
    end
    self.lease.title_override = next_title
    chrome._update_slot(surface, "left", next_title)
  else
    self.float:update({ title = title })
  end
end

function Prompt:_restore_title()
  local lease = self.lease
  if lease.title_override and rawequal(lease.window.chrome_slots.left, lease.title_override) then
    chrome._update_slot(lease.window, "left", lease.prior_title)
  end
end

function Prompt:_apply_update(patch)
  if not self:is_open() then
    return
  end
  if patch.title ~= nil then
    self:_set_title(patch.title)
  end
  if patch.prompt ~= nil and self:is_open() then
    self.prefix = text.normalize(patch.prompt)
    self:_render_prefix()
  end
end

function Prompt:update(patch)
  vim.validate("prompt update", patch, "table")
  style._validate_fragments("title", patch.title, true)
  vim.validate("prompt", patch.prompt, "string", true)
  self.updates.push({ title = vim.deepcopy(patch.title), prompt = patch.prompt })
end

function Prompt:_stop_work()
  if self.stop_reflow then
    self.stop_reflow()
    self.stop_reflow = nil
  end
  theme._set_active_icons(self, nil)
  self.updates.cancel()
  self.change_delivery.cancel()
  self.finish_delivery.cancel()
  if self.commit_observer then
    self.commit_observer()
    self.commit_observer = nil
  end
  if self.enter_observer then
    self.enter_observer()
    self.enter_observer = nil
  end
  self:_stop_terminal_insert()
  if self.exit_observer then
    vim.on_key(nil, self.exit_observer)
    self.exit_observer = nil
  end
  if self.exit_wake then
    self.exit_wake()
    self.exit_wake = nil
  end
  if self.augroup then
    pcall(api.nvim_del_augroup_by_id, self.augroup)
    self.augroup = nil
  end
  if self.changes then
    self.changes.cancel()
  end
  if self.timer then
    self.timer:stop()
    self.timer:close()
    self.timer = nil
  end
end

function Prompt:_stop_terminal_insert()
  if self.terminal_observer then
    self.terminal_observer()
    self.terminal_observer = nil
  end
  if self.terminal_insert_autocmds then
    for _, id in ipairs(self.terminal_insert_autocmds) do
      pcall(api.nvim_del_autocmd, id)
    end
    self.terminal_insert_autocmds = nil
  end
end

-- Leaving :terminal mode unwinds terminal_enter() after open() returns,
-- clearing an earlier :startinsert! and returning to Normal mode.
function Prompt:_start_insert_after_terminal()
  local armed = true
  local function disarm()
    if not armed then
      return
    end
    armed = false
    self:_stop_terminal_insert()
  end
  local function try_enter()
    if not armed then
      return
    end
    if
      self.phase ~= "open"
      or self.cancel_requested
      or not self:_has_input()
      or not self:_owns_buffer()
      or (self.owner_win and not visible(self.owner_win))
    then
      disarm()
      return
    end
    local mode = fn.mode()
    if mode:sub(1, 1) == "t" then
      return
    end
    disarm()
    if mode ~= "n" then
      return
    end
    vim.cmd.startinsert({ bang = true })
    api.nvim_feedkeys(vim.keycode("<Cmd><CR>"), "ni", false)
  end

  self.terminal_insert_autocmds = {
    api.nvim_create_autocmd("InsertEnter", {
      group = self.augroup,
      buffer = self.bufnr,
      once = true,
      callback = disarm,
    }),
    api.nvim_create_autocmd({ "TermLeave", "ModeChanged", "SafeState" }, {
      group = self.augroup,
      callback = try_enter,
    }),
  }
  self.terminal_observer = guard._after_unwind(try_enter, function()
    return api.nvim_get_mode().mode:sub(1, 1) ~= "t"
  end)
  try_enter()
end

function Prompt:_unregister()
  self.phase = "closed"
  guard.unregister_instance(self.registry)
  self.registry = nil
end

function Prompt:_restore_origin(owned_focus, restored)
  local origin = self.origin
  local focused_pane_closed = self.lease
    and not api.nvim_win_is_valid(self.winid)
    and win._can_restore_after_close(self.pane_close_focus)
  if not owned_focus and not focused_pane_closed then
    return
  end
  if
    self.lease
    and ((restored and api.nvim_get_current_win() == self.winid) or focused_pane_closed)
  then
    win._restore_focus(origin, self.winid)
  end
  if
    origin.insert
    and api.nvim_get_current_tabpage() == origin.tabpage
    and api.nvim_get_current_win() == origin.winid
    and api.nvim_get_current_buf() == origin.bufnr
    and visible(origin.winid)
  then
    vim.cmd.startinsert()
  end
end

function Prompt:_settle()
  if self.phase ~= "finishing" then
    return
  end
  if self.lease and self.lease.released and not self.lease.disposed then
    -- The layout still owns scratch cleanup after WinClosed and will deliver on_lost.
    return
  end
  self.stopping_insert = false
  if self.float and not self.float:is_open() and not self.native_closed then
    -- The window's native close callback runs after its focus restoration.
    self.float:_reconcile_modal_close()
    return
  end
  self.phase = "settling"
  local owns_buffer = self:_owns_buffer()
  local focused = self:_has_input()
  local value = self.pending_value
  self.pending_value, self.last_change = nil, nil
  if
    self.cancel_requested
    or not owns_buffer
    or (self.owner_win and not visible(self.owner_win))
  then
    value = nil
  end
  self:_stop_work()
  if api.nvim_buf_is_valid(self.bufnr) then
    buf.set_editable_locked(self.bufnr, true)
  end

  local restored, release_error = false, nil
  if self.lease then
    self:_restore_title()
    local ok, released = pcall(self.lease.release, self.lease)
    restored = ok and released == true and not self.lease_lost
    if not restored then
      value = nil
    end
    if not ok then
      release_error = { err = released }
    end
  else
    self.float:destroy()
    buf.destroy(self.bufnr)
  end

  local returned_hidden_pane = self.lease
    and self.lease.hidden_at_release
    and api.nvim_get_current_buf() == self.lease.orig_bufnr
  self:_restore_origin(focused or self.native_focus, restored or returned_hidden_pane)
  -- Release and focus callbacks can close the owner or revoke the whole client.
  if self.cancel_requested or (value ~= nil and self.owner_win and not visible(self.owner_win)) then
    value = nil
  end
  self.lease, self.float = nil, nil
  self:_unregister()
  self.events.finish(value == nil and "cancel" or "submit", value)
  if release_error then
    error(release_error.err, 0)
  end
end

function Prompt:_finish(value, external)
  if self.phase == "settling" or self.phase == "closed" then
    return
  end
  if external then
    self.native_closed = true
    self.cancel_requested = true
  end
  self.finish_delivery.run(value)
end

local function ignored(event)
  local events = "," .. vim.o.eventignore:lower() .. ","
  return events:find(",all,", 1, true) or events:find("," .. event .. ",", 1, true)
end

-- Even ModeChanged can describe :normal inside a nested InsertLeavePre.
-- Never hand the host back to a callback still editing this draft.
local function left_insert()
  return fn.state("x") == "" and fn.mode():sub(1, 1) ~= "i"
end

function Prompt:_begin_finish(value)
  local external = self.native_closed
  if not external and self.float and not self.float:is_open() then
    self.float:_reconcile_modal_close()
    return
  end
  if self.phase == "finishing" then
    if not self.stopping_insert or left_insert() then
      self:_settle()
    end
    return
  end
  if not self:_active() then
    return
  end
  local leaving_prompt = self:_has_input()
  -- InsertEnter runs in Normal mode. Closing the window in that callback
  -- lets Insert mode start in the restored host buffer instead. A nested
  -- wait can run the scheduled check before the autocmd has returned.
  if
    leaving_prompt
    and self.cancel_requested
    and fn.mode() == "n"
    and vim.v.insertmode == "i"
    and fn.state("x") ~= ""
  then
    if not self.awaiting_insert then
      self.awaiting_insert = true
      local function resume()
        if not self:_active() then
          return
        end
        if fn.state("x") == "" then
          self:_finish(nil)
        elseif not self.enter_observer then
          -- InsertEnter can mask both events after cancellation and
          -- consume the scheduled check inside a nested wait.
          self.enter_observer = guard._after_unwind(resume)
        end
      end
      api.nvim_create_autocmd({ "ModeChanged", "SafeState" }, {
        group = self.augroup,
        once = true,
        callback = vim.schedule_wrap(resume),
      })
      vim.schedule(resume)
    end
    return
  end
  self.phase = "finishing"
  self.pending_value = value
  local current = api.nvim_get_current_win()
  local leaving_closed_prompt = external
    and self.native_focus
    and current == self.origin.winid
    and not self.origin.insert
  if (leaving_prompt or leaving_closed_prompt) and fn.mode() == "i" then
    -- stopinsert() takes effect on return to the input loop. Finishing there
    -- would move the restored pane's cursor or consume a chained startinsert!.
    self.stopping_insert = true
    local function resume()
      if self.phase == "finishing" then
        self.stopping_insert = false
        self:_finish(nil)
      end
    end
    -- Observe the first exit, even when the next key will re-enter Insert.
    -- InsertLeavePre can still change either event mask after stopinsert.
    local function exited()
      if self.exit_observer then
        vim.on_key(nil, self.exit_observer)
        self.exit_observer = nil
        vim.schedule(resume)
      end
    end
    local function observe_exit()
      if self.exit_observer and left_insert() then
        exited()
      end
    end
    self.exit_observer = vim.on_key(observe_exit)
    -- A host can drain typeahead with getchar() inside a nested wait.
    -- Sample outside the event, after its last handler has released the draft.
    api.nvim_create_autocmd({ "InsertLeave", "SafeState" }, {
      group = self.augroup,
      callback = vim.schedule_wrap(observe_exit),
    })
    vim.cmd.stopinsert()
    vim.schedule(function()
      if not self.exit_observer then
        return
      end
      if left_insert() then
        exited()
      else
        -- The host can read even the last queued key before stopinsert
        -- takes effect. Check again when its nested wait has unwound.
        self.exit_wake = guard._after_unwind(observe_exit)
        if fn.state("m") == "" then
          -- The native loop may still be waiting in Insert mode.
          api.nvim_feedkeys(vim.keycode("<Ignore>"), "n", false)
        end
      end
    end)
    return
  end
  if leaving_prompt then
    vim.cmd.stopinsert()
  end
  self:_settle()
end

function Prompt:cancel()
  if self.phase ~= "opening" and not self:_active() and self.phase ~= "finishing" then
    return
  end
  self.cancel_requested = true
  self:_finish(nil)
end

Prompt.close = Prompt.cancel

local function dispatch_change(self)
  local function can_deliver()
    return self.phase == "open"
      and not self.cancel_requested
      and self:_owns_buffer()
      and (not self.owner_win or visible(self.owner_win))
  end
  if not can_deliver() then
    return
  end
  local value = self:_read()
  if value ~= self.last_change then
    self.last_change = value
    self.events.emit("change", can_deliver, value)
  end
end

local function queue_change(self)
  if self.phase ~= "open" or self.cancel_requested then
    return
  end
  if self.changes then
    self.changes.trigger()
    return
  end
  local token = self.change_guard:next()
  self.change_delivery.cancel()
  self.timer = self.timer or assert(vim.uv.new_timer())
  self.timer:stop()
  self.timer:start(self.debounce_ms, 0, function()
    vim.schedule(function()
      if
        self.phase == "open"
        and not self.cancel_requested
        and self.change_guard:is_current(token)
      then
        self.change_delivery.run()
      end
    end)
  end)
end

function Prompt:_commit(wake, queued)
  if self.phase ~= "commit_requested" then
    return
  end
  -- A nested wait can run our wake before the mapping returns its text.
  -- Recheck even on a marker since a host mapping can also emit <Ignore>.
  local busy = wake ~= "SafeState" and fn.state("m") ~= ""
  local locked = guard._textlocked()
  if busy or (queued and fn.state("S") ~= "") or locked then
    if not self.commit_observer then
      -- An expression releases textlock when it returns. A command mapping
      -- can keep editing after it reads the last key, so wait for input idle.
      self.commit_observer = guard._after_input(function()
        self.commit_observer = nil
        self:_commit("marker")
      end, not locked)
    end
    return
  end
  if wake == "scheduled" and not ignored("safestate") then
    return
  end
  if
    self.cancel_requested
    or api.nvim_get_current_win() ~= self.winid
    or not self:_owns_buffer()
    or (self.owner_win and not visible(self.owner_win))
  then
    self:_finish(nil)
    return
  end
  self:_finish(self:_read())
end

function Prompt:_request_commit()
  if self.phase ~= "open" or self.cancel_requested or api.nvim_get_current_win() ~= self.winid then
    return ""
  end
  if not self:_owns_buffer() or (self.owner_win and not visible(self.owner_win)) then
    self:cancel()
    return ""
  end
  if fn.pumvisible() ~= 0 then
    return fn.complete_info({ "selected" }).selected == -1 and "<C-e>" or "<C-y>"
  end
  self.phase = "commit_requested"
  -- The host can redirect focus without WinLeave. Check the pending commit
  -- at the next input boundary even if it belongs to another buffer.
  api.nvim_create_autocmd("SafeState", {
    group = self.augroup,
    once = true,
    callback = function()
      vim.schedule(function()
        self:_commit("SafeState")
      end)
    end,
  })
  -- A final non-expression mapping can still be running after it took
  -- the last queued key. Remember the typeahead until we return to idle.
  local queued = fn.state("m") ~= ""
  vim.schedule(function()
    self:_commit("scheduled", queued)
  end)
  return ""
end

function Prompt:_watch()
  local group = api.nvim_create_augroup("DevonPrompt" .. self.bufnr, { clear = true })
  self.augroup = group
  -- TextChangedI and SafeState can run after a hidden prompt has already
  -- been shown again. Observe the edit itself without settling in textlock.
  assert(api.nvim_buf_attach(self.bufnr, false, {
    on_lines = function()
      return not self:is_open()
    end,
  }))
  self.stop_reflow = win._watch_width(group, self.winid, function(width)
    if self:is_open() then
      self:_render_prefix(nil, width)
    end
  end)
  if self.lease then
    self.pane_close_focus = win._close_focus_snapshot(self.winid)
    api.nvim_create_autocmd({ "WinEnter", "WinClosed", "SafeState" }, {
      group = group,
      callback = function(ev)
        -- A cancel from the layout's close callback can still be awaiting native teardown.
        if not self:_active() and self.phase ~= "finishing" then
          return
        end
        local focus = self.pane_close_focus
        if ev.event == "WinClosed" and tonumber(ev.match) == self.winid then
          self.pane_close_focus = win._close_focus_snapshot(self.winid, true)
        elseif ev.event == "WinEnter" and focus.observe_enter then
          win._observe_close_enter(focus, self.winid, ev)
        elseif self.lease:is_current() and (not self.owner_win or visible(self.owner_win)) then
          -- Keep the last live snapshot for a close that suppresses WinClosed.
          self.pane_close_focus = win._close_focus_snapshot(self.winid)
        elseif ev.event == "SafeState" then
          self.cancel_requested = true
          -- WinClosed and BufWinLeave can both be suppressed by a non-nested
          -- host event. Release outside this autocmd so pane rebinds can run.
          vim.schedule(function()
            if self:_active() then
              self:cancel()
            end
          end)
          return true
        end
      end,
    })
  else
    api.nvim_create_autocmd("SafeState", {
      group = group,
      callback = function()
        if self:_active() and (not self:_owns_buffer() or not visible(self.owner_win)) then
          self:cancel()
        end
      end,
    })
  end
  api.nvim_create_autocmd({ "TextChangedI", "TextChanged", "TextChangedP" }, {
    group = group,
    buffer = self.bufnr,
    callback = function()
      queue_change(self)
    end,
  })
  api.nvim_create_autocmd("BufWinLeave", {
    group = group,
    buffer = self.bufnr,
    callback = function()
      vim.schedule(function()
        if self:_active() and not self:_owns_buffer() then
          self:cancel()
        end
      end)
    end,
  })
  api.nvim_create_autocmd("WinLeave", {
    group = group,
    callback = function()
      if self.phase == "commit_requested" and api.nvim_get_current_win() == self.winid then
        vim.schedule(function()
          if self.phase == "commit_requested" and api.nvim_get_current_win() ~= self.winid then
            self:cancel()
          end
        end)
      end
    end,
  })
  if self.owner_win then
    api.nvim_create_autocmd("WinClosed", {
      group = group,
      pattern = tostring(self.owner_win),
      once = true,
      callback = function()
        self.cancel_requested = true
        vim.schedule(function()
          self:_finish(nil)
        end)
      end,
    })
  end
end

function Prompt:_bind_keys(escape)
  vim.keymap.set("i", "<CR>", function()
    return self:_request_commit()
  end, { buffer = self.bufnr, expr = true, silent = true, desc = "Submit prompt" })
  local function cancel()
    if api.nvim_get_current_win() == self.winid then
      self:cancel()
    end
  end
  local opts = { buffer = self.bufnr, silent = true, desc = "Cancel prompt" }
  vim.keymap.set("i", "<C-c>", cancel, opts)
  if escape == "normal" then
    vim.keymap.set("i", "<Esc>", "<Esc>", { buffer = self.bufnr, silent = true })
  else
    vim.keymap.set("i", "<Esc>", cancel, opts)
  end
  vim.keymap.set("n", "<Esc>", cancel, opts)
  vim.keymap.set("n", "q", cancel, opts)
end

local function validate(opts, done)
  vim.validate("prompt options", opts, "table")
  vim.validate("done", done, "function")
  for _, key in ipairs({ "prompt", "default", "join_newlines" }) do
    vim.validate(key, opts[key], "string", true)
  end
  vim.validate("on_change", opts.on_change, "function", true)
  local delay = opts.debounce_ms
  assert(
    delay == nil or (type(delay) == "number" and delay >= 0 and delay % 1 == 0),
    "invalid debounce_ms"
  )
  local escape = opts.esc_behavior
  assert(escape == nil or escape == "normal" or escape == "cancel", "invalid esc_behavior")
  if opts.pane ~= nil then
    vim.validate("pane", opts.pane, "table")
    vim.validate("pane._takeover", opts.pane._takeover, "function")
  end
  return style._modal_window_opts(opts, "prompt")
end

---@param opts DevonPromptOpts
---@param done fun(value: string | nil)
---@return DevonHandle
function M.open(opts, done)
  assert(not vim.in_fast_event(), "prompt.open requires the main loop")
  local win_opts = validate(opts, done)
  local pane = opts.pane
  local entry_mode = fn.mode(1)
  local from_terminal = entry_mode:sub(1, 1) == "t" or (entry_mode == "nt" and fn.state("x") ~= "")
  local events = guard._modal_events({ "change", "submit", "cancel", "close" }, done)
  local self = setmetatable({
    phase = "opening",
    origin = {
      winid = api.nvim_get_current_win(),
      bufnr = api.nvim_get_current_buf(),
      tabpage = api.nvim_get_current_tabpage(),
      insert = fn.mode() == "i",
    },
    owner_win = win_opts.owner_win,
    debounce_ms = opts.debounce_ms or 0,
    join_newlines = opts.join_newlines or " ",
    events = events,
    on = events.on,
  }, Prompt)
  self.updates = guard._ordered_updates(function(patch)
    self:_apply_update(patch)
  end)
  self.finish_delivery = guard._outside_textlock(function(value)
    self:_begin_finish(value)
  end)
  self.change_delivery = guard._outside_textlock(function()
    dispatch_change(self)
  end)
  if pane and not (opts.anchor or opts.owner or opts.owner_win) then
    self.owner_win = nil
  end
  if opts.on_change then
    self:on("change", opts.on_change)
  end
  if self.debounce_ms == 0 then
    self.changes = guard.coalesce(self.change_delivery.run)
  else
    self.change_guard = guard.new()
  end

  local function create_buffer()
    -- Only the prompt's window or pane lease may accept this temporary draft.
    local reservation = {}
    local bufnr = buf.create_scratch({
      _prompt_reservation = reservation,
      role = "prompt",
      filetype = "devon_prompt",
      attachment = "owned_editable",
      modifiable = true,
      client = opts.client,
    })
    self.bufnr = bufnr
    local seed = vim.split(opts.default or "", "\n", { plain = true })
    api.nvim_buf_set_lines(bufnr, 0, -1, true, seed)
    return bufnr, reservation
  end

  local ok, err = pcall(function()
    self.registry = guard._register_modal(opts.client, self)
    if pane then
      self.lease = pane:_takeover(create_buffer, function()
        self.lease_lost = true
        self:_finish(nil)
      end)
      self.winid = self.lease.winid
      assert(pane:focus(), "could not focus the prompt pane")
      if opts.title ~= nil then
        self:_set_title(opts.title)
      end
    else
      win_opts.bufnr, win_opts._prompt_reservation = create_buffer()
      win_opts.attachment = "owned_editable"
      win_opts.on_close = function(focused)
        self.native_focus = focused
        self:_finish(nil, true)
      end
      self.float = win.popup(win_opts)
      self.winid = assert(self.float:open(), "the prompt does not fit")
    end

    assert(self:_owns_buffer(), "prompt buffer was replaced while opening")
    if self.float then
      self.float:_watch_modal_close(self.bufnr, function()
        self:cancel()
      end)
    end
    theme.ensure_highlights()
    self.icon_spec = opts.icons
    self.prefix = opts.prompt and text.normalize(opts.prompt)
    self.prefix_hl = theme.resolve_hl("DevonAccent", opts.highlights)
    self.padding = opts.padding or (api.nvim_win_get_config(self.winid).relative == "" and 0 or 1)
    self.ns = api.nvim_create_namespace("devon.prompt")
    self:_render_prefix(theme.resolve_icons(opts.icons))
    theme._set_active_icons(self, opts.icons, Prompt._owns_buffer)
    self.last_change = self:_read()
    self:_watch()
    self:_bind_keys(opts.esc_behavior)
    local last = api.nvim_buf_line_count(self.bufnr)
    local line = api.nvim_buf_get_lines(self.bufnr, last - 1, last, true)[1]
    api.nvim_win_set_cursor(self.winid, { last, #line })
    if api.nvim_get_current_win() == self.winid then
      from_terminal = from_terminal or fn.mode():sub(1, 1) == "t"
      if not from_terminal then
        vim.cmd.startinsert({ bang = true })
      end
    end
  end)
  if not ok then
    self:_unregister()
    self:_stop_work()
    if self.lease then
      pcall(self._restore_title, self)
      pcall(self.lease.release, self.lease)
    elseif self.float then
      pcall(self.float.destroy, self.float)
    end
    if self.bufnr and api.nvim_buf_is_valid(self.bufnr) then
      pcall(buf.destroy, self.bufnr)
    end
    error(err, 0)
  end
  self.phase = "open"
  if self.cancel_requested or (self.owner_win and not visible(self.owner_win)) then
    self:_finish(nil)
  elseif from_terminal and self:_has_input() then
    self:_start_insert_after_terminal()
  end
  return self
end

return M
