local text = require("devon.text")
local M = {}

local entries, order = {}, {}
local next_generation = 0
local throttle = { pending = false }
local ns_per_ms = 1e6
local redraw_interval_ms = 100

local function discard_timer(timer)
  if timer and not timer:is_closing() then
    timer:stop()
    timer:close()
  end
end

local function at_deadline(deadline, callback)
  local timer = assert(vim.uv.new_timer())
  local on_timeout
  local function arm(remaining)
    timer:start(math.max(0, math.ceil(remaining / ns_per_ms)), 0, on_timeout)
  end
  on_timeout = vim.schedule_wrap(function()
    if timer:is_closing() then
      return
    end
    -- libuv timers start against the loop's cached clock, which can lag after synchronous work.
    local remaining = deadline - vim.uv.hrtime()
    if remaining > 0 then
      return arm(remaining)
    end
    discard_timer(timer)
    callback()
  end)
  arm(deadline - vim.uv.hrtime())
  return timer
end

local function call_on_change(setup)
  throttle.pending = false
  if setup.on_status_change then
    -- Round up so integer millisecond timestamps preserve the full interval.
    throttle.last_emit_ms = math.ceil(vim.uv.hrtime() / ns_per_ms)
    setup.on_status_change()
  end
end

local function changed(setup)
  vim.api.nvim_exec_autocmds("User", { pattern = "DevonStatus", modeline = false })
  if not setup.on_status_change then
    return
  end
  throttle.pending = true
  if throttle.timer then
    return
  end
  local deadline = throttle.last_emit_ms
    and (throttle.last_emit_ms + redraw_interval_ms) * ns_per_ms
  if not deadline or vim.uv.hrtime() >= deadline then
    return call_on_change(setup)
  end
  throttle.timer = at_deadline(deadline, function()
    throttle.timer = nil
    if throttle.pending then
      call_on_change(setup)
    end
  end)
end

local function remove_key(key)
  for i, value in ipairs(order) do
    if value == key then
      table.remove(order, i)
      return
    end
  end
end

local function deliver(fn)
  if vim.in_fast_event() then
    vim.schedule(fn)
  else
    return fn()
  end
end

local function integer(n)
  return type(n) == "number" and n % 1 == 0
end

local terminal = { success = true, failed = true, cancel = true }

-- Entries own business state. A task survives repeated updates, and owns a
-- private ID across temporary sink changes. Only a native display (including
-- one whose receipt was lost) needs a record independent of entry expiry.
local displays, receiver = {}, {}
local in_flight, redraw_pending = false, false
local session, serial = nil, 0

local function display_source(source)
  if not source or source == "" or source == "nvim" then
    return "devon"
  end
  return source
end

-- A plain echo also prints a second progress indicator on the command line.
-- :silent preserves Progress and its receipt. The command is constant: no
-- host strings are interpolated into Ex and no globals are installed.
local function echo(display, message)
  -- Neovim still returns the requested ID under :noautocmd or when
  -- 'eventignore' suppresses Progress. Keep the message for explicit retry.
  for event in vim.o.eventignore:lower():gmatch("[^,]+") do
    if event == "all" or event == "progress" then
      return false
    end
  end
  local opts = {
    kind = "progress",
    id = display.confirmed or display.task.id,
    source = display.source,
    status = message.status or "running",
    title = message.title,
    percent = message.percent,
    data = message.data,
  }
  local receipt
  M._echo = function()
    receipt = vim.api.nvim_echo({ { message.text } }, false, opts)
  end
  local ok = pcall(vim.cmd, "silent lua require('devon.status')._echo()")
  M._echo = nil
  redraw_pending = true
  if ok and receipt == display.task.id then
    display.confirmed = receipt
    return true
  end
  return false
end

local function withdrawal(reason)
  return {
    text = reason == "unspecified" and "Finished (outcome unspecified)" or "Display stopped",
    status = "cancel",
    data = { devon = { scope = "display", reason = reason } },
  }
end

local function send(key, display, message)
  -- Keep only the data needed for a retry, never a public snapshot or timer.
  in_flight = true
  local confirmed = echo(display, message)
  in_flight = false
  if confirmed then
    display.pending = nil
    if terminal[message.status] then
      displays[key] = nil
    end
    return true
  end
  display.pending = message
  return false
end

local function update_display(key, entry, owner)
  local display = displays[key]
  local retry = display and display.pending
  if display then
    local close
    if display.retire then
      close = withdrawal(display.retire)
    elseif retry and terminal[retry.status] then
      close = retry
    elseif entry and display.task ~= entry.task then
      close = withdrawal("restarted")
    end
    if close then
      if not send(key, display, close) then
        return
      end
      display = nil
    elseif not entry and retry then
      -- A queued setup may run ahead of a newer fast-event delivery. Only
      -- terminal cleanup survives a superseding publication or its expiry.
      local latest = entries[key]
      if latest and latest.generation == retry.generation then
        send(key, display, retry)
      end
    end
  end

  -- A callback during cleanup may have changed both the receiver and task.
  if not entry or owner ~= receiver or entries[key] ~= entry then
    return
  end
  local item = entry.item
  if item.done and not terminal[item.status] then
    if display then
      send(key, display, withdrawal("unspecified"))
    end
    return
  end
  if not display then
    local task = entry.task
    if not task.id then
      serial = serial + 1
      session = session or tostring(vim.uv.hrtime())
      task.id = "devon.progress." .. session .. "." .. serial
    end
    display = { task = task }
    displays[key] = display
  end
  display.source = display_source(item.source)
  send(key, display, {
    generation = entry.generation,
    text = item.text,
    title = item.title,
    status = item.status,
    percent = item.percent,
  })
end

-- Progress listeners can publish, switch sinks or restart a task. Drain after
-- the outer native event returns so even non-nested listeners see each close
-- before its successor. Superseded entries are discarded at dispatch.
local queue
local function enqueue(fn)
  if queue then
    queue[#queue + 1] = fn
    return
  end
  queue = { fn }
  local failure
  for _, work in ipairs(queue) do
    local ok, err = pcall(work)
    if not ok and not failure then
      failure = err
    end
  end
  queue = nil
  if redraw_pending then
    -- :silent suppresses the usual command-line repaint. Redraw once after
    -- all reentrant changes so no retired message flashes on screen.
    redraw_pending = false
    pcall(vim.cmd, "redrawstatus")
  end
  if failure then
    error(failure, 0)
  end
end

---@private
---@param setup DevonSetupOpts
---@param sink DevonProgressSink|"native"|false
function M._configure(setup, sink)
  local changed_sink = setup.progress_sink ~= sink
  setup.progress_sink = sink
  if changed_sink then
    receiver = {}
  end
  if sink == "native" then
    -- The default statusline registers its Progress listener lazily.
    vim.ui.progress_status()
  end
  local jobs = {}
  for key, display in pairs(displays) do
    -- A Progress listener may reapply setup before the receipt arrives.
    -- Queue a newly requested withdrawal, but don't let a failed update
    -- trigger a synchronous retry of itself or another pending key.
    if sink ~= "native" and not display.retire then
      display.retire = sink == false and "disabled" or "replaced"
      jobs[key] = display
    elseif not in_flight and (display.retire or display.pending) then
      jobs[key] = display
    end
  end
  if next(jobs) then
    -- A single configuration change needs only one statusline redraw.
    enqueue(function()
      for key, display in pairs(jobs) do
        if displays[key] == display then
          update_display(key)
        end
      end
    end)
  end
end

---@param setup DevonSetupOpts
function M.notify(message, level, opts, setup)
  assert(type(message) == "string", "notify text must be a string")
  assert(level == nil or integer(level), "notify level must be an integer")
  assert(opts == nil or type(opts) == "table", "notify options must be a table")
  level = level or vim.log.levels.INFO
  if not opts or opts.key == nil then
    local captured = opts and vim.deepcopy(opts)
    return deliver(function()
      return (setup.notify_sink or vim.notify)(message, level, captured)
    end)
  end
  local key = opts.key
  assert(type(key) == "string" and key ~= "", "notify key must be a non-empty string")
  assert(
    opts.status == nil or opts.status == "running" or terminal[opts.status],
    "invalid progress status"
  )
  assert(
    opts.percent == nil or (integer(opts.percent) and opts.percent >= 0 and opts.percent <= 100),
    "percent must be an integer in 0..100"
  )
  assert(opts.title == nil or type(opts.title) == "string", "title must be a string")
  assert(opts.source == nil or type(opts.source) == "string", "source must be a string")
  assert(opts.done == nil or type(opts.done) == "boolean", "done must be a boolean")
  local retention = opts.clear_after_ms
  assert(
    retention == nil or (integer(retention) and retention >= 0),
    "clear_after_ms must be a nonnegative integer"
  )
  local item = {
    key = key,
    text = message,
    level = level,
    updated_at = math.floor(vim.uv.hrtime() / ns_per_ms),
    done = opts.done == true or terminal[opts.status] == true,
    status = opts.status,
    percent = opts.percent,
    title = opts.title,
    source = opts.source,
  }
  -- Commit order and identity at ingress, even inside a fast event.
  local previous = entries[key]
  if previous then
    remove_key(key)
  end
  next_generation = next_generation + 1
  local task = previous and not previous.item.done and previous.task or {}
  local entry = { item = item, generation = next_generation, task = task }
  local owner = receiver
  entries[key] = entry
  table.insert(order, 1, key)
  local snapshot, captured = vim.deepcopy(item), vim.deepcopy(opts)
  local function current()
    return entries[key] == entry
  end
  local function expire()
    entry.expiry_timer = nil
    if current() then
      remove_key(key)
      entries[key] = nil
      changed(setup)
    end
  end
  local function dispatch()
    if previous then
      discard_timer(previous.expiry_timer)
    end
    if not current() then
      return
    end
    local ok, err = true, nil
    if item.done and level >= vim.log.levels.WARN then
      ok, err = pcall(setup.notify_sink or vim.notify, message, level, captured)
    end
    if current() and owner == receiver then
      if setup.progress_sink == "native" then
        update_display(key, entry, owner)
      else
        if displays[key] then
          update_display(key)
        end
        if current() and owner == receiver and type(setup.progress_sink) == "function" then
          pcall(setup.progress_sink, snapshot)
        end
      end
    end
    if current() then
      -- Arm before publishing the mutation so a reentrant event can cancel it.
      if item.done and retention ~= 0 then
        local deadline = vim.uv.hrtime() + (retention or 3000) * ns_per_ms
        entry.expiry_timer = at_deadline(deadline, expire)
      end
      local notified, change_err = pcall(changed, setup)
      if ok and not notified then
        ok, err = false, change_err
      end
      if item.done and retention == 0 and current() then
        local expired, expiry_err = pcall(expire)
        if ok and not expired then
          ok, err = false, expiry_err
        end
      end
    end
    if not ok then
      error(err, 0)
    end
  end
  deliver(function()
    if queue or setup.progress_sink == "native" or displays[key] then
      enqueue(dispatch)
    else
      dispatch()
    end
  end)
end

function M.status_items()
  local items = {}
  for i, key in ipairs(order) do
    items[i] = vim.deepcopy(entries[key].item)
  end
  return items
end

function M.status(opts)
  opts = opts or {}
  local width = opts.max_width or 48
  if not order[1] or width <= 0 then
    return ""
  end
  local message = entries[order[1]].item.text:gsub("[\r\n]+", " ")
  local suffix = #order > 1 and (" (+%d)"):format(#order - 1) or ""
  local suffix_width = text.display_width(suffix)
  if width <= suffix_width then
    message, suffix, suffix_width = message .. suffix, "", 0
  end
  local result = table.concat(text.fit({ message }, width - suffix_width)) .. suffix
  if opts.escape_statusline then
    result = result:gsub("%%", "%%%%")
  end
  return result
end

return M
