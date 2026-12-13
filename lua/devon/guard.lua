local guard = {}

---@class DevonGuardState: DevonGuard
---@field default_token integer
---@field scopes table<string, integer>
local Guard = {}
Guard.__index = Guard

---@param scope? string
---@return integer
function Guard:next(scope)
  if scope == nil then
    local token = self.default_token + 1
    self.default_token = token
    return token
  end
  local token = (self.scopes[scope] or 0) + 1
  self.scopes[scope] = token
  return token
end

---@param token integer
---@param scope? string
---@return boolean
function Guard:is_current(token, scope)
  if type(token) ~= "number" then
    return false
  end
  if scope == nil then
    return self.default_token > 0 and self.default_token == token
  end
  return self.scopes[scope] == token
end

---@param scope? string
function Guard:cancel(scope)
  if scope ~= nil then
    self:next(scope)
    return
  end

  self.default_token = self.default_token + 1
  for key, token in pairs(self.scopes) do
    self.scopes[key] = token + 1
  end
end

---@return DevonGuard
function guard.new()
  return setmetatable({ default_token = 0, scopes = {} }, Guard)
end

---@class DevonCancelTokenState: DevonCancelToken
---@field cancelled boolean
---@field listeners fun()[]
local CancelToken = {}
CancelToken.__index = CancelToken

---@return boolean
function CancelToken:is_cancelled()
  return self.cancelled
end

---@param fn fun()
---@return fun()
function CancelToken:on_cancel(fn)
  vim.validate("fn", fn, "function")
  if self.cancelled then
    fn()
    return function() end
  end

  ---@type fun() | nil
  local callback = fn
  local function listener()
    local run = callback
    callback = nil
    if run then
      run()
    end
  end

  table.insert(self.listeners, listener)
  return function()
    if callback == nil then
      return
    end
    -- Clearing the callback also disables it in an in-progress cancellation snapshot.
    callback = nil
    for index, registered in ipairs(self.listeners) do
      if registered == listener then
        table.remove(self.listeners, index)
        return
      end
    end
  end
end

function CancelToken:cancel()
  if self.cancelled then
    return
  end

  self.cancelled = true
  local listeners = self.listeners
  self.listeners = {}

  local failed, first_error = false, nil
  for _, listener in ipairs(listeners) do
    local ok, err = pcall(listener)
    if not ok and not failed then
      failed, first_error = true, err
    end
  end
  if failed then
    error(first_error, 0)
  end
end

---@return DevonCancelToken
function guard.token()
  return setmetatable({ cancelled = false, listeners = {} }, CancelToken)
end

---@param fn fun()
function guard.schedule(fn)
  vim.validate("fn", fn, "function")
  if vim.in_fast_event() then
    vim.schedule(fn)
  else
    fn()
  end
end

-- A nested wait can drain scheduled callbacks inside an expression mapping.
-- An empty put checks the textlock without changing the current buffer.
function guard._textlocked()
  local ok, err = pcall(vim.api.nvim_put, {}, "c", false, false)
  if not ok and not tostring(err):find("E565:", 1, true) then
    error(err, 0)
  end
  return not ok
end

-- A Lua caller above the event callback means a nested wait is still
-- running. A Vimscript mapping has no such frame, but state("S") stays
-- set while it handles input, even if getchar() drained the typeahead.
local function unwound(ready)
  return not debug.getinfo(3, "f") and (not ready or ready())
end

-- getchar() can consume a wake-up key. Resume once we return to the
-- native loop, without waking an idle loop or polling.
function guard._after_unwind(callback, ready)
  local prepare = assert(vim.uv.new_prepare())
  local function cancel()
    callback = nil
    if not prepare:is_closing() then
      prepare:close()
    end
  end
  prepare:start(function()
    if unwound(ready) then
      prepare:close()
      vim.schedule(function()
        if callback then
          callback()
        end
      end)
    end
  end)
  return cancel
end

-- Wait for an unmapped no-op behind the current typeahead. A mapping may
-- return no text, so neither a change event nor SafeState is guaranteed.
function guard._after_input(callback, wait_mapping)
  local marker, command = vim.keycode("<Ignore>"), vim.keycode("<Cmd>")
  local observer, cancel
  local function remove()
    if observer then
      vim.on_key(nil, observer)
      observer = nil
      cancel()
    end
  end
  local function deliver()
    if observer then
      remove()
      callback()
    end
  end
  local function ready()
    return not wait_mapping or vim.fn.state("S") == ""
  end
  cancel = guard._after_unwind(deliver, ready)
  observer = vim.on_key(function(key)
    if wait_mapping ~= nil and key == command then
      -- An expression can be followed by a command in the same burst.
      wait_mapping = true
    elseif key == marker then
      vim.schedule(function()
        -- getchar() may report the marker to on_key while the host mapping
        -- is still running. Leave its unwind callback armed in a nested wait.
        if unwound(ready) then
          deliver()
        end
      end)
    end
  end)
  vim.api.nvim_feedkeys(marker, "n", false)
  return remove
end

function guard._outside_textlock(deliver)
  local pending, value, scheduled, autocmd, observer
  local check

  local function cancel()
    pending, value = nil, nil
    if observer then
      local remove = observer
      observer = nil
      guard.schedule(remove)
    end
    if autocmd then
      local id = autocmd
      autocmd = nil
      -- A fast cancellation invalidates the delivery immediately. Remove
      -- just this observer on the main loop, even if a new one is armed.
      guard.schedule(function()
        pcall(vim.api.nvim_del_autocmd, id)
      end)
    end
  end

  local function schedule_check()
    if not scheduled then
      scheduled = true
      vim.schedule(function()
        scheduled = false
        check()
      end)
    end
  end

  function check()
    if not pending then
      return
    end
    if guard._textlocked() then
      if not autocmd then
        autocmd = vim.api.nvim_create_autocmd("SafeState", { callback = schedule_check })
        -- Retry once on the main loop even if the host suppresses SafeState.
        schedule_check()
      elseif not observer then
        -- A nested wait used that retry under the same lock. Resume when
        -- input advances, without polling or waking a later delivery.
        local remove
        remove = guard._after_input(function()
          if observer == remove then
            observer = nil
            check()
          end
        end)
        observer = remove
      end
      return
    end
    local input = value
    cancel()
    deliver(input)
  end

  local function run(input)
    pending, value = true, input
    if vim.in_fast_event() then
      schedule_check()
    else
      check()
    end
  end

  return { run = run, cancel = cancel }
end

-- Keep synchronous updates immediate while draining earlier fast-event work first.
function guard._ordered_updates(apply)
  local pending = {}
  local running, cancelled = false, false

  local delivery = guard._outside_textlock(function()
    running = true
    local failure
    for _, patch in ipairs(pending) do
      local ok, err = pcall(apply, patch)
      if not ok and not failure then
        failure = { err = err }
      end
    end
    pending, running = {}, false
    if failure then
      error(failure.err, 0)
    end
  end)

  local function push(patch)
    if cancelled then
      return
    end
    pending[#pending + 1] = patch
    if not running then
      delivery.run()
    end
  end

  local function cancel()
    cancelled, pending = true, {}
    delivery.cancel()
  end

  return { push = push, cancel = cancel }
end

-- Modal outcomes share ordered delivery, including cleanup after a listener throws.
function guard._modal_events(names, done)
  local listeners = {}
  for _, name in ipairs(names) do
    listeners[name] = {}
  end
  local finished = false

  local function on(_, event, callback)
    local entries = assert(listeners[event], "unknown modal event " .. tostring(event))
    vim.validate("listener", callback, "function")
    if finished then
      return function() end
    end
    local entry = { callback = callback }
    entries[#entries + 1] = entry
    return function()
      entry.callback = nil
      for index, registered in ipairs(entries) do
        if registered == entry then
          table.remove(entries, index)
          break
        end
      end
    end
  end

  local function deliver(event, active, ...)
    local failure
    if active and not active() then
      return
    end
    for _, entry in ipairs(vim.list_slice(listeners[event])) do
      if entry.callback then
        local ok, err = pcall(entry.callback, ...)
        if not ok and not failure then
          failure = { err = err }
        end
        -- Observe a lost owner before another key can restore it, even
        -- when the last listener was the one to hide it or raise an error.
        if active and not active() then
          break
        end
      end
    end
    return failure
  end

  local function emit(event, active, value)
    local failure = deliver(event, active, value)
    if failure then
      error(failure.err, 0)
    end
  end

  local function finish(event, value)
    finished = true
    local result
    if event == "submit" then
      result = deliver(event, nil, value)
    else
      result = deliver(event, nil)
    end
    local close_error = deliver("close", nil, value)
    for _, entries in pairs(listeners) do
      for _, entry in ipairs(entries) do
        entry.callback = nil
      end
    end
    local callback = done
    done = nil
    local ok, err = pcall(callback, value)
    local failure = result or close_error
    if failure then
      error(failure.err, 0)
    end
    if not ok then
      error(err, 0)
    end
  end

  return { on = on, emit = emit, finish = finish }
end

---@param fn fun()
---@return { trigger: fun(), cancel: fun(), flush: fun(), batch: fun(work: fun()) }
function guard.coalesce(fn)
  vim.validate("fn", fn, "function")
  local pending = false
  local generation = 0
  local scheduled_generation
  local batch_depth = 0
  local running = false
  local ran_this_turn = false
  local turn_handle

  local function close_turn_handle()
    local handle = turn_handle
    turn_handle = nil
    if handle and not handle:is_closing() then
      pcall(handle.stop, handle)
      pcall(handle.close, handle)
    end
  end

  local function cancel()
    pending = false
    generation = generation + 1
    scheduled_generation = nil
    if turn_handle and not turn_handle:is_closing() then
      pcall(turn_handle.unref, turn_handle)
    end
  end

  local schedule_flush

  local function arm_next_turn()
    if turn_handle and not turn_handle:is_closing() then
      if pending and batch_depth == 0 then
        pcall(turn_handle.ref, turn_handle)
      end
      return
    end
    local handle = vim.uv.new_idle()
    if not handle then
      ran_this_turn = false
      return
    end
    turn_handle = handle
    if not (pending and batch_depth == 0) then
      pcall(handle.unref, handle)
    end
    handle:start(function()
      if turn_handle == handle then
        turn_handle = nil
      end
      if not handle:is_closing() then
        pcall(handle.stop, handle)
        pcall(handle.close, handle)
      end
      ran_this_turn = false
      if pending and batch_depth == 0 and not running then
        schedule_flush()
      end
    end)
  end

  local function run_callback()
    if not pending or batch_depth > 0 or running then
      return
    end
    pending = false
    generation = generation + 1
    scheduled_generation = nil
    running = true
    ran_this_turn = true
    local ok, err = pcall(fn)
    running = false
    arm_next_turn()
    if not ok then
      error(err, 0)
    end
  end

  schedule_flush = function()
    if not pending or batch_depth > 0 or running then
      return
    end
    if ran_this_turn then
      arm_next_turn()
      return
    end
    if scheduled_generation == generation then
      return
    end

    local queued_generation = generation
    scheduled_generation = queued_generation

    vim.schedule(function()
      if generation ~= queued_generation then
        return
      end
      scheduled_generation = nil
      if ran_this_turn then
        arm_next_turn()
        return
      end
      run_callback()
    end)
  end

  local function trigger()
    pending = true
    schedule_flush()
  end

  local function flush()
    if pending and batch_depth == 0 and not running then
      close_turn_handle()
      ran_this_turn = false
      run_callback()
    end
  end

  local function batch(work)
    vim.validate("work", work, "function")
    batch_depth = batch_depth + 1
    local ok, err = pcall(work)
    batch_depth = batch_depth - 1
    schedule_flush()
    if not ok then
      error(err, 0)
    end
  end

  return { trigger = trigger, cancel = cancel, flush = flush, batch = batch }
end

---@class DevonLifecycleEntry
---@field id integer
---@field client? string
---@field owned_scratch boolean
---@field modal? { cancel_requested?: boolean }
---@field destroy fun():boolean? A false result keeps a deferred disposal registered.

---@type { instances: table<integer, DevonLifecycleEntry> }
local registry = { instances = {} }
local destroying = {}
local last_instance_id = 0

---@param entry { client?: string, owned_scratch: boolean, destroy: fun():boolean? }
---@return integer
function guard.register_instance(entry)
  vim.validate("entry", entry, "table")
  local destroy = entry.destroy
  vim.validate("entry.destroy", destroy, "function")

  local client = entry.client
  local owned_scratch = entry.owned_scratch == true
  last_instance_id = last_instance_id + 1
  registry.instances[last_instance_id] = {
    id = last_instance_id,
    client = client,
    owned_scratch = owned_scratch,
    destroy = destroy,
  }
  return last_instance_id
end

-- A modal remains revocable until it starts dispatching its result.
function guard._register_modal(client, request)
  local id = guard.register_instance({
    client = client,
    owned_scratch = true,
    destroy = function()
      request:cancel()
      return request.phase == "closed"
    end,
  })
  registry.instances[id].modal = request
  return id
end

-- A previously lent-only window can take on a managed scratch (and return it).
function guard._set_owned_scratch(id, owned)
  local entry = registry.instances[id]
  if entry then
    entry.owned_scratch = owned
  end
end

---@param id? integer
function guard.unregister_instance(id)
  if id ~= nil then
    registry.instances[id] = nil
  end
end

---@param opts? { client?: string }
function guard.close_all(opts)
  local client = opts and opts.client
  local instances = registry.instances
  local matching = {}
  for _, entry in pairs(instances) do
    if (client == nil and entry.owned_scratch) or (client ~= nil and entry.client == client) then
      -- The first destroy callback can drain input or run the event loop.
      -- Revoke all matching candidates without calling any of their handlers.
      if entry.modal then
        rawset(entry.modal, "cancel_requested", true)
      end
      matching[#matching + 1] = entry
    end
  end
  table.sort(matching, function(left, right)
    return left.id < right.id
  end)

  local failed, first_error = false, nil
  for _, entry in ipairs(matching) do
    if instances[entry.id] == entry and not destroying[entry.id] then
      destroying[entry.id] = true
      local ok, result = pcall(entry.destroy)
      destroying[entry.id] = nil
      if ok then
        if result ~= false and instances[entry.id] == entry then
          instances[entry.id] = nil
        end
      elseif not failed then
        failed, first_error = true, result
      end
    end
  end
  if failed then
    error(first_error, 0)
  end
end

return guard
