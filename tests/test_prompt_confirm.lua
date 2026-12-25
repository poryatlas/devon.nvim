local api, fn = vim.api, vim.fn
if arg[1] then
  vim.o.runtimepath = assert(arg[2], "child runtimepath required")
end
local devon = require("devon")
local buf = require("devon.buf")
local guard = require("devon.guard")
local cases = {}

local function expect(expected, actual, label)
  if not vim.deep_equal(expected, actual) then
    error(
      ("%s\nexpected %s\nactual   %s"):format(label, vim.inspect(expected), vim.inspect(actual)),
      2
    )
  end
end

local function fails(work, reason)
  local ok, err = pcall(work)
  assert(
    not ok and tostring(err):find(reason, 1, true),
    "expected " .. reason .. ", got " .. tostring(err)
  )
end

local function arguments(...)
  return { n = select("#", ...), ... }
end

local function record(events, event)
  return function(...)
    events[#events + 1] = { event, arguments(...) }
  end
end

local function wait_for(predicate, label)
  assert(vim.wait(1500, predicate, 1), label)
  expect("", vim.v.errmsg, "no editor error while waiting")
end

local function drain(ms)
  local ready = false
  vim.defer_fn(function()
    ready = true
  end, ms or 1)
  wait_for(function()
    return ready
  end, "main loop did not drain")
end

local function keys(sequence)
  api.nvim_feedkeys(api.nvim_replace_termcodes(sequence, true, true, true), "mx", false)
end

local function from_fast_event(callback)
  local async, drained
  async = assert(vim.uv.new_async(function()
    assert(vim.in_fast_event(), "presentation updates use a real fast event")
    async:close()
    callback()
    vim.schedule(function()
      drained = true
    end)
  end))
  assert(async:send())
  wait_for(function()
    return drained
  end, "presentation updates did not drain")
end

local function insert_keys(sequence)
  -- Headless -l needs one normal command to process the deferred :startinsert!.
  vim.keymap.set("n", "<F13>", function() end, { buffer = api.nvim_get_current_buf() })
  keys("<F13>" .. sequence)
end

local function mapping(bufnr, key, mode)
  return api.nvim_buf_call(bufnr, function()
    return fn.maparg(key, mode or "n", false, true)
  end)
end

local function contents(bufnr)
  return api.nvim_buf_get_lines(bufnr, 0, -1, true)
end

local function prompt(opts, done)
  return require("devon.prompt").open(opts, done)
end

local function confirm(opts, done)
  return require("devon.confirm").open(opts, done)
end

local function request_commit(bufnr)
  local enter = mapping(bufnr, "<CR>", "i")
  assert(enter.expr == 1 and type(enter.callback) == "function", "prompt Enter is an expr mapping")
  expect("", enter.callback(), "Enter requests a commit without returning inserted text")
end

local function safe_state(bufnr)
  api.nvim_exec_autocmds("SafeState", { buffer = bufnr })
end

local function still_closed(handle, bufnr)
  expect(false, handle:is_open(), "handle is settled")
  expect(false, api.nvim_buf_is_valid(bufnr), "scratch buffer is disposed")
end

local function watch_terminal(handle, outcome, events)
  handle:on(outcome, record(events, outcome))
  handle:on("close", record(events, "close"))
end

local function expected_terminal(outcome, outcome_args, result)
  return { { outcome, outcome_args }, { "close", arguments(result) }, { "done", arguments(result) } }
end

local function during_textlock(work)
  local source = api.nvim_create_buf(false, true)
  local ok, err
  assert(api.nvim_buf_attach(source, false, {
    on_lines = function()
      ok, err = xpcall(work, debug.traceback)
      return true
    end,
  }))
  api.nvim_buf_set_lines(source, 0, -1, true, { "host update" })
  api.nvim_buf_delete(source, { force = true })
  assert(ok, err)
end

function cases.prompt_change_waits_for_textlock_to_end()
  for _, debounce in ipairs({ 0, 1 }) do
    local target = api.nvim_create_buf(false, false)
    local locked, calls = false, {}
    local handle = prompt({
      default = "old",
      debounce_ms = debounce,
      on_change = function(value)
        calls[#calls + 1] = { value, locked }
        api.nvim_buf_set_lines(target, 0, -1, true, { "host rendered " .. value })
      end,
    }, function() end)
    local bufnr = api.nvim_get_current_buf()
    api.nvim_buf_set_lines(bufnr, 0, -1, true, { "new" })
    api.nvim_exec_autocmds("TextChangedI", { buffer = bufnr })

    during_textlock(function()
      locked = true
      drain(15)
      safe_state(bufnr)
      drain()
      expect({}, calls, "nested waits and SafeState cannot deliver under textlock")
      locked = false
    end)

    safe_state(bufnr)
    wait_for(function()
      return #calls > 0
    end, "prompt change did not resume after textlock")
    drain()
    expect({ { "new", false } }, calls, "the latest prompt change runs exactly once")
    expect({ "host rendered new" }, contents(target), "on_change can edit an ordinary buffer")
    handle:cancel()
    api.nvim_buf_delete(target, { force = true })
  end
end

function cases.modal_cancellation_waits_for_textlock_to_end()
  for _, kind in ipairs({ "prompt", "confirm" }) do
    local origin = api.nvim_get_current_win()
    local events, token = {}, guard.token()
    local is_prompt = kind == "prompt"
    local handle = is_prompt and prompt({ default = "old" }, record(events, "done"))
      or confirm({ title = "Approve?", cancel_on = token }, record(events, "done"))
    local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
    watch_terminal(handle, "cancel", events)
    handle:on(is_prompt and "submit" or "confirm", record(events, "positive"))
    if is_prompt then
      handle:on("change", record(events, "change"))
      api.nvim_buf_set_lines(bufnr, 0, -1, true, { "stale change" })
      api.nvim_exec_autocmds("TextChangedI", { buffer = bufnr })
    else
      keys("l")
    end
    local enter = mapping(bufnr, "<CR>", is_prompt and "i" or "n").callback

    during_textlock(function()
      if is_prompt then
        handle:cancel()
      else
        token:cancel()
      end
      expect(false, handle:is_open(), "cancellation immediately invalidates the handle")
      enter()
      drain()
      expect({}, events, "invalidation suppresses stale actions before teardown")
      assert(api.nvim_win_is_valid(winid) and api.nvim_buf_is_valid(bufnr))
    end)

    safe_state(bufnr)
    wait_for(function()
      return #events >= 3
    end, kind .. " cancellation did not resume after textlock")
    handle:cancel()
    drain()
    local result
    if not is_prompt then
      result = false
    end
    expect(expected_terminal("cancel", arguments(), result), events, kind .. " cancellation order")
    still_closed(handle, bufnr)
    expect(false, api.nvim_win_is_valid(winid), "the modal window is reclaimed")
    expect(origin, api.nvim_get_current_win(), "cancel restores host focus")
  end
end

function cases.prompt_live_text_and_commit_fence()
  local origin = api.nvim_get_current_win()
  local changed, events = {}, {}
  local handle = prompt({
    client = "filters",
    title = "Find",
    prompt = "❯ ",
    default = "seed词",
    esc_behavior = "normal",
    join_newlines = "\n",
    on_change = function(value)
      assert(not vim.in_fast_event(), "change runs on the main loop")
      api.nvim_buf_set_lines(api.nvim_win_get_buf(origin), 0, -1, true, { "changed elsewhere" })
      changed[#changed + 1] = value
    end,
  }, record(events, "done"))
  local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
  expect("devon_prompt", vim.bo[bufnr].filetype, "prompt filetype")
  expect("prompt", vim.b[bufnr].devon_role, "prompt buffer role")
  expect("filters", vim.b[bufnr].devon_client, "prompt buffer client")
  expect(true, vim.bo[bufnr].modifiable, "prompt starts unlocked")
  expect(60, api.nvim_win_get_config(winid).zindex, "default prompt zindex")
  expect({ "seed词" }, contents(bufnr), "display prefix stays outside the input buffer")
  local function has_prefix(prefix)
    for _, mark in ipairs(api.nvim_buf_get_extmarks(bufnr, -1, 0, -1, { details = true })) do
      local details = mark[4]
      if details.virt_text_pos == "inline" and details.virt_text[1][1]:find(prefix, 1, true) then
        expect(
          { 0, 0, false },
          { mark[2], mark[3], details.right_gravity },
          "prefix remains at the start"
        )
        return true
      end
    end
    return false
  end
  assert(has_prefix("❯ "), "inline prompt prefix")
  handle:update({ title = "Search", prompt = "Query: " })
  assert(has_prefix("Query: "), "presentation update refreshes the prefix")
  assert(vim.inspect(api.nvim_win_get_config(winid).title):find("Search", 1, true), "title updates")

  handle:on("change", record(events, "change"))
  for _, event in ipairs({ "TextChangedI", "TextChanged", "TextChangedP" }) do
    api.nvim_exec_autocmds(event, { buffer = bufnr })
  end
  drain()
  expect({}, changed, "seed does not fire an initial change")

  local entered = 0
  api.nvim_create_autocmd("InsertEnter", {
    buffer = bufnr,
    once = true,
    callback = function()
      entered = entered + 1
    end,
  })
  insert_keys("!<Esc>")
  expect(1, entered, "prompt starts in Insert mode")
  expect({ "seed词!" }, contents(bufnr), "typing starts at the end of the default")
  handle:cancel()
  still_closed(handle, bufnr)

  changed, events = {}, {}
  handle = prompt({
    default = "seed",
    join_newlines = "\n",
    on_change = function(value)
      api.nvim_buf_set_lines(api.nvim_win_get_buf(origin), 0, -1, true, { "changed elsewhere" })
      changed[#changed + 1] = value
    end,
  }, record(events, "done"))
  bufnr = api.nvim_get_current_buf()
  watch_terminal(handle, "submit", events)
  handle:on("change", record(events, "change"))
  handle:on("cancel", function()
    error("submit must not emit cancel")
  end)
  for _, event in ipairs({ "TextChangedI", "TextChanged", "TextChangedP" }) do
    api.nvim_buf_set_lines(bufnr, 0, -1, true, { event })
    api.nvim_exec_autocmds(event, { buffer = bufnr })
  end
  drain()
  expect({ "TextChangedP" }, changed, "change callbacks coalesce and read the latest live text")
  api.nvim_exec_autocmds("TextChangedP", { buffer = bufnr })
  drain()
  expect({ "TextChangedP" }, changed, "same-value changes deduplicate")
  api.nvim_buf_set_lines(bufnr, 0, -1, true, { "pending change" })
  api.nvim_exec_autocmds("TextChangedI", { buffer = bufnr })
  request_commit(bufnr)
  request_commit(bufnr)
  drain()
  assert(handle:is_open(), "commit waits for SafeState")
  expect(bufnr, api.nvim_get_current_buf(), "request preserves input focus")
  api.nvim_buf_set_lines(bufnr, 0, -1, true, { " 甲 ", "", "乙 " })
  safe_state(bufnr)
  assert(handle:is_open(), "SafeState schedules the finalizer outside the event")
  wait_for(function()
    return not handle:is_open()
  end, "commit did not settle")
  handle:close()
  drain()
  expect({ "TextChangedP" }, changed, "commit suppresses the queued change")
  expect({
    { "change", arguments("TextChangedP") },
    { "submit", arguments(" 甲 \n\n乙 ") },
    { "close", arguments(" 甲 \n\n乙 ") },
    { "done", arguments(" 甲 \n\n乙 ") },
  }, events, "commit uses the live lines and preserves blank lines and spaces")
  still_closed(handle, bufnr)
  expect(origin, api.nvim_get_current_win(), "commit restores focus")
end

function cases.prompt_cancel_paths()
  for _, route in ipairs({
    "interrupt",
    "escape",
    "normal_escape",
    "normal_q",
    "cancel",
    "close",
    "all",
    "owner",
  }) do
    local origin = api.nvim_get_current_win()
    local owner = route == "owner"
        and api.nvim_open_win(0, false, { win = origin, split = "right" })
      or nil
    local events = {}
    local handle = prompt({
      owner_win = owner,
      esc_behavior = route:find("normal", 1, true) and "normal" or nil,
      default = "cancel me",
    }, record(events, "done"))
    local bufnr = api.nvim_get_current_buf()
    watch_terminal(handle, "cancel", events)
    if route == "interrupt" or route == "escape" then
      insert_keys(route == "interrupt" and "<C-c>" or "<Esc>")
    elseif route == "normal_escape" or route == "normal_q" then
      insert_keys("<Esc>")
      assert(handle:is_open(), "esc_behavior normal leaves the prompt open")
      expect("n", fn.mode(), "native Escape returns to Normal mode")
      keys(route == "normal_escape" and "<Esc>" or "q")
    else
      request_commit(bufnr)
      if route == "all" then
        devon.close_all()
      elseif route == "owner" then
        api.nvim_win_close(owner, true)
      else
        handle[route](handle)
      end
    end
    wait_for(function()
      return #events >= 3
    end, "prompt cancellation did not settle via " .. route)
    handle:cancel()
    drain()
    still_closed(handle, bufnr)
    expect(
      expected_terminal("cancel", arguments(), nil),
      events,
      "cancel exactly once via " .. route
    )
    expect(origin, api.nvim_get_current_win(), "prompt cancel returns to origin")
  end
end

function cases.prompt_debounced_change_can_cancel()
  local handle, bufnr
  local calls, events = {}, {}
  handle = prompt({
    debounce_ms = 15,
    on_change = function(value)
      calls[#calls + 1] = value
      -- A real buffer write and modal teardown are both forbidden by on_lines textlock.
      api.nvim_buf_set_lines(bufnr, 0, -1, true, { "change callback wrote this" })
      handle:cancel()
    end,
  }, record(events, "done"))
  bufnr = api.nvim_get_current_buf()
  watch_terminal(handle, "cancel", events)
  handle:on("change", record(events, "late change"))
  for _, value in ipairs({ "first", "last" }) do
    api.nvim_buf_set_lines(bufnr, 0, -1, true, { value })
    api.nvim_exec_autocmds("TextChangedI", { buffer = bufnr })
  end
  expect({}, calls, "on_change is deferred")
  wait_for(function()
    return #events >= 3
  end, "debounced change did not cancel")
  drain(25)
  expect({ "last" }, calls, "debounce delivers only the final edit")
  expect(
    expected_terminal("cancel", arguments(), nil),
    events,
    "change cancellation stops further change delivery"
  )
  still_closed(handle, bufnr)
end

function cases.prompt_external_close_and_chaining()
  local origin = api.nvim_get_current_win()
  local alternate = api.nvim_open_win(0, false, { win = origin, split = "right" })
  local first, next_prompt, next_win
  local calls = 0
  first = prompt({ default = "first" }, function(value)
    expect(nil, value, "native close cancels")
    expect(false, first:is_open(), "first prompt settled")
    expect(origin, api.nvim_get_current_win(), "origin restored before opening the follow-up")
    calls = calls + 1
    next_prompt = prompt({ default = "second" }, function() end)
    next_win = api.nvim_get_current_win()
  end)
  local native = api.nvim_get_current_win()
  api.nvim_set_current_win(alternate)
  api.nvim_set_current_win(native)
  api.nvim_win_close(native, true)
  wait_for(function()
    return next_prompt ~= nil
  end, "native close did not deliver done")
  expect(1, calls, "external close delivered once")
  expect(next_win, api.nvim_get_current_win(), "chained prompt retains focus")
  next_prompt:cancel()
  api.nvim_win_close(alternate, true)
end

function cases.modals_settle_after_nonnested_native_close()
  for _, kind in ipairs({ "prompt", "confirm" }) do
    for _, route in ipairs({ "focused", "background", "redirect", "close_all" }) do
      local origin = api.nvim_get_current_win()
      local alternate = api.nvim_open_win(0, false, { win = origin, split = "right" })
      local chosen = api.nvim_open_win(0, false, { win = origin, split = "below" })
      local events = {}
      local open = kind == "prompt" and prompt or confirm
      local handle =
        open({ title = "Native close", client = "native-close" }, record(events, "done"))
      local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
      local target = route == "background" and alternate or route == "redirect" and chosen or origin
      handle:on("cancel", function()
        expect(false, api.nvim_buf_is_valid(bufnr), "cancel runs after the scratch is reclaimed")
        expect(target, api.nvim_get_current_win(), "cancel runs after eligible focus restoration")
        record(events, "cancel")()
      end)
      handle:on("close", record(events, "close"))
      handle:on(kind == "prompt" and "submit" or "confirm", record(events, "unexpected outcome"))
      api.nvim_set_current_win(alternate)
      if route ~= "background" then
        api.nvim_set_current_win(winid)
      end

      local closed = 0
      local observer = api.nvim_create_autocmd("WinClosed", {
        pattern = tostring(winid),
        callback = function()
          closed = closed + 1
        end,
      })
      api.nvim_create_autocmd("User", {
        pattern = "DevonCloseModal",
        once = true,
        callback = function()
          api.nvim_win_close(winid, true)
          if route == "redirect" then
            api.nvim_set_current_win(chosen)
          end
        end,
      })
      api.nvim_exec_autocmds("User", { pattern = "DevonCloseModal" })
      expect(false, api.nvim_win_is_valid(winid), "the User autocmd closes the native window")
      expect(0, closed, "the non-nested host suppresses WinClosed")
      api.nvim_del_autocmd(observer)
      if route == "close_all" then
        handle:cancel()
        devon.close_all({ client = "native-close" })
      end
      wait_for(function()
        return #events >= 3
      end, "native window loss did not settle " .. kind .. " via " .. route)
      handle:cancel()
      handle:close()
      devon.close_all({ client = "native-close" })
      drain()
      still_closed(handle, bufnr)
      local result
      if kind == "confirm" then
        result = false
      end
      expect(expected_terminal("cancel", arguments(), result), events, "native close settles once")
      api.nvim_set_current_win(origin)
      api.nvim_win_close(chosen, true)
      api.nvim_win_close(alternate, true)
    end
  end
end

function cases.modals_settle_after_nonnested_close_with_shared_scratch()
  for _, kind in ipairs({ "prompt", "confirm" }) do
    for _, route in ipairs({ "observe", "safe_state", "cancel", "close_all" }) do
      local origin = api.nvim_get_current_win()
      local alternate = api.nvim_open_win(0, false, { win = origin, split = "right" })
      local group = api.nvim_create_augroup("DevonTestSharedModalHost", { clear = true })
      local winid
      local host_event = route == "safe_state" and "CursorHold" or "User"
      api.nvim_create_autocmd(host_event, {
        group = group,
        pattern = "DevonCloseSharedModal",
        once = true,
        callback = function()
          api.nvim_win_close(winid, true)
        end,
      })

      local events = {}
      local open = kind == "prompt" and prompt or confirm
      local handle =
        open({ title = "Shared modal", client = "shared-modal" }, record(events, "done"))
      winid = api.nvim_get_current_win()
      local bufnr = api.nvim_get_current_buf()
      local mirror = api.nvim_open_win(bufnr, false, {
        relative = "editor",
        row = 1,
        col = 1,
        height = 2,
        width = 20,
        border = "none",
      })
      handle:on("cancel", function()
        expect(
          false,
          api.nvim_buf_is_valid(bufnr),
          "shared scratch is reclaimed before cancellation"
        )
        expect(origin, api.nvim_get_current_win(), "shared scratch close restores eligible focus")
        record(events, "cancel")()
      end)
      handle:on("close", record(events, "close"))
      api.nvim_set_current_win(alternate)
      api.nvim_set_current_win(winid)
      api.nvim_exec_autocmds(host_event, {
        pattern = "DevonCloseSharedModal",
        group = route ~= "observe" and group or nil,
      })
      api.nvim_del_augroup_by_id(group)
      expect(false, api.nvim_win_is_valid(winid), "the original float closes")
      expect(true, api.nvim_buf_is_valid(bufnr), "the mirror prevents native buffer detach")
      if route == "safe_state" then
        -- The interactive input loop delivers this after the host callback unwinds.
        api.nvim_exec_autocmds("SafeState", {})
      elseif route == "cancel" then
        handle:cancel()
      elseif route == "close_all" then
        devon.close_all({ client = "shared-modal" })
      end
      wait_for(function()
        return #events >= 3
      end, "shared " .. kind .. " did not settle via " .. route)
      handle:cancel()
      devon.close_all({ client = "shared-modal" })
      drain()
      still_closed(handle, bufnr)
      local result
      if kind == "confirm" then
        result = false
      end
      expect(expected_terminal("cancel", arguments(), result), events, "shared modal settles once")
      if api.nvim_win_is_valid(mirror) then
        api.nvim_win_close(mirror, true)
      end
      api.nvim_win_close(alternate, true)
    end
  end
end

function cases.prompt_pending_commit_can_lose_focus()
  local origin = api.nvim_get_current_win()
  local other = api.nvim_open_win(0, false, { win = origin, split = "right" })
  local events = {}
  local handle = prompt({ default = "pending" }, record(events, "done"))
  local bufnr = api.nvim_get_current_buf()
  watch_terminal(handle, "cancel", events)
  handle:on("submit", record(events, "unexpected submit"))
  request_commit(bufnr)
  api.nvim_set_current_win(other)
  wait_for(function()
    return #events == 3
  end, "background commit cancellation did not settle")
  still_closed(handle, bufnr)
  expect(
    expected_terminal("cancel", arguments(), nil),
    events,
    "focus loss cancels a pending commit"
  )
  expect(other, api.nvim_get_current_win(), "background settlement preserves the chosen window")
  api.nvim_win_close(other, true)
end

function cases.prompt_pending_commit_observes_owner_loss_from_host_safe_state()
  local origin, origin_buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local owner = api.nvim_open_win(0, false, { win = origin, split = "right" })
  local events = {}
  local handle = prompt({ owner_win = owner, default = "pending" }, record(events, "done"))
  local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
  watch_terminal(handle, "cancel", events)
  handle:on("submit", record(events, "unexpected submit"))
  local native_events = 0
  local group = api.nvim_create_augroup("DevonTestOwnerLoss", { clear = true })
  api.nvim_create_autocmd("WinClosed", {
    group = group,
    pattern = tostring(owner),
    callback = function()
      native_events = native_events + 1
    end,
  })
  api.nvim_create_autocmd("WinLeave", {
    group = group,
    buffer = bufnr,
    callback = function()
      native_events = native_events + 1
    end,
  })
  api.nvim_create_autocmd("User", {
    group = group,
    pattern = "DevonLosePromptOwner",
    once = true,
    callback = function()
      api.nvim_win_close(owner, true)
      api.nvim_set_current_win(origin)
    end,
  })

  request_commit(bufnr)
  api.nvim_exec_autocmds("User", { pattern = "DevonLosePromptOwner" })
  expect(0, native_events, "the host suppresses WinClosed and WinLeave")
  expect(origin_buf, api.nvim_get_current_buf(), "the next SafeState belongs to the host")
  expect(false, api.nvim_win_is_valid(owner), "the explicit owner was closed")
  safe_state(origin_buf)
  wait_for(function()
    return #events >= 3
  end, "the host SafeState did not settle the orphaned commit")
  drain()
  expect(expected_terminal("cancel", arguments(), nil), events, "owner loss cancels exactly once")
  still_closed(handle, bufnr)
  expect(false, api.nvim_win_is_valid(winid), "the orphaned float is reclaimed")
  expect(origin, api.nvim_get_current_win(), "settlement preserves the host's chosen focus")
  api.nvim_del_augroup_by_id(group)
end

local function ordinary_buffer()
  local bufnr = api.nvim_create_buf(false, false)
  local rows = {}
  for row = 1, 35 do
    rows[row] = ("row %02d"):format(row)
  end
  api.nvim_buf_set_lines(bufnr, 0, -1, true, rows)
  vim.bo[bufnr].modified = false
  return bufnr
end

local function view(winid, lnum)
  return api.nvim_win_call(winid, function()
    if lnum then
      fn.winrestview({ lnum = lnum, topline = lnum - 2, col = 2 })
    end
    return fn.winsaveview()
  end)
end

local function pane_fixture(settings)
  settings = settings or {}
  local original = ordinary_buffer()
  local origin = api.nvim_get_current_win()
  local stats = { attached = 0, detached = 0, destroyed = 0, acted = 0 }
  local ns, writer = api.nvim_create_namespace(""), nil
  local widget = {}
  function widget._can_attach(info)
    return info.role ~= "code" and info.attachment == "lent_display", writer
  end
  function widget:attach(ctx)
    stats.attached = stats.attached + 1
    if not self.skip_writer then
      writer = buf.attach(ctx.bufnr, ctx.attachment, { ns = ns })
    end
    ctx.on_dispose(function()
      buf.detach(ctx.bufnr, writer)
      writer = nil
    end)
    if self.on_attach then
      self.on_attach()
    end
  end
  function widget:detach()
    stats.detached = stats.detached + 1
  end
  function widget:destroy()
    stats.destroyed = stats.destroyed + 1
  end

  local primary = {
    name = "rows",
    bufnr = original,
    title = "Rows",
    role = settings.role,
    attachment = settings.attachment,
    widget = not settings.role and not settings.attachment and widget or nil,
    actions = {
      {
        key = "zX",
        desc = "Inspect",
        fn = function()
          stats.acted = stats.acted + 1
        end,
      },
    },
  }
  local layout = devon.layout.new({
    mode = "float",
    orientation = "single",
    client = "layout",
    panes = {
      primary,
      { name = "other", bufnr = original, role = settings.role, attachment = settings.attachment },
    },
    close_keys = { "q" },
    on_pane_rebind = settings.on_pane_rebind,
  })
  assert(layout:open())
  local pane = layout:pane("rows")
  local winid = assert(pane:winid())
  return {
    layout = layout,
    pane = pane,
    state = pane._pane,
    winid = winid,
    origin = origin,
    original = original,
    widget = widget,
    stats = stats,
    destroy = function()
      layout:destroy()
      api.nvim_buf_delete(original, { force = true })
    end,
  }
end

function cases.modals_cancel_when_host_suppresses_owner_close()
  for _, route in ipairs({ "prompt", "embedded", "confirm", "enter" }) do
    local host = api.nvim_get_current_win()
    local owner = api.nvim_open_win(0, false, { win = host, split = "right" })
    local f = route == "embedded" and pane_fixture() or nil
    local is_confirm = route == "confirm" or route == "enter"
    local events = {}
    local open = is_confirm and confirm or prompt
    local handle =
      open({ title = "Owner", owner_win = owner, pane = f and f.pane }, record(events, "done"))
    local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
    watch_terminal(handle, "cancel", events)
    handle:on(is_confirm and "confirm" or "submit", record(events, "unexpected outcome"))
    if is_confirm then
      keys("l")
    end
    api.nvim_create_autocmd("User", {
      pattern = "DevonHostClosesOwner",
      once = true,
      callback = function()
        api.nvim_win_close(owner, true)
      end,
    })
    api.nvim_exec_autocmds("User", { pattern = "DevonHostClosesOwner" })
    if route == "enter" then
      -- Enter can precede the scheduled ownership check.
      mapping(bufnr, "<CR>").callback()
    else
      safe_state(bufnr)
    end
    wait_for(function()
      return #events >= 3
    end, "owner loss did not cancel " .. route)
    drain()
    local result
    if is_confirm then
      result = false
    end
    expect(expected_terminal("cancel", arguments(), result), events, "owner loss via " .. route)
    still_closed(handle, bufnr)
    if f then
      expect(f.original, api.nvim_win_get_buf(winid), "owner loss restores the embedded pane")
      f.destroy()
    else
      expect(false, api.nvim_win_is_valid(winid), "orphaned modal float is reclaimed")
    end
  end
end

function cases.modals_release_a_float_repurposed_by_the_host()
  for _, open in ipairs({ prompt, confirm }) do
    for _, route in ipairs({ "direct", "suppressed", "cancel" }) do
      local events = {}
      local next_buf = ordinary_buffer()
      local handle = open({ title = "Redirect" }, record(events, "done"))
      local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
      watch_terminal(handle, "cancel", events)
      local saved
      local function repurpose()
        vim.wo[winid].winfixbuf = false
        api.nvim_win_set_buf(winid, next_buf)
        if route == "cancel" then
          api.nvim_win_set_config(winid, { title = "Host", footer = "Status" })
        end
        saved = view(winid, 8)
      end
      if route == "direct" then
        repurpose()
      else
        api.nvim_create_autocmd("User", {
          pattern = "DevonHostRepurposesFloat",
          once = true,
          callback = repurpose,
        })
        api.nvim_exec_autocmds("User", { pattern = "DevonHostRepurposesFloat" })
      end
      if route == "cancel" then
        handle:cancel()
      end
      safe_state(next_buf)
      wait_for(function()
        return #events >= 3
      end, "buffer replacement did not settle the modal")
      drain()
      local result
      if open == confirm then
        result = false
      end
      expect(expected_terminal("cancel", arguments(), result), events, "replacement via " .. route)
      still_closed(handle, bufnr)
      expect(winid, api.nvim_get_current_win(), "preserve the new occupant's focus")
      expect(next_buf, api.nvim_win_get_buf(winid), "preserve the replacement buffer")
      expect(saved, view(winid), "preserve the replacement view")
      local config = api.nvim_win_get_config(winid)
      if route == "cancel" then
        expect("Host", config.title[1][1], "preserve the host title")
        expect("Status", config.footer[1][1], "preserve the host footer")
      else
        expect(nil, config.title, "remove the old modal title")
      end
      api.nvim_win_close(winid, true)
      api.nvim_buf_delete(next_buf, { force = true })
    end
  end
end

function cases.modals_leave_focus_visible_when_the_recorded_origin_is_hidden()
  for _, kind in ipairs({ "prompt", "confirm", "embedded" }) do
    for _, route in ipairs({
      "cancel",
      "external",
      "external_from_host",
      "background",
      "suppressed",
    }) do
      local host = api.nvim_get_current_win()
      local f = kind == "embedded" and pane_fixture()
      local origin = api.nvim_open_win(api.nvim_win_get_buf(host), true, {
        relative = "editor",
        row = 1,
        col = 1,
        width = 18,
        height = 2,
        border = "none",
      })
      local events, focused = {}, {}
      local function observe(name)
        return function(...)
          local winid = api.nvim_get_current_win()
          focused[#focused + 1] = { winid, api.nvim_win_get_config(winid).hide == true }
          record(events, name)(...)
        end
      end
      local open = kind == "confirm" and confirm or prompt
      local handle =
        open({ title = "Focus", owner_win = host, pane = f and f.pane or nil }, observe("done"))
      handle:on("cancel", observe("cancel"))
      handle:on("close", observe("close"))
      local modal = api.nvim_get_current_win()
      api.nvim_win_set_config(origin, { hide = true })
      if route == "external_from_host" then
        api.nvim_set_current_win(host)
        api.nvim_set_current_win(modal)
      elseif route == "background" then
        api.nvim_set_current_win(host)
      end
      if route == "cancel" then
        handle:cancel()
      elseif route == "suppressed" then
        api.nvim_create_autocmd("User", {
          pattern = "DevonTestCloseWithHiddenOrigin",
          once = true,
          callback = function()
            api.nvim_win_close(modal, true)
          end,
        })
        api.nvim_exec_autocmds("User", { pattern = "DevonTestCloseWithHiddenOrigin" })
        safe_state(api.nvim_get_current_buf())
      else
        api.nvim_win_close(modal, true)
      end
      wait_for(function()
        return #events >= 3
      end, "no terminal callbacks after " .. kind .. " " .. route)
      local value
      if kind == "confirm" then
        value = false
      end
      expect(expected_terminal("cancel", arguments(), value), events, kind .. " " .. route)
      local target = f and route == "cancel" and modal or host
      expect(
        { { target, false }, { target, false }, { target, false } },
        focused,
        kind .. " callback focus after " .. route
      )
      expect(true, api.nvim_win_get_config(origin).hide, "leave the host's origin hidden")
      api.nvim_win_close(origin, true)
      if f then
        f.destroy()
      end
    end
  end
end

local function expect_restored(f, saved)
  expect(f.original, api.nvim_win_get_buf(f.winid), "original buffer restored")
  expect("lent_display", f.state.attachment, "original attachment restored")
  assert(rawequal(f.widget, f.state.widget), "original widget restored")
  expect(2, f.stats.attached, "widget reattaches once")
  expect(1, f.stats.detached, "original widget only suspended once")
  expect(nil, f.state.lease, "lease cleared")
  expect(1, mapping(f.original, "zX").buffer, "pane actions restored")
  expect(1, mapping(f.original, "q").buffer, "layout close key restored")
  expect(saved, view(f.winid), "original pane view restored")
end

function cases.prompt_embedded_commit_rechecks_focus_after_safe_state()
  local f = pane_fixture()
  local saved = view(f.winid, 20)
  local destination = api.nvim_open_win(0, false, { win = f.origin, split = "right" })
  api.nvim_set_current_win(f.origin)
  local events = {}
  local handle = prompt({ pane = f.pane, default = "pending" }, record(events, "done"))
  local temp = api.nvim_get_current_buf()
  watch_terminal(handle, "cancel", events)
  handle:on("submit", record(events, "submit"))
  request_commit(temp)
  safe_state(temp)
  assert(handle:is_open(), "SafeState queued the commit without settling")
  api.nvim_set_current_win(destination)
  wait_for(function()
    return #events >= 3
  end, "commit after focus loss did not settle")
  drain()
  expect(
    expected_terminal("cancel", arguments(), nil),
    events,
    "focus loss cancels the queued commit"
  )
  expect(destination, api.nvim_get_current_win(), "settlement preserves destination focus")
  still_closed(handle, temp)
  expect(f.original, api.nvim_get_current_buf(), "the destination shares the restored buffer")
  expect({}, mapping(f.original, "q"), "the ordinary window keeps native recording")
  expect({}, mapping(f.original, "zX"), "the ordinary window has no pane action")
  api.nvim_set_current_win(f.winid)
  expect_restored(f, saved)
  api.nvim_win_close(destination, true)
  f.destroy()
end

function cases.prompt_embedded_commit_rechecks_owner_after_release()
  local f = pane_fixture()
  local saved = view(f.winid, 20)
  local owner = api.nvim_open_win(0, false, { win = f.origin, split = "right" })
  api.nvim_set_current_win(f.origin)
  local events = {}
  local handle =
    prompt({ pane = f.pane, owner_win = owner, default = "pending" }, record(events, "done"))
  local temp = api.nvim_get_current_buf()
  watch_terminal(handle, "cancel", events)
  handle:on("submit", record(events, "submit"))
  api.nvim_create_autocmd("BufEnter", {
    buffer = f.original,
    once = true,
    nested = true,
    callback = function()
      api.nvim_win_close(owner, true)
    end,
  })
  request_commit(temp)
  safe_state(temp)
  wait_for(function()
    return #events >= 3
  end, "commit with invalidated owner did not settle")
  drain()
  expect(false, api.nvim_win_is_valid(owner), "owner closed during the release swap")
  expect(
    expected_terminal("cancel", arguments(), nil),
    events,
    "owner loss cancels the queued commit"
  )
  expect(f.origin, api.nvim_get_current_win(), "release restores focus to the live origin")
  still_closed(handle, temp)
  expect_restored(f, saved)
  f.destroy()
end

function cases.prompt_float_commit_rechecks_owner_after_teardown()
  for _, event in ipairs({ "WinClosed", "BufWipeout" }) do
    local origin = api.nvim_get_current_win()
    local owner = api.nvim_open_win(0, false, { win = origin, split = "right" })
    local events = {}
    local handle = prompt({ owner_win = owner, default = "pending" }, record(events, "done"))
    local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
    handle:on("cancel", function()
      expect(false, api.nvim_win_is_valid(owner), "owner is gone before cancellation")
      expect(false, api.nvim_win_is_valid(winid), "float is gone before cancellation")
      expect(false, api.nvim_buf_is_valid(bufnr), "scratch is gone before cancellation")
      expect(origin, api.nvim_get_current_win(), "eligible origin has focus before cancellation")
      record(events, "cancel")()
    end)
    handle:on("close", record(events, "close"))
    handle:on("submit", record(events, "submit"))
    local hook = {
      once = true,
      callback = function()
        api.nvim_win_close(owner, true)
      end,
    }
    if event == "WinClosed" then
      hook.pattern = tostring(winid)
    else
      hook.buffer = bufnr
    end
    api.nvim_create_autocmd(event, hook)

    request_commit(bufnr)
    safe_state(bufnr)
    wait_for(function()
      return #events >= 3
    end, "prompt did not settle after owner loss during " .. event)
    drain()
    still_closed(handle, bufnr)
    expect(false, api.nvim_win_is_valid(owner), "explicit owner closes during " .. event)
    expect(expected_terminal("cancel", arguments(), nil), events, "owner loss cancels the commit")
  end
end

function cases.prompt_takeover_respects_new_user_mappings()
  local f = pane_fixture()
  local done, calls = 0, {}
  local handle = prompt({ pane = f.pane, esc_behavior = "normal" }, function()
    done = done + 1
  end)
  for _, key in ipairs({ "q", "zX" }) do
    vim.keymap.set("n", key, function()
      calls[#calls + 1] = key
    end, { buffer = f.original })
  end
  vim.cmd.stopinsert()
  keys("q")
  wait_for(function()
    return not handle:is_open() and done == 1
  end, "normal q cancels the embedded prompt")
  assert(f.layout:is_open() and f.pane:focus(), "q dismisses only the prompt")
  keys("zXq")
  expect({ "zX", "q" }, calls, "restoring the pane preserves new user mappings")
  expect(0, f.stats.acted, "restoration did not take back the action key")
  assert(f.layout:is_open(), "restoration did not take back the close key")
  f.destroy()
end

function cases.prompt_takeover_respects_native_surfaces()
  for _, submit in ipairs({ false, true }) do
    for _, variant in ipairs({ "before", "during", "title", "footer", "position", "clear", "base" }) do
      local layout = devon.layout.new({
        mode = "float",
        orientation = "single",
        width = 24,
        height = 6,
        border = "single",
        panes = { { name = "entry", title = "Base", footer = "footer" } },
      })
      assert(layout:open())
      local pane = layout:pane("entry")
      local id, original = pane:winid(), pane:bufnr()
      local function surfaces()
        local c = api.nvim_win_get_config(id)
        return {
          title = c.title,
          title_pos = c.title_pos,
          footer = c.footer,
          footer_pos = c.footer_pos,
        }
      end
      local expected = surfaces()
      local function change(update)
        api.nvim_win_set_config(id, update)
        local live = surfaces()
        for _, name in ipairs({ "title", "footer" }) do
          if update[name] ~= nil then
            expected[name], expected[name .. "_pos"] = live[name], live[name .. "_pos"]
          end
        end
      end
      local both = { title = "Host", footer = "User" }
      if variant == "before" then
        change(both)
      elseif variant == "title" then
        change({ title = "Host" })
      elseif variant == "footer" then
        change({ footer = "User" })
      elseif variant == "position" then
        change({
          title = expected.title,
          title_pos = "right",
          footer = expected.footer,
          footer_pos = "left",
        })
      end
      local temporary = variant ~= "before" and variant ~= "during"
      local result
      local handle = prompt(
        { pane = pane, title = temporary and "Filter" or nil, default = "abc" },
        function(value)
          result = { value }
        end
      )
      local temp = pane:bufnr()
      if temporary and variant ~= "title" and variant ~= "position" then
        assert(vim.inspect(surfaces().title):find("Filter", 1, true))
        expect(expected.footer, surfaces().footer, "prompt leaves the other side alone")
      else
        expect(expected, surfaces(), "prompt starts with host surfaces " .. variant)
      end
      if variant == "during" then
        change(both)
      elseif variant == "base" then
        handle:update({ title = "Filter" })
      elseif variant == "clear" then
        change({ title = "", footer = "" })
        handle:update({ title = "Updated" })
      end
      if submit then
        request_commit(temp)
        safe_state(temp)
      else
        handle:cancel()
      end
      wait_for(function()
        return result ~= nil
      end, "embedded prompt completion")
      expect(submit and { "abc" } or {}, result, "prompt input")
      expect(
        { id, id, original },
        { pane:winid(), api.nvim_get_current_win(), pane:bufnr() },
        "original pane"
      )
      expect(expected, surfaces(), "prompt returns host surfaces " .. variant)
      layout:destroy()
    end
  end
end

function cases.prompt_takeover_success_and_close_all()
  for _, route in ipairs({ "submit", "q", "all", "client" }) do
    local f = pane_fixture()
    local saved = view(f.winid, 18)
    local title = api.nvim_win_get_config(f.winid).title
    local events = {}
    local handle, temp
    handle = prompt(
      { pane = f.pane, client = "prompt", title = "Filter", default = " a\n\nb " },
      function(...)
        still_closed(handle, temp)
        expect_restored(f, saved)
        expect(
          title,
          api.nvim_win_get_config(f.winid).title,
          "pane title restored before completion"
        )
        expect(f.winid, api.nvim_get_current_win(), "restored pane keeps focus")
        record(events, "done")(...)
      end
    )
    temp = api.nvim_get_current_buf()
    handle:update({ title = "Query" })
    assert(
      vim.inspect(api.nvim_win_get_config(f.winid).title):find("Query", 1, true),
      "embedded title updates"
    )
    expect(temp, f.pane:bufnr(), "prompt takes over the chosen pane")
    expect(1, f.stats.detached, "mounted widget suspended")
    expect(nil, mapping(f.original, "zX").buffer, "pane actions suspended")
    expect(nil, mapping(f.original, "q").buffer, "layout close keys suspended")
    watch_terminal(handle, route == "submit" and "submit" or "cancel", events)
    if route == "submit" then
      request_commit(temp)
      safe_state(temp)
    elseif route == "q" then
      vim.cmd.stopinsert()
      keys("q")
    elseif route == "client" then
      devon.close_all({ client = "unrelated" })
      assert(handle:is_open(), "unrelated client does not own the prompt")
      devon.close_all({ client = "prompt" })
    else
      devon.close_all()
    end
    wait_for(function()
      return #events >= 3
    end, "embedded prompt did not finish via " .. route)
    assert(f.layout:is_open(), "embedded cancellation preserves caller-lent layout via " .. route)
    if route == "submit" then
      expect(
        expected_terminal("submit", arguments(" a  b "), " a  b "),
        events,
        "submit follows restored pane"
      )
    else
      expect(
        expected_terminal("cancel", arguments(), nil),
        events,
        "embedded cancellation via " .. route
      )
    end
    keys("zX")
    expect(1, f.stats.acted, "restored mapping dispatches")
    f.destroy()
  end
end

function cases.prompt_releases_lost_pane_before_propagating_layout_error()
  local origin = api.nvim_get_current_win()
  local layout = devon.layout.new({
    mode = "float",
    panes = { { name = "rows" } },
    on_close = function()
      error("layout listener failed")
    end,
  })
  assert(layout:open())
  local pane = layout:pane("rows")
  local winid = pane:winid()
  local events, scratch = {}, nil
  local function observe(name)
    return function()
      events[#events + 1] = { name, api.nvim_buf_is_valid(scratch) }
    end
  end
  local handle = prompt({ pane = pane }, observe("done"))
  scratch = api.nvim_win_get_buf(winid)
  handle:on("cancel", observe("cancel"))
  handle:on("close", observe("close"))
  api.nvim_create_autocmd("User", {
    pattern = "DevonTestClosePane",
    once = true,
    callback = function()
      api.nvim_win_close(winid, true)
      api.nvim_set_current_win(origin)
    end,
  })
  api.nvim_exec_autocmds("User", { pattern = "DevonTestClosePane" })
  fails(function()
    handle:cancel()
  end, "layout listener failed")
  drain()
  expect({ { "cancel", false }, { "close", false }, { "done", false } }, events, "cleanup order")
  layout:destroy()
end

function cases.prompt_takeover_preflights_before_allocation()
  for _, surface in ipairs({ "hidden", "closed", "borrowed", "code" }) do
    local f = pane_fixture({
      role = surface == "code" and "code" or nil,
      attachment = surface == "borrowed" and "borrowed_readonly" or nil,
    })
    local pane = surface == "hidden" and f.layout:pane("other") or f.pane
    if surface == "closed" then
      f.layout:close()
    end
    local before = api.nvim_list_bufs()
    fails(function()
      prompt({ pane = pane }, function()
        error("refused creation cannot deliver done")
      end)
    end, (surface == "hidden" or surface == "closed") and "visible" or "display pane")
    expect(before, api.nvim_list_bufs(), "takeover preflight allocates nothing for " .. surface)
    f.destroy()
  end
end

local function watch_temp(f, wrapped)
  local takeover = f.pane._takeover
  f.pane._takeover = function(pane, make, on_lost)
    return takeover(pane, function()
      local temp, reservation = make()
      f.temp = temp
      if wrapped then
        wrapped(f.temp)
      end
      return temp, reservation
    end, on_lost)
  end
end

local function install_successor(bufnr, winid)
  for _, lhs in ipairs({ "q", "zX" }) do
    vim.keymap.set("n", lhs, function() end, { buffer = bufnr, desc = "successor " .. lhs })
  end
  return view(winid, 11)
end

local function expect_loss(f, successor, attachment, saved, writer, borrow)
  expect(nil, f.state.lease, "lost lease is cleared")
  expect(false, api.nvim_buf_is_valid(f.temp), "temporary prompt is gone")
  expect(nil, f.state.widget, "old widget remains detached")
  assert(
    rawequal(f.widget, f.state.suspended_widget),
    "old widget is retained for layout destruction"
  )
  expect(1, f.stats.attached, "no unexpected reattachment")
  expect(successor, api.nvim_win_get_buf(f.winid), "successor buffer survives")
  expect(attachment, f.state.attachment, "successor attachment survives")
  expect(saved, view(f.winid), "successor view survives")
  expect("successor q", mapping(successor, "q").desc, "successor close key survives")
  expect("successor zX", mapping(successor, "zX").desc, "successor action survives")
  local record = buf.record(successor)
  assert(rawequal(writer, record.writer_token), "successor writer stays intact")
  if borrow then
    assert(record.borrow_tokens[borrow], "successor borrow stays intact")
  end
end

function cases.prompt_refused_swap_rolls_back()
  local f = pane_fixture()
  local original_view = view(f.winid, 20)
  watch_temp(f)
  f.state.win.set_buf = function()
    view(f.winid, 8)
    return false
  end
  fails(function()
    prompt({ pane = f.pane }, function()
      error("refused creation cannot deliver done")
    end)
  end, "could not take over")
  expect(false, api.nvim_buf_is_valid(f.temp), "refused swap disposes its scratch")
  expect_restored(f, original_view)
  f.destroy()
end

function cases.prompt_embedded_commit_cancels_on_rebind_writer_loss()
  local compete
  local f = pane_fixture({
    on_pane_rebind = function(name, winid)
      if name == "rows" and compete then
        compete(winid)
      end
    end,
  })
  local other = api.nvim_open_win(f.original, false, { win = f.origin, split = "right" })
  local successor = devon.table.new({
    bufnr = f.original,
    columns = { { id = "label", title = "Label" } },
    show_header = false,
  })
  local rows = {}
  for row, content in ipairs(contents(f.original)) do
    rows[row] = { id = tostring(row), cells = { label = content } }
  end
  successor:render(rows)
  view(f.winid, 20)
  api.nvim_set_current_win(f.origin)
  local events = {}
  local handle = prompt({ pane = f.pane, default = "accepted value" }, record(events, "done"))
  local temp, lease = api.nvim_get_current_buf(), assert(f.state.lease)
  watch_terminal(handle, "cancel", events)
  handle:on("submit", record(events, "submit"))
  local writer, pane_after, other_after
  compete = function(winid)
    expect(f.winid, winid, "callback runs for the restoring pane")
    buf.detach(f.original, assert(buf.record(f.original).writer_token))
    successor:mount(other)
    writer = assert(buf.record(f.original).writer_token)
    pane_after = view(f.winid, 9)
    other_after = view(other, 25)
  end

  request_commit(temp)
  safe_state(temp)
  wait_for(function()
    return #events >= 3
  end, "writer loss during rebind did not settle the prompt")
  drain()
  assert(writer and pane_after and other_after, "on_pane_rebind mounted the competing table")
  expect(expected_terminal("cancel", arguments(), nil), events, "rebind writer loss cancels once")
  still_closed(handle, temp)
  expect(false, lease:release(), "release records writer loss")
  expect(nil, f.state.widget, "the original widget stays detached")
  expect(2, f.stats.detached, "the partial widget context was disposed")
  expect({}, mapping(f.original, "zX"), "the old action stays detached")
  expect(f.winid, api.nvim_get_current_win(), "writer loss preserves the pane focus")
  expect(pane_after, view(f.winid), "writer loss preserves the pane view")
  expect(other_after, view(other), "the competing table retains its view")
  f.layout:destroy()
  expect(1, f.stats.destroyed, "layout destroys the detached widget")
  assert(
    rawequal(writer, buf.record(f.original).writer_token),
    "the competing table keeps its grant"
  )
  successor:destroy()
  api.nvim_win_close(other, true)
  api.nvim_buf_delete(f.original, { force = true })
end

local function prompt_embedded_commit_loses_writer(callback_kind)
  local f = pane_fixture()
  local other = api.nvim_open_win(f.original, false, { win = f.origin, split = "right" })
  view(f.winid, 20)
  api.nvim_set_current_win(f.origin)
  local events = {}
  local handle = prompt({ pane = f.pane, default = "accepted value" }, record(events, "done"))
  local temp, lease = api.nvim_get_current_buf(), assert(f.state.lease)
  watch_terminal(handle, "cancel", events)
  handle:on("submit", record(events, "submit"))

  local writer, other_after, trigger
  local function compete()
    api.nvim_win_call(other, function()
      writer = buf.attach(f.original, "lent_display", { ns = api.nvim_create_namespace("") })
      other_after = view(other, 25)
    end)
    local callback = mapping(f.original, "zX").callback
    if callback then
      callback()
    end
    return true
  end
  f.widget._can_attach = nil
  f.widget.skip_writer = true
  if callback_kind == "User" then
    api.nvim_create_autocmd("User", {
      pattern = "DevonPromptCompetitor",
      once = true,
      callback = compete,
    })
    f.widget.on_attach = function()
      api.nvim_exec_autocmds("User", { pattern = "DevonPromptCompetitor" })
    end
  else
    trigger = api.nvim_create_buf(false, true)
    assert(api.nvim_buf_attach(trigger, false, { on_lines = compete }))
    f.widget.on_attach = function()
      api.nvim_buf_set_lines(trigger, 0, -1, true, { "host buffer update" })
    end
  end

  request_commit(temp)
  safe_state(temp)
  wait_for(function()
    return #events >= 3
  end, "writer loss during attach did not settle the prompt")
  drain()
  assert(writer and other_after, callback_kind .. " consumer acquired its own grant")
  expect(expected_terminal("cancel", arguments(), nil), events, "foreign writer cancels once")
  still_closed(handle, temp)
  expect(false, lease:release(), "release records writer loss")
  expect(nil, f.state.widget, "the original widget stays detached")
  expect(2, f.stats.detached, "the partial widget context was disposed")
  expect({}, mapping(f.original, "zX"), "the old action stays detached")
  expect(0, f.stats.acted, "the old action cannot dispatch")
  expect(other_after, view(other), "the competing consumer retains its cursor and view")
  f.layout:destroy()
  expect(1, f.stats.destroyed, "layout destroys the detached widget")
  assert(rawequal(writer, buf.record(f.original).writer_token), "the exact grant survives")
  buf.detach(f.original, writer)
  api.nvim_win_close(other, true)
  api.nvim_buf_delete(f.original, { force = true })
  if trigger then
    api.nvim_buf_delete(trigger, { force = true })
  end
end

function cases.prompt_embedded_commit_cancels_on_host_writer_loss()
  prompt_embedded_commit_loses_writer("User")
  prompt_embedded_commit_loses_writer("on_lines")
end

function cases.prompt_embedded_loss_during_initial_swap_or_submission()
  for _, stage in ipairs({ "initial", "release" }) do
    for _, kind in
      ipairs(
        stage == "initial" and { "readonly", "redirect" } or { "readonly", "redirect", "writer" }
      )
    do
      local f = pane_fixture()
      view(f.winid, 20)
      local target = kind == "redirect" and ordinary_buffer() or f.original
      local namespace = api.nvim_create_namespace("")
      local attachment = kind == "writer" and "lent_display" or "borrowed_readonly"
      local writer, borrow, successor_view, has_read
      if kind == "redirect" then
        writer = buf.attach(target, "lent_display", { ns = namespace })
      end
      local function successor()
        if kind == "redirect" then
          api.nvim_win_set_buf(f.winid, target)
        elseif kind == "writer" then
          writer = buf.attach(target, attachment, { ns = namespace })
        else
          borrow = buf.attach(target, attachment, { ns = namespace })
        end
        successor_view = install_successor(target, f.winid)
      end
      local function on_enter(bufnr)
        api.nvim_create_autocmd(
          "BufEnter",
          { buffer = bufnr, once = true, nested = true, callback = successor }
        )
      end
      if stage == "initial" then
        if kind == "readonly" then
          f.state.win.set_buf = function()
            successor()
            return false
          end
        end
        watch_temp(f, kind == "redirect" and on_enter or nil)
        fails(function()
          prompt({ pane = f.pane }, function()
            error("refused creation cannot deliver done")
          end)
        end, "could not take over")
      else
        local events = {}
        local handle = prompt({ pane = f.pane, default = "accepted value" }, record(events, "done"))
        f.temp = api.nvim_get_current_buf()
        handle:on("submit", record(events, "submit"))
        handle:on("cancel", function(...)
          still_closed(handle, f.temp)
          expect_loss(f, target, attachment, successor_view, writer, borrow)
          expect(f.winid, api.nvim_get_current_win(), "release loss preserves current focus")
          record(events, "cancel")(...)
        end)
        handle:on("close", record(events, "close"))
        on_enter(f.original)
        request_commit(f.temp)
        local get_lines = api.nvim_buf_get_lines
        api.nvim_buf_get_lines = function(bufnr, ...)
          local lines = get_lines(bufnr, ...)
          if bufnr == f.temp then
            has_read = lines[1] == "accepted value"
          end
          return lines
        end
        local ok, err = pcall(function()
          safe_state(f.temp)
          wait_for(function()
            return #events >= 3
          end, "release loss did not deliver completion")
        end)
        api.nvim_buf_get_lines = get_lines
        if not ok then
          error(err, 0)
        end
        assert(has_read, "submission reads the accepted value before release")
        handle:close()
        drain()
        expect(
          expected_terminal("cancel", arguments(), nil),
          events,
          "loss wins over a provisional submit"
        )
      end
      expect_loss(f, target, attachment, successor_view, writer, borrow)
      f.layout:destroy()
      expect(1, f.stats.destroyed, "layout destroys the suspended widget")
      if writer or borrow then
        buf.detach(target, writer or borrow)
      end
      if target ~= f.original then
        api.nvim_buf_delete(target, { force = true })
      end
      api.nvim_buf_delete(f.original, { force = true })
    end
  end
end

local attached =
  dofile(vim.fs.dirname(fn.fnamemodify(arg[0], ":p")) .. "/helpers/attached_ui.lua").run

function cases.prompt_title_across_relayout()
  attached(function(ui)
    local function resize(cols)
      ui.resize(cols, cols == 132 and 42 or cols == 120 and 40 or 24)
    end
    for _, variant in ipairs({
      "base",
      "update",
      "title",
      "footer",
      "clear_title",
      "clear_footer",
      "pane",
    }) do
      local first = variant == "update" and 80 or 120
      resize(first)
      ui.exec([[
        local api, d = vim.api, require("devon")
        form = d.layout.new({mode="float", orientation="auto", border="single",
          panes={{name="entry",title="Base",footer="Bottom"},{name="detail"}}})
        assert(form:open() and form:focus("entry"))
        pane = form:pane("entry")
        id, original, result = pane:winid(), pane:bufnr(), nil
        input = d.prompt({pane=pane, title="Filter", default="draft"}, function(value)
          assert(result == nil)
          result = {value}
        end)
        function labels()
          local cfg = api.nvim_win_get_config(id)
          local function label(item)
            return item and item[1] and item[1][1] or ""
          end
          return {label(cfg.title), label(cfg.footer)}
        end
      ]])
      ui.eventually("embedded input", [[return {vim.fn.mode()=="i"}]])
      expect({ "Filter", "Bottom" }, ui.exec("return labels()"), variant)
      local active, base, footer = "Filter", "Base", "Bottom"
      if variant == "update" then
        active = "Updated"
        ui.exec([[input:update({title="Updated"})]])
      elseif variant == "pane" then
        active, base = "New", "New"
        ui.exec([[pane:set_chrome("left", {"New"})]])
      elseif variant ~= "base" then
        local side = variant:match("title$") and "title" or "footer"
        local value = variant:match("^clear") and "" or "Host"
        ui.exec(
          [[local side, value = ...; vim.api.nvim_win_set_config(id, {[side]=value})]],
          side,
          value
        )
        if side == "title" then
          active, base = value, value
        else
          footer = value
        end
      end
      for _, cols in ipairs(first == 120 and { 132, 80, 120 } or { 120, 80 }) do
        resize(cols)
        ui.eventually(
          "orientation at " .. cols,
          [[
          local cols = ...
          return {vim.o.columns == cols and form:orientation() == (cols == 80 and "vertical" or "horizontal")}
        ]],
          cols
        )
        expect(
          { active, footer },
          ui.exec([[
          assert(input:is_open() and pane:winid()==id and vim.api.nvim_get_current_win()==id)
          return labels()
        ]]),
          variant .. " at " .. cols
        )
      end
      local submit = variant == "base" or variant == "footer" or variant == "clear_title"
      ui.input(submit and "<CR>" or "<Esc>")
      ui.eventually("prompt released", [[return {result ~= nil}]])
      expect(
        { base, footer },
        ui.exec(
          [[
        local submit = ...
        assert(result[1] == (submit and "draft" or nil))
        assert(pane:winid()==id and vim.api.nvim_get_current_win()==id and pane:bufnr()==original)
        local final = labels()
        form:destroy()
        return final
      ]],
          submit
        ),
        variant .. " restored"
      )
    end
  end)
end

function cases.prompt_cancel_during_insert_enter()
  for _, embedded in ipairs({ false, true }) do
    for _, route in ipairs({
      "client",
      "direct",
      "burst",
      "stable",
      "redirect",
      "insert",
      "nested_enter",
      "nested_enter_dynamic",
      "nested_enter_read",
      "nested_exit",
      "nested_exit_read",
      "nested_exit_queued",
      "nested_exit_only_read",
    }) do
      attached(function(ui)
        ui.exec(
          [[
          api,d=vim.api,require("devon")
          host=api.nvim_get_current_win()
          api.nvim_buf_set_lines(0,0,-1,false,{"line1","line2"})
          api.nvim_win_set_cursor(host,{1,0})
          if ... then
            form=d.layout.new({mode="float",panes={{name="entry"}}})
            assert(form:open())
            api.nvim_set_current_win(host)
          end
          results={}
          ]],
          embedded
        )
        if route == "insert" then
          ui.input("i")
          ui.eventually("host insert", "return {vim.fn.mode()=='i'}")
        end
        ui.exec(
          [[
          local route=...
          if route=="redirect" then
            other=api.nvim_open_win(api.nvim_create_buf(false,true),false,{split="right",win=host})
          end
          observers=vim.on_key()
          if route=="nested_enter" or route=="nested_enter_read" then
            vim.o.eventignore="SafeState,ModeChanged"
          end
          if route~="stable" and route~="insert" and not route:match("^nested_exit") then
            api.nvim_create_autocmd("InsertEnter",{once=true,callback=function()
              assert(vim.fn.mode()=="n")
              if route=="redirect" then api.nvim_set_current_win(other) end
              if route=="direct" then h:cancel() else d.close_all({client="draft"}) end
              if route=="burst" then h:cancel(); vim.wait(5) end
              if route=="nested_enter_dynamic" then vim.o.eventignore="SafeState,ModeChanged" end
              if route:match("^nested_enter") then vim.wait(10) end
              if route=="nested_enter_read" then vim.fn.getchar(0) end
            end})
          end
          local function open()
            h=d.prompt({client="draft",default="draft",pane=form and form:pane("entry")},
              function(v) results[#results+1]=tostring(v) end)
            b=api.nvim_get_current_buf()
          end
          if route=="burst" then vim.keymap.set("n","<F4>",open,{buffer=true}) else open() end
          ]],
          route
        )
        if route == "burst" then
          ui.input("<F4>j")
        elseif route:match("^nested_exit") then
          ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
          ui.exec(
            [[
            local route=...
            vim.o.eventignore="SafeState,ModeChanged,InsertLeave"
            d.close_all({client="draft"})
            if route=="nested_exit_queued" then api.nvim_feedkeys("k","n",false) end
            if route~="nested_exit_only_read" then vim.wait(20) end
            if route:match("read$") then vim.fn.getchar(0) end
            if route=="nested_exit_queued" then assert(vim.fn.getchar(0)==string.byte("k")) end
          ]],
            route
          )
        elseif route == "stable" or route == "insert" then
          ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
          ui.exec("d.close_all({client='draft'})")
        end
        if route:match("^nested") then
          vim.wait(300)
          local ignored = route:match("^nested_enter") and "SafeState,ModeChanged"
            or "SafeState,ModeChanged,InsertLeave"
          expect(
            { { "nil" }, "closed", false, true, ignored },
            ui.exec([[
            return {results,h.phase,api.nvim_buf_is_valid(b),vim.on_key()==observers,vim.o.eventignore}
          ]]),
            route
          )
        end
        ui.eventually("prompt cancelled", "return {#results>0, h.phase}")
        vim.wait(30)
        ui.input("j")
        vim.wait(50)
        local insert = route == "insert"
        local expected_mode = (insert or route == "redirect") and "i" or "n"
        expect(
          {
            { "nil" },
            true,
            false,
            expected_mode,
            insert and "jline1" or "line1",
            expected_mode == "i" and 1 or 2,
          },
          ui.exec([[
          d.close_all({client="draft"})
          return {results,api.nvim_get_current_win()==(other or host),api.nvim_buf_is_valid(b),
            vim.fn.mode(),api.nvim_buf_get_lines(api.nvim_win_get_buf(host),0,1,false)[1],
            api.nvim_win_get_cursor(host)[1]}
          ]]),
          route
        )
      end)
    end
  end
end

function cases.prompt_enter_without_more_input()
  attached(function(ui)
    for _, embedded in ipairs({ false, true }) do
      for _, later in ipairs({ false, true }) do
        ui.exec(
          [[
          local api, d = vim.api, require("devon")
          local pane
          if ... then
            form = d.layout.new({mode="float", panes={{name="entry"}}})
            assert(form:open())
            pane = form:pane("entry")
          end
          results, host = {}, api.nvim_get_current_win()
          if not pane then
            api.nvim_buf_set_lines(0, 0, -1, false, {"one","two"})
            api.nvim_win_set_cursor(host,{1,0})
          end
          input = d.prompt({default="draft", pane=pane},function(value)
            results[#results+1] = { value, api.nvim_get_current_win() == host }
          end)
        ]],
          embedded
        )
        ui.eventually("ready for Enter", [[return {vim.fn.mode()=="i"}]])
        ui.input("<CR>")
        -- Polling the child itself can produce the missing SafeState.
        vim.wait(300)
        if later then
          ui.input("j")
          vim.wait(80)
        end
        expect({ { "draft", true } }, ui.exec("return results"), "Enter settles before later input")
        ui.exec(
          [[
          assert(not input:is_open() and vim.api.nvim_get_current_win() == host)
          if ... and not form then assert(vim.fn.line(".") == 2) end
          if form then form:destroy(); form=nil end
        ]],
          later
        )
      end
    end
  end)
end

function cases.prompt_commit_without_safe_state()
  for _, embedded in ipairs({ false, true }) do
    for _, route in ipairs({
      "chain_native_paste",
      "expr_drain",
      "native_paste",
      "normal_native_paste",
      "paste_read",
      "normal_paste_read",
      "paste_drain",
      "normal_paste_drain",
      "edit_read",
      "normal_edit_read",
      "paste_now",
      "paste_plain",
      "paste_peek",
      "edit",
      "literal_edit",
      "normal_literal_edit",
      "literal_ignore",
      "normal_literal_ignore",
      "normal_empty",
      "normal_read",
      "read",
      "peek",
      "normal_repeat",
      "normal_double",
      "repeat_enter",
      "double",
      "single",
      "all",
      "burst",
      "paste",
      "complete",
      "locked",
      "empty",
      "slow",
      "mapped",
      "revoked",
      "cancel",
      "redirect",
    }) do
      attached(function(ui)
        ui.exec(
          [[
          api,d=vim.api,require("devon")
          host=api.nvim_get_current_win()
          api.nvim_buf_set_lines(0,0,-1,false,{"first","second"})
          if (...) then
            form=d.layout.new({mode="float",panes={{name="entry"}}})
            assert(form:open())
            api.nvim_set_current_win(host)
          end
          results={}
          observers=vim.on_key()
          h=d.prompt({client="draft",default="draft",pane=form and form:pane("entry")},
            function(v)
              api.nvim_put({}, "c", false, false)
              results[#results+1]=tostring(v)
            end)
          b=api.nvim_get_current_buf()
          local route=select(2,...)
          vim.keymap.set("i","<F3>",function()
            vim.wait((route=="slow" or route=="mapped" or route=="revoked") and 100 or 10)
            if route:match("read$") then vim.fn.getchar(0) end
            if route=="expr_drain" then
              assert(vim.fn.getchar(0)==string.byte("k"))
              assert(vim.fn.getchar(0)==0)
              vim.wait(12)
            end
            if route=="peek" then vim.fn.getchar(1) end
            if route=="revoked" then h:cancel() end
            if route:match("literal_") then return "<Ignore>" end
            return route=="mapped" and "more" or ""
          end,{buffer=true,expr=true})
          vim.keymap.set("i","<F4>",function() api.nvim_set_current_win(host) end,{buffer=true})
          vim.keymap.set("i","<F5>",function() vim.wait(10); return "more" end,{buffer=true,expr=true})
          if route:match("native_paste$") then
            local wait = route=="chain_native_paste" and "" or "call wait(10, 0) | "
            vim.keymap.set("i","<F6>",
              "<Cmd>" .. wait .. "call getchar(0) | call wait(12, 0) | " ..
              "call nvim_paste('more', v:false, -1)<CR>",{buffer=true})
            return
          end
          vim.keymap.set("i","<F6>",function()
            vim.wait(10)
            if route:match("_drain$") then
              assert(vim.fn.getchar(0)==string.byte("k"))
              assert(vim.fn.getchar(0)==0)
            elseif route:match("_read$") or route=="paste_now" then
              assert(vim.fn.getchar(0)==0)
            elseif route=="paste_peek" then
              vim.fn.getchar(1)
            end
            if route:find("paste_") or route:find("edit_read") then
              if route~="paste_now" then vim.wait(12) end
            end
            if route:find("paste_") then
              assert(api.nvim_paste("more",false,-1))
            else
              api.nvim_buf_set_text(0,0,5,0,5,{"more"})
            end
            assert(api.nvim_get_current_line()=="draftmore")
          end,{buffer=true})
          ]],
          embedded,
          route
        )
        ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
        local ignored = route:match("^normal_") and "" or route == "all" and "all" or "SafeState"
        ui.exec([[vim.o.eventignore=...]], ignored)
        if route == "paste" then
          ui.rpc("nvim_paste", "中\n\nไทย", true, -1)
        elseif route == "complete" then
          ui.exec([[
            vim.o.completeopt="menuone,noinsert,noselect"
            vim.fn.complete(1,{"draftX","draftY"})
          ]])
          ui.eventually("completion visible", "return {vim.fn.pumvisible()==1}")
          ui.input("<C-n><CR>")
          ui.eventually(
            "accept only",
            "return {vim.fn.pumvisible()==0 and vim.fn.getline(1)=='draftX'}"
          )
          expect(0, ui.exec("return #results"), "accept does not commit")
        end
        local keys = {
          chain_native_paste = "<CR><F3><F6>",
          expr_drain = "<CR><F3>k",
          native_paste = "<CR><F6>",
          normal_native_paste = "<CR><F6>",
          paste_read = "<CR><F6>",
          normal_paste_read = "<CR><F6>",
          paste_drain = "<CR><F6>k",
          normal_paste_drain = "<CR><F6>k",
          edit_read = "<CR><F6>",
          normal_edit_read = "<CR><F6>",
          paste_now = "<CR><F6>",
          paste_plain = "<CR><F6>",
          paste_peek = "<CR><F6>",
          edit = "<CR><F6>",
          literal_edit = "<CR><F3><F6>",
          normal_literal_edit = "<CR><F3><F6>",
          literal_ignore = "<CR><F3><F5>",
          normal_literal_ignore = "<CR><F3><F5>",
          normal_empty = "<CR><F3>",
          normal_read = "<CR><F3>",
          read = "<CR><F3>",
          peek = "<CR><F3>",
          normal_repeat = "<CR><F3><CR>",
          normal_double = "<CR><F3><F3>",
          repeat_enter = "<CR><F3><CR>",
          double = "<CR><F3><F3>",
          single = "<CR>",
          all = "<CR>",
          burst = "<CR>more<CR>",
          complete = "<CR>",
          locked = "<CR><F3>more",
          empty = "<CR><F3>",
          slow = "<CR><F3>",
          mapped = "<CR><F3>",
          revoked = "<CR><F3>",
          paste = "<CR><CR>",
          cancel = "<CR><Esc>",
          redirect = "<CR><F4>",
        }
        ui.input(keys[route])
        local later = keys[route] == "<CR>" or keys[route]:match("^<CR><F[36]>")
        if later then
          -- Let the child drain this batch without another input or RPC.
          vim.wait(300)
          ui.input("j")
        end
        ui.eventually("prompt finished", "return {#results>0, h.phase}")
        local values = {
          chain_native_paste = "draftmore",
          expr_drain = "draft",
          native_paste = "draftmore",
          normal_native_paste = "draftmore",
          paste_read = "draftmore",
          normal_paste_read = "draftmore",
          paste_drain = "draftmore",
          normal_paste_drain = "draftmore",
          edit_read = "draftmore",
          normal_edit_read = "draftmore",
          paste_now = "draftmore",
          paste_plain = "draftmore",
          paste_peek = "draftmore",
          edit = "draftmore",
          literal_edit = "draftmore",
          normal_literal_edit = "draftmore",
          literal_ignore = "draftmore",
          normal_literal_ignore = "draftmore",
          normal_empty = "draft",
          normal_read = "draft",
          read = "draft",
          peek = "draft",
          normal_repeat = "draft",
          normal_double = "draft",
          repeat_enter = "draft",
          double = "draft",
          single = "draft",
          all = "draft",
          burst = "draftmore",
          complete = "draftX",
          locked = "draftmore",
          empty = "draft",
          slow = "draft",
          mapped = "draftmore",
          revoked = "nil",
          paste = "draft中  ไทย",
          cancel = "nil",
          redirect = "nil",
        }
        expect(
          { { values[route] }, ignored, false, true },
          ui.exec([[
            assert(vim.v.errmsg=="",vim.v.errmsg)
            assert(vim.on_key()==observers,"transient input observer was not removed")
            return {results,vim.o.eventignore,api.nvim_buf_is_valid(b),api.nvim_get_current_win()==host}
          ]]),
          route
        )
        if later then
          expect({ 2, "first" }, ui.exec("return {vim.fn.line('.'),vim.fn.getline(1)}"), route)
        end
        ui.exec([[vim.o.eventignore=""; api.nvim_exec_autocmds("SafeState",{})]])
        vim.wait(15)
        expect(1, ui.exec("return #results"), "late SafeState cannot submit twice")
      end)
    end
  end
end

local function modal_cancel_in_expression(read)
  for _, route in ipairs({ "cancel", "revoke", "float", "pane" }) do
    for _, ignored in ipairs({ "SafeState", "" }) do
      attached(function(ui)
        local is_prompt = route == "float" or route == "pane"
        ui.exec(
          [[
          local route,is_prompt,read=...
          api,d=vim.api,require("devon")
          host=api.nvim_get_current_win()
          api.nvim_buf_set_lines(0,0,-1,false,{"first","second"})
          events,observers={},vim.on_key()
          function prepares()
            local count=0
            vim.uv.walk(function(h)
              if h:get_type()=="prepare" and not h:is_closing() then count=count+1 end
            end)
            return count
          end
          initial_prepares=prepares()
          local function emit(kind)
            api.nvim_put({}, "c", false, false)
            table.insert(events,kind)
          end
          if route=="pane" then
            form=d.layout.new({mode="float",panes={{name="entry"}}})
            assert(form:open())
            api.nvim_set_current_win(host)
          end
          local token={
            is_cancelled=function() return revoked==true end,
            on_cancel=function(_,fn)
              notify=fn
              return function() emit("unsub") end
            end,
          }
          local function done(v) emit("done "..tostring(v)) end
          if is_prompt then
            h=d.prompt({client="draft",default="draft",pane=form and form:pane("entry")},done)
          else
            h=d.confirm({client="draft",title="Check",cancel_on=token},done)
          end
          b=api.nvim_get_current_buf()
          h:on("cancel",function() emit("cancel") end)
          h:on("close",function(v) emit("close "..tostring(v)) end)
          h:on(is_prompt and "submit" or "confirm",function() emit("unexpected") end)
          vim.keymap.set(is_prompt and "i" or "n","<F3>",function()
            if route=="cancel" then h:cancel()
            elseif route=="revoke" then revoked=true;notify()
            else d.close_all({client="draft"}) end
            vim.wait(10)
            if read then vim.fn.getchar(0) end
            deferred=not h:is_open() and #events==0 and api.nvim_buf_is_valid(b)
            return ""
          end,{expr=true,buffer=true})
          ]],
          route,
          is_prompt,
          read
        )
        if is_prompt then
          ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
        end
        ui.exec("vim.o.eventignore=...", ignored)
        ui.input(is_prompt and "<F3>" or "l<F3>")
        -- No RPC, explicit cleanup or second input to wake a stranded cancellation.
        vim.wait(500)
        local expected = is_prompt and { "cancel", "close nil", "done nil" }
          or { "cancel", "close false", "done false", "unsub" }
        expect(
          { true, expected, "closed", false, true, true, ignored, true },
          ui.exec([[
            return {deferred,events,h.phase,api.nvim_buf_is_valid(b),
              api.nvim_get_current_win()==host,vim.on_key()==observers,vim.o.eventignore,prepares()==initial_prepares}
          ]]),
          route
        )
        ui.input("j")
        ui.eventually("host owns j", "return {vim.fn.line('.')==2}")
        ui.exec([[
          vim.o.eventignore=""
          successor=d.confirm({client="draft",title="Next"},function() end)
          h:cancel()
          if notify then notify() end
          api.nvim_exec_autocmds("SafeState",{})
        ]])
        vim.wait(20)
        expect({ expected, true }, ui.exec("return {events,successor:is_open()}"), "late wake")
        ui.exec([[d.close_all({client="draft"}); assert(not successor:is_open())]])
      end)
    end
  end
end

function cases.modal_cancel_in_expression()
  modal_cancel_in_expression(false)
end

function cases.modal_cancel_after_read()
  modal_cancel_in_expression(true)
end

function cases.modal_close_all_snapshot()
  local failures = {}
  for _, first in ipairs({ "confirm", "prompt" }) do
    for _, second in ipairs({ "confirm", "prompt", "pane" }) do
      for _, route in ipairs({ "client", "direct", "other", "plain", "default" }) do
        attached(function(ui)
          ui.exec(
            [[
            local first, second, route = ...
            local api, d = vim.api, require("devon")
            local owner = api.nvim_get_current_win()
            local form
            if second == "pane" then
              form = d.layout.new({mode="float",panes={{name="entry"}}})
              assert(form:open())
              api.nvim_set_current_win(owner)
            end
            local function open(kind, client, events, reenter)
              local opts = {client=client,owner_win=owner}
              if kind == "confirm" then
                opts.title = client
                opts.cancel_on = {
                  is_cancelled=function() return false end,
                  on_cancel=function() return function() table.insert(events,"off") end end,
                }
              else
                opts.default = "draft"
                if kind == "pane" then opts.pane = form:pane("entry") end
              end
              local new = kind == "confirm" and d.confirm or d.prompt
              local h = new(opts,function(v)
                table.insert(events,"done "..tostring(v))
                if reenter and route ~= "plain" then
                  if second == "confirm" then api.nvim_feedkeys("", "mx", false)
                  else vim.wait(15) end
                end
              end)
              local yes = kind == "confirm" and "confirm" or "submit"
              h:on(yes,function() table.insert(events,yes) end)
              h:on("cancel",function() table.insert(events,"cancel") end)
              h:on("close",function(v) table.insert(events,"close "..tostring(v)) end)
              return h
            end
            a,b={},{}
            x = open(first,"a",a,true)
            y = open(second,route=="other" and "b" or "a",b,false)
            local function cleanup()
              if route=="direct" then x:cancel()
              elseif route=="default" then d.close_all()
              else d.close_all({client="a"}) end
              complete=true
            end
            if second=="confirm" then
              vim.keymap.set("n","<F4>",cleanup,{buffer=true})
            else
              api.nvim_create_autocmd("InsertLeave",{buffer=0,once=true,
                callback=function() vim.schedule(cleanup) end})
            end
          ]],
            first,
            second,
            route
          )
          if second ~= "confirm" then
            ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
          end
          ui.input(second == "confirm" and "l<F4><CR>" or "<CR>")
          ui.eventually("both delivered", "return {complete==true and #a>=3 and #b>=3, {a,b}}")
          local function expected(kind, yes)
            local confirmed = kind == "confirm"
            local value = confirmed and tostring(yes) or yes and "draft" or "nil"
            return {
              yes and (confirmed and "confirm" or "submit") or "cancel",
              "close " .. value,
              "done " .. value,
              confirmed and "off" or nil,
            }
          end
          local actual = ui.exec("x:cancel(); y:cancel(); return {a,b}")
          if
            not vim.deep_equal(
              { expected(first, false), expected(second, route == "direct" or route == "other") },
              actual
            )
          then
            failures[#failures + 1] =
              table.concat({ first, second, route, vim.inspect(actual) }, " ")
          end
        end)
      end
    end
  end
  assert(#failures == 0, table.concat(failures, "\n"))
end

function cases.prompt_close_all_during_release()
  for _, embedded in ipairs({ false, true }) do
    local f = embedded and pane_fixture()
    local events = {}
    local handle = prompt(
      { client = "releasing", pane = f and f.pane or nil, default = "draft" },
      record(events, "done")
    )
    local draft = api.nvim_get_current_buf()
    watch_terminal(handle, "cancel", events)
    handle:on("submit", record(events, "submit"))
    local fired = false
    api.nvim_create_autocmd(f and "BufEnter" or "BufWipeout", {
      buffer = f and f.original or draft,
      once = true,
      callback = function()
        fired = true
        devon.close_all({ client = "releasing" })
      end,
    })
    request_commit(draft)
    safe_state(draft)
    wait_for(function()
      return #events >= 3
    end, "release did not finish")
    assert(fired)
    expect(
      expected_terminal("cancel", arguments(), nil),
      events,
      "close_all still revokes during release"
    )
    still_closed(handle, draft)
    if f then
      f.destroy()
    end
  end
end

function cases.modal_close_all_successors()
  for _, explicit in ipairs({ false, true }) do
    local owner = api.nvim_get_current_win()
    local first_error, successor, events = {}, nil, {}
    local first = confirm({ title = "First", client = "scope" }, function(ok)
      events[#events + 1] = ok
      successor = confirm({ title = "New", client = "scope", owner_win = owner }, function() end)
      if explicit then
        devon.close_all({ client = "scope" })
      end
    end)
    first:on("cancel", function()
      error(first_error, 0)
    end)
    confirm({ title = "Second", client = "scope" }, function(ok)
      events[#events + 1] = ok
      error("second failure")
    end)
    local ok, err = pcall(devon.close_all, { client = "scope" })
    assert(not ok and rawequal(first_error, err), "retain the first error")
    expect({ false, false }, events, "finish both old requests")
    expect(not explicit, successor:is_open(), "only a new cleanup can include a successor")
    successor:cancel()
  end
end

function cases.modal_cleanup_can_retry_outside_lock()
  for _, open in ipairs({ prompt, confirm }) do
    local failure = {}
    local calls = 0
    local h = open({ title = "Retry", client = "retry" }, function()
      calls = calls + 1
      error("later failure")
    end)
    h:on("cancel", function()
      error(failure, 0)
    end)
    during_textlock(function()
      devon.close_all({ client = "retry" })
      expect(0, calls, "cannot dispose under textlock")
    end)
    local ok, err = pcall(devon.close_all, { client = "retry" })
    assert(not ok and rawequal(failure, err), "retry must deliver and preserve the first error")
    devon.close_all({ client = "retry" })
    expect(1, calls, "a retry must not duplicate the result")
  end
end

function cases.prompt_missed_mode_change()
  for _, embedded in ipairs({ false, true }) do
    for _, route in ipairs({ "<CR>", "<Esc>", "mixed" }) do
      local mixed = route == "mixed"
      local key = mixed and "<CR>" or route
      local ignored = mixed and "ModeChanged,SafeState" or "ModeChanged"
      attached(function(ui)
        ui.exec(
          [[
          api, d = vim.api, require("devon")
          host=api.nvim_get_current_win()
          if ... then
            form=d.layout.new({mode="float",panes={{name="entry"}}})
            assert(form:open())
            api.nvim_set_current_win(host)
          end
          results={}
          h=d.prompt({client="draft",default="draft",pane=form and form:pane("entry")},
            function(v) results[#results+1]=tostring(v) end)
          b=api.nvim_get_current_buf()
        ]],
          embedded
        )
        ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
        ui.exec(
          [[
          local ignored,mixed=...
          vim.o.eventignore=ignored
          if mixed then vim.wo.eventignorewin="InsertLeave" end
        ]],
          ignored,
          mixed
        )
        ui.input(key)
        ui.eventually("left insert", "return {vim.fn.mode()=='n'}")
        ui.eventually("finish without ModeChanged", "return {#results>0,h.phase}")
        expect(
          { key == "<CR>" and "draft" or "nil", ignored, false, true },
          ui.exec([[
          return {results[1],vim.o.eventignore,api.nvim_buf_is_valid(b),api.nvim_get_current_win()==host}
        ]]),
          "settle without changing host options"
        )
        ui.exec([[
          vim.o.eventignore=""
          d.close_all({client="draft"})
          api.nvim_exec_autocmds("ModeChanged",{pattern="i:n"})
        ]])
        expect(1, ui.exec("return #results"), "late notification cannot settle twice")
      end)
    end
  end
end

function cases.prompt_reentry_without_mode_change()
  for _, embedded in ipairs({ false, true }) do
    for _, redirect in ipairs({ false, true }) do
      local routes = { "", "ModeChanged", "ModeChanged,InsertLeave", "all", "mixed", "late" }
      for _, route in ipairs(routes) do
        local ignored = (route == "mixed" or route == "late") and "ModeChanged" or route
        attached(function(ui)
          ui.exec(
            [[
            api,d=vim.api,require("devon")
            host=api.nvim_get_current_win()
            other=api.nvim_open_win(api.nvim_create_buf(false,true),false,{split="right"})
            if ... then
              form=d.layout.new({mode="float",panes={{name="entry"}}})
              assert(form:open())
              api.nvim_set_current_win(host)
            end
            results,observers={},vim.on_key()
            h=d.prompt({client="draft",default="draft",pane=form and form:pane("entry")},
              function(v) results[#results+1]=tostring(v) end)
            b=api.nvim_get_current_buf()
            vim.keymap.set("i","<F4>",function() api.nvim_set_current_win(other) end,{buffer=true})
            ]],
            embedded
          )
          ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
          ui.exec(
            [[
            local ignored,route=...
            vim.o.eventignore=ignored
            if route=="mixed" then vim.wo.eventignorewin="InsertLeave" end
            if route=="late" then
              api.nvim_create_autocmd("InsertLeavePre",{once=true,callback=function()
                vim.wo.eventignorewin="InsertLeave"
                masked=true
              end})
            end
          ]],
            ignored,
            route
          )
          ui.input(redirect and "<Esc>iX<F4>" or "<Esc>iX")
          vim.wait((route == "mixed" or route == "late") and 300 or 100)
          if route == "late" then
            expect(true, ui.exec("return masked"), "InsertLeavePre changed the local mask")
          end
          expect(
            { { "nil" }, ignored, false, true, "i", "closed", true },
            ui.exec(
              [[
              return {results,vim.o.eventignore,api.nvim_buf_is_valid(b),
                api.nvim_get_current_win()==(... and other or host),vim.fn.mode(),h.phase,
                vim.on_key()==observers}
            ]],
              redirect
            ),
            "settle despite immediate reentry with eventignore=" .. ignored
          )
          ui.input("Z")
          ui.eventually("host owns input", "return {vim.fn.getline(1)=='Z'}")
          ui.exec([[
            vim.o.eventignore=""
            d.close_all({client="draft"})
            d.close_all({client="draft"})
            api.nvim_exec_autocmds("ModeChanged",{pattern="i:n"})
            api.nvim_exec_autocmds("InsertLeave",{})
          ]])
          vim.wait(15)
          expect(1, ui.exec("return #results"), "late leave and cleanup cannot cancel twice")
        end)
      end
    end
  end
end

function cases.prompt_exit_mask_changed_after_request()
  local ignored = "ModeChanged,InsertLeave,SafeState"
  for _, embedded in ipairs({ false, true }) do
    for _, route in ipairs({
      "commit",
      "escape",
      "cancel",
      "cleanup",
      "read",
      "commit_read",
      "escape_read",
      "commit_queued_read",
      "escape_queued_read",
    }) do
      attached(function(ui)
        ui.exec(
          [[
          api,d=vim.api,require("devon")
          host=api.nvim_get_current_win()
          if ... then
            form=d.layout.new({mode="float",panes={{name="entry"}}})
            assert(form:open())
            api.nvim_set_current_win(host)
          end
          results,observers={},vim.on_key()
          h=d.prompt({client="draft",default="draft",pane=form and form:pane("entry")},
            function(v) results[#results+1]=tostring(v) end)
          b=api.nvim_get_current_buf()
        ]],
          embedded
        )
        ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
        ui.exec(
          [[
          local route,mask=...
          local function suppress() vim.o.eventignore=mask end
          if route=="read" then
            h:cancel()
            vim.wait(20)
            assert(vim.fn.getchar(0)==0)
          elseif route:match("_read$") then
            suppress()
            api.nvim_create_autocmd("InsertLeavePre",{once=true,callback=function()
              if route=="commit_queued_read" then api.nvim_feedkeys("k","n",false) end
              vim.wait(20)
              read=vim.fn.getchar(0)
            end})
          elseif route=="cancel" or route=="cleanup" then
            if route=="cancel" then h:cancel() else d.close_all({client="draft"}) end
            suppress()
            vim.wait(10)
          else
            api.nvim_create_autocmd("InsertLeavePre",{once=true,callback=suppress})
          end
        ]],
          route,
          ignored
        )
        local commit = route:match("^commit")
        if commit or route:match("^escape") then
          ui.input(commit and "<CR>" or route == "escape_queued_read" and "<Esc>k" or "<Esc>")
        end
        if route:match("_read$") then
          vim.wait(300)
          expect("closed", ui.exec("return h.phase"), route)
          if route:match("queued") then
            expect(string.byte("k"), ui.exec("return read"), route)
          end
        end
        ui.eventually("settle without more input " .. route, "return {h.phase=='closed',h.phase}")
        expect(
          {
            { commit and "draft" or "nil" },
            route == "read" and "" or ignored,
            false,
            true,
            "n",
            true,
          },
          ui.exec([[
            return {results,vim.o.eventignore,api.nvim_buf_is_valid(b),
              api.nvim_get_current_win()==host,vim.fn.mode(),vim.on_key()==observers}
          ]]),
          route
        )
        ui.exec([[
          vim.o.eventignore=""
          api.nvim_exec_autocmds("InsertLeave",{})
          api.nvim_exec_autocmds("SafeState",{})
          d.close_all({client="draft"})
        ]])
        vim.wait(15)
        expect(1, ui.exec("return #results"), "no duplicate after late events")
      end)
    end
  end
end

function cases.prompt_cancel_during_insert_leave()
  for _, embedded in ipairs({ false, true }) do
    for _, route in ipairs({ "client", "direct", "control" }) do
      for _, key in ipairs({ "<Esc>", "<CR>" }) do
        attached(function(ui)
          ui.exec(
            [[
            local embedded,route=...
            api,d=vim.api,require("devon")
            host=api.nvim_get_current_win()
            api.nvim_set_current_line("HOST")
            if embedded then
              form=d.layout.new({mode="float",panes={{name="entry"}}})
              assert(form:open())
              api.nvim_set_current_win(host)
            end
            events,observers={},vim.on_key()
            h=d.prompt({client="draft",default="draft",pane=form and form:pane("entry")},
              function(v) table.insert(events,"done "..tostring(v)) end)
            b=api.nvim_get_current_buf()
            api.nvim_create_autocmd("InsertLeave",{buffer=b,once=true,callback=function()
              if route=="direct" then
                h:cancel()
              elseif route=="client" then
                vim.schedule(function() d.close_all({client="draft"}) end)
                vim.wait(15)
              end
              table.insert(events,api.nvim_get_current_buf()==b and "draft" or "host")
              api.nvim_set_current_line("PREFILTER")
              table.insert(events,"written")
            end})
          ]],
            embedded,
            route
          )
          ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
          ui.input(key)
          ui.eventually(
            "prompt closed after host write",
            "return {h.phase=='closed' and #events==3}"
          )
          local done = route == "control" and key == "<CR>" and "done draft" or "done nil"
          expect(
            { { "draft", "written", done }, true, "HOST", false, true },
            ui.exec([[
              h:cancel()
              d.close_all({client="draft"})
              return {events,api.nvim_get_current_win()==host,api.nvim_get_current_line(),
                api.nvim_buf_is_valid(b),vim.on_key()==observers}
            ]]),
            route .. key .. " must wait for InsertLeave to release the draft"
          )
        end)
      end
    end
  end
end

function cases.prompt_exit_during_native_commands()
  for _, embedded in ipairs({ false, true }) do
    for _, nested in ipairs({ false, true }) do
      for _, key in ipairs({ "<Esc>", "<CR>" }) do
        attached(function(ui)
          ui.exec(
            [[
            local embedded,nested=...
            api,d=vim.api,require("devon")
            host=api.nvim_get_current_win()
            api.nvim_set_current_line("HOST")
            if embedded then
              form=d.layout.new({mode="float",panes={{name="entry"}}})
              assert(form:open())
              api.nvim_set_current_win(host)
            end
            results={}
            h=d.prompt({default="draft",pane=form and form:pane("entry")},
              function(v) results[#results+1]=tostring(v) end)
            b=api.nvim_get_current_buf()
            api.nvim_create_autocmd("InsertLeavePre",{buffer=b,once=true,nested=nested,
              callback=function()
                vim.cmd("normal! l")
                vim.wait(20)
                results[#results+1]=api.nvim_get_current_buf()==b and "draft active" or "lost"
                api.nvim_set_current_line("PREFILTER")
              end})
          ]],
            embedded,
            nested
          )
          ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
          ui.input(key)
          ui.eventually("prompt closed", "return {h.phase=='closed'}")
          expect(
            { { "draft active", key == "<CR>" and "draft" or "nil" }, true, "HOST", false },
            ui.exec([[
              return {results,api.nvim_get_current_win()==host,
                vim.fn.getline(1),api.nvim_buf_is_valid(b)}
            ]]),
            "nested :normal must not release the draft inside InsertLeavePre"
          )
        end)
      end
    end
  end
end

function cases.prompt_native_redirect_into_another_client()
  attached(function(ui)
    ui.exec([[
      a,d=vim.api,require("devon")
      other=d.win.new("float",{client="other",height=7,attachment="owned_editable",
        enter=false,win_opts={winfixbuf=false}})
      w=assert(other:open())
      old=a.nvim_win_get_buf(w)
      a.nvim_buf_set_lines(old,0,-1,false,vim.fn["repeat"]({"HOST"},100))
      a.nvim_win_call(w,function()vim.fn.winrestview({lnum=34,topline=32})end)
      saved=a.nvim_win_call(w,vim.fn.winsaveview)
      results={}
      h=d.prompt({client="draft",default="draft"},function(v) results[#results+1]=v end)
      b=a.nvim_get_current_buf()
    ]])
    ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
    ui.exec("a.nvim_win_set_buf(w,b)")
    ui.eventually("return the unrelated window", "return {a.nvim_win_get_buf(w)==old}")
    ui.input("<CR>")
    ui.eventually("submit after native redirect", "return {h.phase=='closed'}")
    expect(
      { { "draft" }, true, true, true, false, "", true },
      ui.exec([[
        return {results,other:is_open(),other:bufnr()==old,a.nvim_win_get_buf(w)==old,
          a.nvim_buf_is_valid(b),vim.v.errmsg,vim.deep_equal(saved,a.nvim_win_call(w,vim.fn.winsaveview))}
      ]]),
      "a native switch to a temporary draft cannot transfer its ownership"
    )
  end)
end

function cases.prompt_hidden_burst()
  for _, embedded in ipairs({ false, true }) do
    for _, route in ipairs({ "query", "edit", "insert", "visible" }) do
      attached(function(ui)
        ui.exec(
          [[
          api, d = vim.api, require("devon")
          api.nvim_set_current_line("line1")
          host=api.nvim_get_current_win()
          if ... then
            form=d.layout.new({mode="float",panes={{name="entry"}}})
            assert(form:open())
            api.nvim_set_current_win(host)
          end
        ]],
          embedded
        )
        if route == "insert" then
          ui.input("i")
          ui.eventually("host insert", "return {vim.fn.mode()=='i'}")
        end
        ui.exec(
          [[
          local route=...
          results,seen={},{}
          local h=d.prompt({default="draft",pane=form and form:pane("entry")},function(v)
            results[#results+1]=tostring(v)
          end)
          local id=api.nvim_get_current_win()
          for _,n in ipairs({4,5}) do
            vim.keymap.set("i","<F"..n..">",function()
              if route~="visible" then api.nvim_win_set_config(id,{hide=n==4}) end
              if route~="edit" then seen[#seen+1]={h:is_open(),vim.fn.getline(1)} end
            end,{buffer=true})
          end
        ]],
          route
        )
        ui.eventually("prompt insert", "return {vim.fn.mode()=='i'}")
        ui.input("<F4>j<F5><CR>")
        ui.eventually("prompt burst", "return {#results>0,results}")
        local valid = route == "visible"
        expect({ valid and "draftj" or "nil" }, ui.exec("return results"), route)
        if route ~= "edit" then
          expect({ { valid, "draft" }, { valid, "draftj" } }, ui.exec("return seen"), route)
        end
        ui.eventually(
          "host input",
          "return {api.nvim_get_current_win()==host and vim.fn.mode()==...}",
          route == "insert" and "i" or "n"
        )
        ui.input("x")
        ui.eventually(
          "next key",
          "return {api.nvim_get_current_line()==...}",
          route == "insert" and "xline1" or "ine1"
        )
      end)
    end
  end
end

function cases.prompt_hidden_input()
  attached(function(ui)
    for _, embedded in ipairs({ false, true }) do
      for _, route in ipairs({ "enter", "reshow", "insert", "redirect" }) do
        ui.exec(
          [[
          api, d = vim.api, require("devon")
          host, results = api.nvim_get_current_win(), {}
          api.nvim_buf_set_lines(0, 0, -1, false, {"line1","line2"})
          api.nvim_win_set_cursor(host,{1,0})
          if ... then
            form = d.layout.new({mode="float", panes={{name="entry"}}})
            assert(form:open())
            api.nvim_set_current_win(host)
          end
        ]],
          embedded
        )
        if route == "insert" then
          ui.input("i")
          ui.eventually("host insert", [[return {vim.fn.mode()=="i"}]])
        end
        ui.exec([[
          input=d.prompt({default="draft",pane=form and form:pane("entry")},function(v)
            results[#results+1]=tostring(v)
          end)
          id=api.nvim_get_current_win()
        ]])
        ui.eventually("prompt ready", [[return {vim.fn.mode()=="i"}]])
        ui.exec(
          [[
          api.nvim_win_set_config(id,{hide=true})
          assert(api.nvim_get_current_win()==id)
          if ... then
            other=api.nvim_open_win(api.nvim_win_get_buf(host),true,{split="right",win=host})
          end
        ]],
          route == "redirect"
        )
        if route == "enter" then
          ui.input("<CR>")
        elseif route == "reshow" then
          ui.input("j")
          vim.wait(80)
          ui.exec(
            [[if api.nvim_win_is_valid(id) then api.nvim_win_set_config(id,{hide=false}) end]]
          )
        end
        local mode = (route == "insert" or route == "redirect") and "i" or "n"
        ui.eventually(
          "cancel hidden prompt " .. route,
          [[
          return {#results>0 and vim.fn.mode()==...,results,vim.fn.mode()}
        ]],
          mode
        )
        expect({ "nil" }, ui.exec("return results"), route)
        if route == "enter" then
          ui.input("j")
          ui.eventually("native j", [[return {vim.fn.line(".")==2 and vim.fn.getline(1)=="line1"}]])
        end
        ui.exec([[
          assert(api.nvim_get_current_win()==(other or host),vim.inspect({host,id,other,api.nvim_get_current_win(),form~=nil}))
          if other then api.nvim_win_close(other,true); other=nil end
          if form then form:destroy(); form=nil end
        ]])
        ui.input("<Esc>")
        ui.eventually("host normal", [[return {vim.fn.mode()=="n"}]])
      end
    end
  end)
end

function cases.prompt_commit_lifetime()
  attached(function(ui)
    ui.exec([[
      local api,devon=vim.api,require("devon")
      local host=api.nvim_get_current_win()
      local buf=api.nvim_create_buf(false,true)
      local count=0
      PromptTest=devon.prompt({join_newlines="\n"},function(value)
        count=count+1
        assert(api.nvim_get_current_win()==host)
        api.nvim_buf_set_lines(buf,0,-1,true,{tostring(count),value:gsub("\n","/") .. "!"})
        PromptResult=api.nvim_buf_get_lines(buf,0,-1,true)
      end)
    ]])
    ui.eventually("prompt insert mode", "return {vim.api.nvim_get_mode().mode=='i'}")
    ui.rpc("nvim_paste", "中\n\nไทย", true, -1)
    ui.input("<CR><CR>")
    ui.eventually("one settled paste", "return {PromptResult~=nil}")
    ui.exec([[
      PromptTest:cancel()
      PromptTest:close()
      assert(vim.deep_equal(PromptResult,{"1","中//ไทย!"}),vim.inspect(PromptResult))
      assert(vim.v.errmsg=="",vim.v.errmsg)
    ]])
  end)
end

function cases.prompt_attached_prefix_width()
  attached(function(ui)
    for _, embedded in ipairs({ false, true }) do
      ui.exec(
        [[
        local api, d = vim.api, require("devon")
        p = { results = {} }
        if ... then
          p.layout = d.layout.new({ mode = "float", orientation = "single", width = 8, height = 6,
            panes = { { name = "entry" } } })
          assert(p.layout:open())
        end
        local h = d.prompt({ pane = p.layout and p.layout:pane("entry"), width = 8,
          prompt = ("·"):rep(7), default = "x", padding = 0, icons = "ascii" },
          function(value) table.insert(p.results, value or false) end)
        p.win = h.float or h.lease.window
        p.buf, p.id, p.mark = h.bufnr, h.winid, h.prefix_mark
        p.tick = api.nvim_buf_get_changedtick(p.buf)
        function p.read()
          local mark = api.nvim_buf_get_extmark_by_id(p.buf, h.ns, p.mark, { details = true })
          return { mark[3].virt_text[1][1], api.nvim_win_get_cursor(p.id), vim.fn.getline(1),
            api.nvim_buf_get_changedtick(p.buf) == p.tick, vim.fn.pumvisible() }
        end
      ]],
        embedded
      )
      ui.eventually("enter insert", "return { vim.fn.mode() == 'i' }")
      local function check(cmd, expected, menu)
        ui.exec(cmd)
        ui.eventually(
          cmd,
          [[
          local prefix, menu = ...
          local value = p.read()
          return { vim.deep_equal(value, { prefix, { 1, 1 }, "x", true, menu }), value }
        ]],
          expected,
          menu or 0
        )
      end
      local full = ("·"):rep(7)
      check("vim.wo[p.id].number = true", "··>")
      check("vim.o.ambiwidth = 'double'", "·>")
      check("vim.o.ambiwidth = 'single'", "··>")
      check("vim.wo[p.id].number = false", full)
      check("vim.o.ambiwidth = 'double'", "···>")
      check("vim.o.ambiwidth = 'single'", full)
      check("vim.fn.setcellwidths({ { 183, 183, 2 } })", "···>")
      check("vim.fn.setcellwidths({})", full)
      check("p.win:update({ width = 5 })", "···>")
      check("p.win:update({ width = 8 })", full)
      ui.exec(
        [[vim.o.completeopt = "menuone,noinsert,noselect"; vim.fn.complete(1, { "xaa", "xbb" })]]
      )
      check("vim.o.ambiwidth = 'double'", "···>", 1)
      ui.input("<C-e><CR>")
      ui.eventually("single submission", "return { #p.results > 0, p.results }")
      ui.exec([[
        vim.o.ambiwidth = "single"
        if p.layout then p.layout:destroy() end
        assert(vim.deep_equal(p.results, { "x" }))
      ]])
    end
  end)
end

function cases.confirm_attached_lifetime()
  attached(function(ui)
    local expected, actual = {}, {}
    for _, route in ipairs({
      "enter",
      "normal",
      "update",
      "token",
      "cancel",
      "client",
      "focus",
      "owner",
      "late",
      "queued",
    }) do
      ui.exec(
        [[
        local route = ...
        local api, devon = vim.api, require("devon")
        local token, events = devon.guard.token(), {}
        local origin = api.nvim_get_current_win()
        local owner = route == "owner" and api.nvim_open_win(0, false, { split = "right" }) or origin
        local handle = devon.confirm({
          title = "Review", owner_win = owner, cancel_on = token, client = "review",
        }, function(ok)
          assert(api.nvim_get_current_win() == origin)
          table.insert(events, "done " .. tostring(ok))
        end)
        local win = api.nvim_get_current_win()
        handle:on("select", function()
          if route == "update" then handle:update({ title = "Updated" }) end
        end)
        handle:on("confirm", function()
          table.insert(events, "confirm")
          if route == "late" then token:cancel() end
        end)
        handle:on("cancel", function() table.insert(events, "cancel") end)
        handle:on("close", function(ok) table.insert(events, "close " .. tostring(ok)) end)
        local hooks = {
          token = function() token:cancel() end,
          cancel = function() handle:cancel() end,
          client = function() devon.close_all({ client = "review" }) end,
          focus = function() assert(api.nvim_get_current_win() == origin) token:cancel() end,
          owner = function() api.nvim_win_close(owner, true) end,
          queued = function() vim.schedule(function() token:cancel() end) end,
        }
        if hooks[route] then
          api.nvim_create_autocmd(route == "focus" and "WinEnter" or "WinClosed", {
            once = true,
            pattern = route == "focus" and "*" or tostring(win),
            callback = hooks[route],
          })
        end
        DevonReview = events
      ]],
        route
      )
      ui.input(route == "enter" and "<CR>" or "l<CR>")
      ui.eventually(route, [[return { #DevonReview >= 3, DevonReview }]])
      actual[route] = ui.exec([[
        assert(vim.v.errmsg == "", vim.v.errmsg)
        return DevonReview
      ]])
      local yes = route == "normal" or route == "late" or route == "queued"
      expected[route] =
        { yes and "confirm" or "cancel", "close " .. tostring(yes), "done " .. tostring(yes) }
    end
    expect(expected, actual, "real choices can be revoked through focus restoration")
  end)
end

function cases.confirm_observes_while_opening()
  local rows = devon.table.new({ columns = { { id = "a", title = "A" } } })
  local initial = { { id = "x", cells = { a = "x" } } }
  rows:render(initial)
  for _, route in ipairs({ "model", "token", "client" }) do
    local token, events, seen = guard.token(), {}, false
    api.nvim_create_autocmd("BufWinEnter", {
      once = true,
      callback = function()
        seen = true
        if route == "model" then
          rows:render({})
          rows:render(initial)
        elseif route == "token" then
          token:cancel()
        else
          devon.close_all({ client = "opening" })
        end
      end,
    })
    local handle = confirm({
      title = "Opening",
      client = "opening",
      cancel_on = token,
      bind = { widget = rows, id = "x" },
    }, record(events, "done"))
    assert(seen and not handle:is_open(), route)
    expect({ { "done", arguments(false) } }, events, "opening invalidation via " .. route)
    expect(0, #rows.model_listeners, "opening subscriptions released")
    expect(0, #token.listeners, "token subscriptions released")
  end
  rows:destroy()
end

function cases.confirm_loss_precedes_reentrant_replacement()
  local rows = devon.table.new({ columns = { { id = "a", title = "A" } } })
  local dataset = { { id = "x", cells = { a = "x" } } }
  rows:render(dataset)
  local owner, answers = api.nvim_get_current_win(), {}
  local opts = { title = "Review", owner_win = owner, bind = { widget = rows, id = "x" } }
  local first = confirm(opts, function(ok)
    answers[#answers + 1] = { "first", ok }
    rows:render(dataset)
    keys("l<CR>")
  end)
  local second = confirm(opts, function(ok)
    answers[#answers + 1] = { "second", ok }
  end)
  rows:render({})
  expect({ { "first", false }, { "second", false } }, answers, "both original targets were lost")
  assert(not first:is_open() and not second:is_open())
  expect(0, #rows.model_listeners, "model listeners released")
  expect(nil, next(rows.targets), "no stale observations")
  rows:destroy()
end

function cases.confirm_external_loss_precedes_reentrant_replacement()
  local owner = api.nvim_get_current_win()
  for _, route in ipairs({
    "remove",
    "hide",
    "fold",
    "other source",
    "other id",
    "recursive",
    "error",
    "new during query",
  }) do
    local listeners, answers = {}, {}
    local present, visible = true, true
    local model = {}
    local on_loss
    function model:_membership(id)
      if self ~= model or id ~= "x" then
        return true, true
      end
      if not present and on_loss then
        local callback = on_loss
        on_loss = nil
        return callback()
      end
      return present, visible
    end
    function model:_on_model_change(callback)
      listeners[#listeners + 1] = callback
      return function()
        for i, fn in ipairs(listeners) do
          if fn == callback then
            return table.remove(listeners, i)
          end
        end
        error("duplicate unsubscribe")
      end
    end
    local function publish(exists, shown)
      present, visible = exists, shown
      for _, changed in ipairs(vim.list_slice(listeners)) do
        changed()
      end
    end
    local function open(widget, id, hidden, done)
      return confirm({
        title = "Review",
        owner_win = owner,
        bind = { widget = widget, id = id, cancel_on_hidden = hidden },
      }, done)
    end
    local first = open(model, "x", true, function(ok)
      assert(answers.first == nil)
      answers.first = ok
      assert(#listeners >= 1, "unsubscribe after delivery")
      publish(true, true)
      keys("l<CR>")
    end)
    local second = open(
      route == "other source" and vim.tbl_extend("force", {}, model) or model,
      route == "other id" and "y" or "x",
      route == "hide",
      function(ok)
        assert(answers.second == nil)
        answers.second = ok
      end
    )
    publish(true, true)
    assert(first:is_open() and second:is_open())
    if route == "error" then
      on_loss = function()
        error("membership unavailable")
      end
      fails(function()
        publish(false, false)
      end, "membership unavailable")
    else
      if route == "recursive" or route == "new during query" then
        on_loss = function()
          publish(true, true)
          if route == "new during query" then
            open(model, "x", true, function(ok)
              answers.during = ok
            end)
            return false, false
          end
          return true, true
        end
      end
      publish(route == "hide" or route == "fold", false)
    end
    local survives = route == "fold" or route == "other source" or route == "other id"
    local expected = { first = false, second = survives }
    if route == "new during query" then
      expected.during = true
    end
    expect(expected, answers, route)
    assert(not first:is_open() and not second:is_open())
    local replacement = open(model, "x", true, function(ok)
      answers.new = ok
    end)
    keys("l<CR>")
    assert(answers.new and not replacement:is_open())
    expect(0, #listeners, "external subscriptions released")
  end
end

function cases.confirm_batch_external_loss()
  attached(function(ui)
    for _, route in ipairs({
      "both",
      "reverse",
      "only x",
      "fold",
      "hide",
      "cancel",
      "recursive",
      "cross",
      "cross first",
      "failure",
    }) do
      ui.exec(
        [[
        local route = ...
        local confirm, owner = require("devon").confirm, vim.api.nvim_get_current_win()
        local model, listeners, rows = {}, {}, { x = true, y = true }
        local result, handles = { releases = 0 }, {}
        DevonBatch = result
        function model:_membership(id)
          if id == "x" and rows.x == nil and route == "cross first" then handles.y:cancel() end
          if id == "y" and rows.y == nil and not self.queried then
            self.queried = true
            if route == "cancel" then handles.y:cancel() end
            if route == "cross" then handles.x:cancel() end
            if route == "failure" then error("query failed", 0) end
            if route == "recursive" then listeners[2]() end
          end
          return rows[id] ~= nil, rows[id] == true
        end
        function model:_on_model_change(fn)
          listeners[#listeners + 1] = fn
          return function()
            assert(result[fn == listeners[1] and "x" or "y"] ~= nil)
            result.releases = result.releases + 1
          end
        end
        local function open(id)
          handles[id] = confirm({
            title = id, owner_win = owner,
            bind = { widget = model, id = id, cancel_on_hidden = route == "hide" },
          }, function(ok)
            assert(result[id] == nil)
            result[id] = ok
            if route == "failure" and id == "x" then error("listener failed", 0) end
            rows = { x = true, y = true }
          end)
        end
        open("x")
        open("y")
        rows = {}
        if route == "only x" then rows.y = true end
        if route == "fold" or route == "hide" then rows.y = false end
        local first = route == "reverse" and 2 or 1
        local ok, err = pcall(listeners[first])
        if route == "failure" then assert(not ok and err == "query failed", err)
        else assert(ok, err) end
        listeners[3 - first]()
      ]],
        route
      )
      -- An old dialog may still be selected after the first callback restored both IDs.
      ui.input("l<CR>")
      ui.eventually(route, "return { DevonBatch.releases == 2, DevonBatch }")
      expect(
        { x = false, y = route == "fold" or route == "only x", releases = 2 },
        ui.exec("return DevonBatch"),
        route
      )
    end
  end)
end

function cases.confirm_batch_visibility()
  for _, route in ipairs({ "owner", "dialog", "visible" }) do
    attached(function(ui)
      ui.exec(
        [[
        local a,route=vim.api,...
        local owner=a.nvim_open_win(0,true,
          {relative="editor",row=0,col=0,width=40,height=8,border="none"})
        local listeners, model, target, armed = {}, {}
        events={}
        local function record(id, value) table.insert(events, id.." "..value) end
        function model:_membership(id)
          if armed and target then
            if id=="x" then
              a.nvim_win_set_config(target,{hide=true})
            else
              assert(a.nvim_win_get_config(target).hide)
              a.nvim_win_set_config(target,{hide=false})
              armed=false
            end
          end
          return true,true
        end
        function model:_on_model_change(fn)
          local id = #listeners==0 and "x" or "y"
          table.insert(listeners,fn)
          return function() record(id,"off") end
        end
        local function open(id)
          local h=require("devon").confirm({
            title=id,owner_win=owner,bind={widget=model,id=id},
          },function(ok) record(id,"done "..tostring(ok)) end)
          for _,event in ipairs({"cancel","confirm"}) do
            h:on(event,function() record(id,event) end)
          end
          h:on("close",function(ok) record(id,"close "..tostring(ok)) end)
          return h
        end
        x=open("x")
        open("y")
        if route=="owner" then target=owner
        elseif route=="dialog" then target=a.nvim_get_current_win() end
        vim.keymap.set("n","<F4>",function()
          armed=true
          listeners[1]()
          listeners[2]()
          -- After y closes, the trailing Enter can reach x.
          xSurvived=x:is_open()
          delivered=vim.deepcopy(events)
        end,{buffer=true})
      ]],
        route
      )
      ui.input("l<F4><CR>")
      ui.eventually(route, "return { #events >= 4, events }")
      local expected = {}
      if route == "owner" then
        expected = { "x cancel", "x close false", "x done false", "x off" }
      end
      local yes = route == "visible"
      vim.list_extend(expected, {
        yes and "y confirm" or "y cancel",
        "y close " .. tostring(yes),
        "y done " .. tostring(yes),
        "y off",
      })
      expect(expected, ui.exec("return ... and events or delivered", yes), route)
      expect(route ~= "owner", ui.exec("x:cancel(); return xSurvived"), route)
    end)
  end
end

function cases.confirm_input_during_peer_query()
  attached(function(ui)
    for _, route in ipairs({
      "outside",
      "refresh",
      "remove x",
      "replace y",
      "revoke",
      "edit",
      "failure",
    }) do
      ui.exec(
        [[
        local route = ...
        local api, d = vim.api, require("devon")
        local owner = api.nvim_get_current_win()
        local model, listeners, rows = {}, {}, { x = true, y = true }
        local token, armed, y = d.guard.token()
        local events = {}
        batchResult = { events = events }
        function model:_membership(id)
          if id == "x" and armed then
            armed = false
            if route ~= "outside" then
              -- Drain the actual Enter that arrived with F4, without injecting a key.
              api.nvim_feedkeys("", "mx", false)
              assert(#events == 0, "peer delivered before membership checks finished")
            end
            if route == "revoke" then token:cancel() end
            if route == "edit" then y:update({ title = "Changed" }) end
          end
          if id == "y" and route == "failure" and batchResult.started then error("query", 0) end
          return rows[id] == true, rows[id] == true
        end
        function model:_on_model_change(fn)
          listeners[#listeners + 1] = fn
          return function()
            if fn == listeners[2] then table.insert(events, "release") end
          end
        end
        x = d.confirm({ title = "x", owner_win = owner, bind = { widget = model, id = "x" } },
          function(ok) assert(not ok) end)
        y = d.confirm({ title = "y", owner_win = owner, cancel_on = token,
          bind = { widget = model, id = "y" } }, function(ok)
          table.insert(events, "done " .. tostring(ok))
        end)
        for _, event in ipairs({ "confirm", "cancel" }) do
          y:on(event, function() table.insert(events, event) end)
        end
        y:on("close", function(ok) table.insert(events, "close " .. tostring(ok)) end)
        vim.keymap.set("n", "<F4>", function()
          if route == "remove x" then rows.x = nil end
          if route == "replace y" then rows.y = nil end
          armed, batchResult.started = true, true
          local ok, err = pcall(listeners[1])
          if not ok then batchResult.failure = err end
          listeners[2]()
          if route == "replace y" then rows.y = true; listeners[1](); listeners[2]() end
        end, { buffer = true })
      ]],
        route
      )
      ui.input("l<F4><CR>")
      ui.eventually(route, "return { #batchResult.events >= 4, batchResult }")
      local yes = route == "outside" or route == "refresh" or route == "remove x"
      expect({
        yes and "confirm" or "cancel",
        "close " .. tostring(yes),
        "done " .. tostring(yes),
        "release",
      }, ui.exec("x:cancel(); return batchResult.events"), route)
      expect(
        route == "failure" and "query" or "",
        ui.exec("return batchResult.failure or ''"),
        route
      )
    end
  end)
end

function cases.confirm_final_authorization()
  attached(function(ui)
    for _, fixture in ipairs({
      { "refresh", true },
      { "fold", true },
      { "hidden", false },
      { "replace", false },
      { "remove", false },
      { "revoke", false },
      { "recursive", false },
      { "cancel", false },
      { "merged", false },
      { "invalid", false },
      { "member error", false, "member" },
      { "token error", false, "token" },
      { "listener error", true, "listener" },
      { "unsubscribe error", true, "unsubscribe" },
    }) do
      local route, yes, failure = unpack(fixture)
      ui.exec(
        [[
        local route = ...
        local api, devon = vim.api, require("devon")
        local win, handle, changed, revoke
        local present, visible, cancelled = true, true, false
        local events, releases = {}, { model = 0, token = 0 }
        local function final()
          return win and not api.nvim_win_is_valid(win)
        end
        local function release(name)
          releases[name] = releases[name] + 1
          table.insert(events, "release")
          if name == "model" then
            revoke()
          else
            present = false
            changed()
            present = true
            changed()
          end
          if route:find("error") then error("unsubscribe", 0) end
        end
        local model = {
          _membership = function(_, id)
            assert(id == "x")
            if final() then
              if route == "revoke" then revoke()
              elseif route == "recursive" then changed()
              elseif route == "cancel" then handle:cancel()
              elseif route == "member error" then error("member", 0)
              elseif route == "invalid" then return "unknown", true end
            end
            return present, visible
          end,
          _on_model_change = function(_, callback)
            changed = callback
            return function() release("model") end
          end,
        }
        local token = {
          on_cancel = function(_, callback)
            revoke = callback
            return function() release("token") end
          end,
          is_cancelled = function()
            if final() then
              if route == "replace" or route == "remove" or route == "merged" then
                present = false
                if route == "merged" then
                  cancelled = true
                  revoke()
                else
                  changed()
                end
                if route ~= "remove" then present = true changed() end
              elseif route == "fold" or route == "hidden" or route == "refresh" then
                visible = route == "refresh"
                changed()
                visible = true
                changed()
              elseif route == "token error" then error("token", 0) end
            end
            return cancelled
          end,
        }
        handle = devon.confirm({
          title = "Review", cancel_on = token,
          bind = { widget = model, id = "x", cancel_on_hidden = route == "hidden" },
        }, function(ok)
          table.insert(events, "done " .. tostring(ok))
          if route == "listener error" then error("done", 0) end
        end)
        win = api.nvim_get_current_win()
        for _, name in ipairs({ "confirm", "cancel" }) do
          handle:on(name, function()
            assert(not handle.registry)
            table.insert(events, name)
            if route == "listener error" or route == "member error" then error("listener", 0) end
          end)
        end
        handle:on("close", function(ok) table.insert(events, "close " .. tostring(ok)) end)
        -- Contain intentional errors in the real Enter mapping, not the UI message grid.
        local enter = vim.fn.maparg("<CR>", "n", false, true).callback
        DevonReview = { events = events, releases = releases }
        vim.keymap.set("n", "<CR>", function()
          local ok, err = pcall(enter)
          if not ok then DevonReview.failure = err end
          DevonReview.finished = true
        end, { buffer = true })
      ]],
        route
      )
      ui.input("l<CR>")
      ui.eventually(route, [[return { DevonReview.finished, DevonReview }]])
      expect({
        finished = true,
        events = {
          yes and "confirm" or "cancel",
          "close " .. tostring(yes),
          "done " .. tostring(yes),
          "release",
          "release",
        },
        releases = { model = 1, token = 1 },
        failure = failure,
      }, ui.exec("return DevonReview"), "external authorization: " .. route)
    end
  end)
end

function cases.confirm_old_subscriptions_cannot_cancel_successors()
  for _, explicit in ipairs({ false, true }) do
    local origin = api.nvim_get_current_win()
    local calls, same, other, old = {}
    local token = {
      is_cancelled = function()
        return false
      end,
      on_cancel = function(_, cancel)
        old = cancel
        return function()
          cancel()
          if explicit then
            devon.close_all({ client = "a" })
          end
        end
      end,
    }
    local handle = confirm({ title = "First", client = "a", cancel_on = token }, function(ok)
      calls[#calls + 1] = ok
      same = confirm({ title = "Same client", client = "a" }, function() end)
      other = confirm({ title = "Other", client = "b", owner_win = origin }, function() end)
    end)
    keys("l<CR>")
    old()
    handle:cancel()
    expect({ true }, calls, "late cancellation cannot redeliver")
    expect(not explicit, same:is_open(), "only a new explicit close_all reaches the same client")
    assert(other:is_open(), "another client stays open")
    other:cancel()
    same:cancel()
  end
end

function cases.confirm_failed_construction_releases_early_subscriptions()
  local rows = devon.table.new({ columns = { { id = "a", title = "A" } } })
  rows:render({ { id = "x", cells = { a = "x" } } })
  local events, released = {}, 0
  local token = {
    is_cancelled = function()
      return false
    end,
    on_cancel = function(_, cancel)
      return function()
        released = released + 1
        cancel()
        error("unsubscribe failure")
      end
    end,
  }
  local original = buf.create_scratch
  buf.create_scratch = function()
    error("construction failure", 0)
  end
  local ok, err = pcall(confirm, {
    title = "Fail",
    cancel_on = token,
    bind = { widget = rows, id = "x" },
  }, record(events, "done"))
  buf.create_scratch = original
  assert(not ok and err == "construction failure", tostring(err))
  expect({}, events, "failed construction has no terminal events")
  expect(1, released, "release the acquired token subscription even when cleanup fails")
  expect(0, #rows.model_listeners, "model subscription released")
  expect(nil, next(rows.targets), "observation released")
  rows:destroy()
end

function cases.confirm_hidden_input()
  for _, route in ipairs({ "cancel", "dialog", "owner", "redirect", "replace", "close" }) do
    attached(function(ui)
      ui.exec([[
        api=vim.api
        api.nvim_set_current_line("line1")
        origin=api.nvim_get_current_win()
        owner=api.nvim_open_win(0,false,{relative="editor",row=0,col=0,
          width=24,height=6,border="none"})
      ]])
      ui.input("i")
      ui.eventually("original insert", [[return {vim.fn.mode()=="i"}]])
      ui.exec([[
        results={}
        dialog=require("devon").confirm({title="Approve?",owner_win=owner},function(v)
          results[#results+1]=v
        end)
        id=api.nvim_get_current_win()
      ]])
      ui.eventually("confirm normal", [[return {vim.fn.mode()=="n"}]])
      if route == "cancel" then
        ui.input("q")
      else
        ui.exec(
          [[
          local route=...
          if route=="redirect" or route=="close" then
            other=api.nvim_open_win(api.nvim_win_get_buf(origin),false,{split="right",win=origin})
            if route=="close" then api.nvim_win_close(origin,true)
            else api.nvim_set_current_win(other) end
          elseif route=="replace" then
            api.nvim_win_set_buf(origin,api.nvim_create_buf(false,true))
          end
          api.nvim_win_set_config(route=="owner" and owner or id,{hide=true})
        ]],
          route
        )
      end
      ui.eventually("cancel " .. route, [[return {#results>0}]])
      expect({ false }, ui.exec("return results"), route)
      local restore = route == "cancel" or route == "dialog" or route == "owner"
      expect(restore and "i" or "n", ui.exec("return vim.fn.mode()"), route)
      if restore then
        ui.input("x")
        ui.eventually("preserve insert", [[return {vim.fn.getline(1)=="xline1"}]])
      else
        assert(ui.exec("return not other or api.nvim_get_current_win()==other"))
      end
    end)
  end
end

function cases.confirm_owner_during_teardown()
  for _, restore in ipairs({ "visible", "hidden", "WinEnter", "BufWipeout" }) do
    attached(function(ui)
      ui.exec(
        [[
        local api,restore=vim.api,...
        local owner=api.nvim_open_win(api.nvim_create_buf(false,true),true,
          {relative="editor",row=0,col=0,width=40,height=8,border="none"})
        results={}
        local function record(event) results[#results+1]=event end
        local h=require("devon").confirm({title="Approve?",owner_win=owner},
          function(value) record("done "..tostring(value)) end)
        h:on("confirm",function() record("confirm") end)
        h:on("cancel",function() record("cancel") end)
        h:on("close",function(value) record("close "..tostring(value)) end)
        local dialog=api.nvim_get_current_win()
        api.nvim_create_autocmd("WinClosed",{pattern=tostring(dialog),once=true,callback=function()
          if restore~="visible" then api.nvim_win_set_config(owner,{hide=true}) end
        end})
        api.nvim_create_autocmd("BufWinLeave",{buffer=0,once=true,callback=function()
          left=api.nvim_win_get_config(owner).hide
        end})
        if restore=="WinEnter" or restore=="BufWipeout" then
          api.nvim_create_autocmd(restore,{once=true,callback=function()
            api.nvim_win_set_config(owner,{hide=false})
            restored=true
          end})
        end
      ]],
        restore
      )
      ui.input("l<CR>")
      ui.eventually("owner during close", "return {#results==3,results}")
      local allowed = restore == "visible"
      expect(not allowed, ui.exec("return left"), "owner visibility at BufWinLeave")
      if restore == "WinEnter" or restore == "BufWipeout" then
        assert(ui.exec("return restored"))
      end
      expect({
        allowed and "confirm" or "cancel",
        "close " .. tostring(allowed),
        "done " .. tostring(allowed),
      }, ui.exec("return results"), restore)
    end)
  end
end

function cases.confirm_hidden_burst()
  for _, route in ipairs({ "dialog", "owner", "visible" }) do
    attached(function(ui)
      ui.exec(
        [[
        local api,route=vim.api,...
        local owner=api.nvim_open_win(0,false,{relative="editor",row=0,col=0,width=22,height=4,border="none"})
        calls,queries={},{}
        local handle=require("devon").confirm({title="Approve?",owner_win=owner},function(value)
          calls[#calls+1]=value
        end)
        local target=route=="owner" and owner or api.nvim_get_current_win()
        for _,n in ipairs({4,5}) do
          vim.keymap.set("n","<F"..n..">",function()
            if route~="visible" then api.nvim_win_set_config(target,{hide=n==4}) end
            queries[#queries+1]=handle:is_open()
          end,{buffer=true})
        end
      ]],
        route
      )
      ui.input("l<F4><F5><CR>")
      ui.eventually("confirm burst", "return {#calls>0,calls}")
      local allowed = route == "visible"
      expect({ allowed }, ui.exec("return calls"), route)
      expect({ allowed, allowed }, ui.exec("return queries"), route .. " visibility")
    end)
  end
end

function cases.confirm_hidden_during_membership()
  for _, route in ipairs({ "dialog", "owner", "visible", "error", "reenter" }) do
    attached(function(ui)
      ui.exec(
        [[
        local a,route=vim.api,...
        local owner=a.nvim_open_win(a.nvim_create_buf(false,true),true,
          {relative="editor",row=0,col=0,width=40,height=8,border="none"})
        local notify,target,checking
        results={}
        local function record(s) results[#results+1]=s end
        local source={
          _on_model_change=function(_,cb)
            notify=cb
            return function() record("off") end
          end,
          _membership=function()
            if checking then
              checking=false
              if route~="visible" then a.nvim_win_set_config(target,{hide=true}) end
              if route=="error" then error("membership failed") end
              if route=="reenter" then notify() end
            end
            return true,true
          end,
        }
        local h=require("devon").confirm({title="Approve?",owner_win=owner,bind={widget=source,id="x"}},
          function(v)record("done "..tostring(v))end)
        target=route=="owner" and owner or a.nvim_get_current_win()
        h:on("confirm",function() record("confirm") end)
        h:on("cancel",function() record("cancel") end)
        h:on("close",function(v) record("close "..tostring(v)) end)
        vim.keymap.set("n","<F4>",function()
          checking=true
          local ok,err=pcall(notify)
          checked=not checking and (route=="error" and not ok and tostring(err):find("membership failed",1,true)~=nil
            or route~="error" and ok)
        end,{buffer=true})
        vim.keymap.set("n","<F5>",function()
          assert(a.nvim_win_get_config(target).hide==(route~="visible"))
          a.nvim_win_set_config(target,{hide=false})
        end,{buffer=true})
      ]],
        route
      )
      ui.input("l<F4><F5><CR>")
      ui.eventually("membership result", "return {#results>=4,results}")
      assert(ui.exec("return checked"))
      local allowed = route == "visible"
      expect({
        allowed and "confirm" or "cancel",
        "close " .. tostring(allowed),
        "done " .. tostring(allowed),
        "off",
      }, ui.exec("return results"), route)
    end)
  end
end

function cases.confirm_last_select_listener()
  for _, route in ipairs({ "owner", "dialog", "peer", "visible", "error" }) do
    attached(function(ui)
      ui.exec(
        [[
        local a,route=vim.api,...
        local owner=a.nvim_open_win(a.nvim_create_buf(false,true),true,
          {relative="editor",row=0,col=0,width=40,height=8,border="none"})
        results={}
        local function record(s) results[#results+1]=s end
        local token={is_cancelled=function() return false end,
          on_cancel=function()return function()record("off")end end}
        local h=require("devon").confirm({title="Approve?",owner_win=owner,cancel_on=token},
          function(v)record("done "..tostring(v))end)
        local target=route=="dialog" and a.nvim_get_current_win() or owner
        h:on("select",function()
          if route~="visible" then a.nvim_win_set_config(target,{hide=true}) end
          if route=="error" then error("select failed") end
        end)
        if route=="peer" then h:on("select",function()record("unexpected")end) end
        h:on("confirm",function()record("confirm")end)
        h:on("cancel",function()record("cancel")end)
        h:on("close",function(v)record("close "..tostring(v))end)
        vim.keymap.set("n","<F4>",function()
          assert(a.nvim_win_get_config(target).hide==(route~="visible"))
          a.nvim_win_set_config(target,{hide=false})
        end,{buffer=true})
        if route=="error" then
          vim.keymap.set("n","l",function()
            local ok,err=pcall(h._select,h,"confirm")
            assert(not ok and tostring(err):find("select failed",1,true))
          end,{buffer=true})
        end
      ]],
        route
      )
      ui.input("l<F4><CR>")
      ui.eventually("select cleanup", "return {#results>=4,results}")
      local allowed = route == "visible"
      expect({
        allowed and "confirm" or "cancel",
        "close " .. tostring(allowed),
        "done " .. tostring(allowed),
        "off",
      }, ui.exec("return results"), route)
    end)
  end
end

function cases.confirm_visibility_at_window_boundary()
  for _, route in ipairs({ "visible", "dialog", "owner" }) do
    attached(function(ui)
      ui.exec(
        [[
        local a,route=vim.api,...
        local host=a.nvim_get_current_win()
        local owner=a.nvim_open_win(a.nvim_create_buf(false,true),true,
          {relative="editor",row=0,col=0,width=40,height=8,border="none"})
        results={}
        local function record(s) results[#results+1]=s end
        local token={is_cancelled=function() return false end,
          on_cancel=function()return function()record("token off")end end}
        local source={_membership=function()return true,true end,
          _on_model_change=function()return function()record("source off")end end}
        local h=require("devon").confirm({title="Approve?",owner_win=owner,cancel_on=token,
          bind={widget=source,id="x"}},function(v)record("done "..tostring(v))end)
        h:on("confirm",function()record("confirm")end)
        h:on("cancel",function()record("cancel")end)
        h:on("close",function(v)record("close "..tostring(v))end)
        local dialog=a.nvim_get_current_win()
        local target=route=="owner" and owner or dialog
        vim.keymap.set("n","<F4>",function()
          if route~="visible" then a.nvim_win_set_config(target,{hide=true}) end
          a.nvim_create_autocmd("WinEnter",{once=true,callback=function()
            assert(a.nvim_get_current_win()==host)
            observed=a.nvim_win_get_config(target).hide
          end})
          a.nvim_set_current_win(host)
          if route~="visible" then a.nvim_win_set_config(target,{hide=false}) end
          a.nvim_set_current_win(dialog)
        end,{buffer=true})
      ]],
        route
      )
      ui.input("l<F4><CR>")
      ui.eventually("visibility on focus change", "return {#results>=5,results}")
      local allowed = route == "visible"
      expect(not allowed, ui.exec("return observed"), "observed at WinEnter")
      expect({
        allowed and "confirm" or "cancel",
        "close " .. tostring(allowed),
        "done " .. tostring(allowed),
        "token off",
        "source off",
      }, ui.exec("return results"), route)
    end)
  end
end

function cases.confirm_visibility_during_open()
  for _, route in ipairs({ "visible", "dialog", "owner" }) do
    local owner = api.nvim_open_win(0, true, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 40,
      height = 8,
      border = "none",
    })
    local results, calls, hidden = {}, 0, nil
    local function record_result(value)
      results[#results + 1] = value
    end
    local source = {
      _on_model_change = function()
        return function()
          record_result("source off")
        end
      end,
      _membership = function()
        calls = calls + 1
        if calls == 2 and route ~= "visible" then
          hidden = route == "owner" and owner or api.nvim_get_current_win()
          api.nvim_win_set_config(hidden, { hide = true })
        end
        return true, true
      end,
    }
    local token = {
      on_cancel = function()
        return function()
          record_result("token off")
        end
      end,
      is_cancelled = function()
        if hidden then
          assert(api.nvim_win_get_config(hidden).hide)
          api.nvim_win_set_config(hidden, { hide = false })
          hidden = nil
        end
        return false
      end,
    }
    local h = confirm({
      title = "Approve?",
      owner_win = owner,
      cancel_on = token,
      bind = { widget = source, id = "x" },
    }, record_result)
    if h:is_open() then
      keys("l<CR>")
    end
    api.nvim_win_close(owner, true)
    expect({ route == "visible", "token off", "source off" }, results, route)
    expect(false, h:is_open(), "opening request settled")
  end
end

function cases.confirm_owner_during_subscription()
  local owner = api.nvim_open_win(0, true, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 40,
    height = 8,
    border = "none",
  })
  local results = {}
  local token = {
    on_cancel = function()
      api.nvim_win_set_config(owner, { hide = true })
      return function()
        results[#results + 1] = "off"
      end
    end,
    is_cancelled = function()
      api.nvim_win_set_config(owner, { hide = false })
      return false
    end,
  }
  local h = devon.confirm({ title = "Approve?", owner_win = owner, cancel_on = token }, function(ok)
    results[#results + 1] = ok
  end)
  if h:is_open() then
    keys("l<CR>")
  end
  api.nvim_win_close(owner, true)
  expect({ false, "off" }, results, "owner hidden by subscription")
end

function cases.confirm_native_visibility()
  attached(function(ui)
    for _, route in ipairs({
      "dialog",
      "selected",
      "owner",
      "query",
      "reshow",
      "final_enter",
      "unload",
      "cleanup",
      "closed",
      "visible",
    }) do
      ui.exec(
        [[
        local api, route = vim.api, ...
        events = {}
        local function report(value) events[#events + 1] = value end
        local host = api.nvim_get_current_win()
        local owner = api.nvim_open_win(0, true, {
          relative="editor", row=0, col=0, width=24, height=6, border="none",
        })
        local function hide(id) api.nvim_win_set_config(id, {hide=true}) end
        local token = {
          on_cancel = function() return function() report("release") end end,
          is_cancelled = function()
            if dialog and dialog.phase == "finishing" then
              if route == "query" then hide(owner) end
              if route == "final_enter" then
                hide(owner)
                api.nvim_set_current_win(host)
                api.nvim_win_set_config(owner, {hide=false})
              end
              if route == "reshow" then api.nvim_win_set_config(owner, {hide=false}) end
            end
            return false
          end,
        }
        dialog = nil
        local source = {
          _membership = function()
            if dialog and dialog.phase == "finishing" then
              if route == "reshow" then hide(owner) end
              if route == "cleanup" then api.nvim_win_set_config(owner, {hide=false}) end
            end
            return true, true
          end,
          _on_model_change = function() return function() report("unbound") end end,
        }
        dialog = require("devon").confirm({title="Approve?", owner_win=owner, cancel_on=token,
          bind={widget=source, id="x"}},
          function(value) report("done " .. tostring(value)) end)
        local id = api.nvim_get_current_win()
        dialog:on("cancel", function() report("cancel") end)
        dialog:on("confirm", function() report("confirm") end)
        dialog:on("close", function(value) report("close " .. tostring(value)) end)
        dialog:on("select", function() if route == "selected" then hide(id) end end)
        if route == "cleanup" then
          api.nvim_create_autocmd("WinClosed", {
            pattern=tostring(id), once=true, callback=function() hide(owner) end,
          })
        end
        local observed
        if route == "unload" or route == "final_enter" then
          if route == "unload" then
            api.nvim_create_autocmd("BufUnload", {
              buffer=0, once=true, callback=function() hide(owner) end,
            })
          end
          api.nvim_create_autocmd(route=="unload" and "BufWipeout" or "WinEnter", {
            callback=function()
              if api.nvim_win_get_config(owner).hide then
                observed=true
                if route=="unload" then api.nvim_win_set_config(owner,{hide=false}) end
                return true
              end
            end,
          })
        end
        if route == "dialog" then hide(id); assert(api.nvim_get_current_win() == id) end
        if route == "owner" then hide(owner) end
        if route == "closed" then api.nvim_win_close(owner, true) end
        cleanup = function()
          if route=="unload" or route=="final_enter" then assert(observed,route) end
          assert(not dialog:is_open() and not api.nvim_win_is_valid(id))
          if api.nvim_win_is_valid(owner) then api.nvim_win_close(owner, true) end
          return events
        end
      ]],
        route
      )
      if route ~= "closed" then
        ui.input("l<CR>")
      end
      ui.eventually("settle " .. route, "return { #events >= 4, events }")
      local yes = route == "visible"
      expect({
        yes and "confirm" or "cancel",
        "close " .. tostring(yes),
        "done " .. tostring(yes),
        "release",
        "unbound",
      }, ui.exec("return cleanup()"), route)
    end
  end)
end

function cases.confirm_keyboard_navigation_and_presentation()
  for _, check in ipairs({
    { "<CR>", false, {} },
    { "<Right><CR>", true, { "confirm" } },
    { "l<CR>", true, { "confirm" } },
    { "l<Left><CR>", false, { "confirm", "cancel" } },
    { "lh<CR>", false, { "confirm", "cancel" } },
    { "<Tab><CR>", true, { "confirm" } },
    { "<S-Tab><CR>", true, { "confirm" } },
    { "l<Tab><CR>", false, { "confirm", "cancel" } },
    { "l<S-Tab><CR>", false, { "confirm", "cancel" } },
  }) do
    local events, choices = {}, {}
    local handle = confirm(
      { title = "Approve?", confirm_label = "Same", cancel_label = "Same" },
      record(events, "done")
    )
    local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
    local config = api.nvim_win_get_config(winid)
    expect(40, config.width, "short auto confirmation uses its minimum width")
    expect(70, config.zindex, "default confirmation zindex")
    expect("center", config.title_pos, "default title alignment")
    expect(false, vim.bo[bufnr].modifiable, "confirmation buffer is read-only")
    for _, key in ipairs({ "l", "h", "<CR>", "<Tab>", "<Esc>", "q" }) do
      expect(0, mapping(bufnr, key).nowait, "keymap waits for longer sequences")
    end
    handle:on("select", function(choice)
      choices[#choices + 1] = choice
    end)
    local outcome = check[2] and "confirm" or "cancel"
    watch_terminal(handle, outcome, events)
    expect({}, choices, "initial selection does not emit a change")
    keys(check[1])
    still_closed(handle, bufnr)
    expect(check[3], choices, "choice changes with " .. check[1])
    expect(expected_terminal(outcome, arguments(), check[2]), events, "Enter uses the enum choice")
  end

  local events, choices = {}, {}
  local handle = confirm({ title = "Update?", message = "before" }, record(events, "done"))
  local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
  handle:on("select", function(choice)
    choices[#choices + 1] = choice
  end)
  keys("l")
  handle:update({
    title = "Updated?",
    message = "first\n" .. string.rep("字", 55),
    confirm_label = "Yes",
    cancel_label = "Back",
  })
  expect({ "confirm", "cancel" }, choices, "wording changes reset choice and emit select")
  expect(80, api.nvim_win_get_config(winid).width, "auto width is clamped")
  local body = table.concat(contents(bufnr), "\n")
  for _, label in ipairs({ "first", "字", "Yes", "Back" }) do
    assert(body:find(label, 1, true), label .. " is visible as real buffer text")
  end
  keys("<CR>")
  expect({ { "done", arguments(false) } }, events, "changed wording requires a fresh confirmation")
end

function cases.confirm_only_accepts_current_wording()
  for _, fixture in ipairs({
    { patches = { { message = "Second request" } }, confirmed = false },
    {
      patches = { { message = "Second request" }, { message = "First request" } },
      confirmed = false,
    },
    { patches = { { message = "First request" }, {} }, confirmed = true },
  }) do
    local events = {}
    local handle =
      confirm({ title = "Approve?", message = "First request" }, record(events, "done"))
    local bufnr = api.nvim_get_current_buf()
    handle:on("confirm", record(events, "confirm"))
    watch_terminal(handle, "cancel", events)
    keys("l")
    from_fast_event(function()
      vim.schedule(function()
        assert(contents(bufnr)[1]:find("First request", 1, true), "the update is still queued")
        keys("<CR>")
      end)
      for _, patch in ipairs(fixture.patches) do
        handle:update(patch)
      end
    end)
    still_closed(handle, bufnr)
    local outcome = fixture.confirmed and "confirm" or "cancel"
    expect(
      expected_terminal(outcome, arguments(), fixture.confirmed),
      events,
      "Enter checks invoked wording"
    )
  end

  local events = {}
  local handle = confirm({ title = "Approve?", message = "First request" }, record(events, "done"))
  local bufnr = api.nvim_get_current_buf()
  watch_terminal(handle, "confirm", events)
  keys("l")
  from_fast_event(function()
    handle:update({ message = "Second request" })
    handle:update({ confirm_label = "Proceed" })
  end)
  assert(contents(bufnr)[1]:find("Second request", 1, true), "disjoint patches retain the message")
  assert(contents(bufnr)[2]:find("[Cancel]", 1, true), "updated wording preselects Cancel")
  keys("l<CR>")
  expect(
    expected_terminal("confirm", arguments(), true),
    events,
    "a new explicit choice can confirm"
  )
end

function cases.modal_updates_follow_invocation_order()
  for _, kind in ipairs({ "prompt", "confirm" }) do
    local events, choices = {}, {}
    local open = kind == "prompt" and prompt or confirm
    local handle = open({ title = "Initial" }, record(events, "done"))
    local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
    watch_terminal(handle, "cancel", events)
    if kind == "confirm" then
      handle:on("select", function(choice)
        choices[#choices + 1] = choice
      end)
      keys("l")
    end
    from_fast_event(function()
      vim.schedule(function()
        local latest = { title = "Newer title" }
        if kind == "confirm" then
          latest.confirm_label = "Proceed"
        end
        handle:update(latest)
      end)
      local earlier = { title = "Older title" }
      if kind == "prompt" then
        earlier.prompt = "Fast prefix "
      else
        earlier.message = "Fast message"
        earlier.cancel_label = "Go back"
      end
      handle:update(earlier)
    end)
    local title = vim.inspect(api.nvim_win_get_config(winid).title)
    assert(title:find("Newer title", 1, true), kind .. " keeps the last invoked title")
    if kind == "prompt" then
      local marks = api.nvim_buf_get_extmarks(bufnr, -1, 0, -1, { details = true })
      assert(vim.inspect(marks):find("Fast prefix", 1, true), "the earlier prompt prefix survives")
    else
      local body = table.concat(contents(bufnr), "\n")
      for _, value in ipairs({ "Fast message", "[Go back]", "Proceed" }) do
        assert(body:find(value, 1, true), "the confirmation displays " .. value)
      end
      expect({ "confirm", "cancel" }, choices, "wording changes reset the choice once")
    end

    from_fast_event(function()
      vim.schedule(function()
        if kind == "confirm" then
          keys("<CR>")
        else
          handle:cancel()
        end
      end)
      handle:update({ title = "Late update" })
    end)
    handle:update({ title = "After settlement" })
    still_closed(handle, bufnr)
    local result
    if kind == "confirm" then
      result = false
    end
    expect(expected_terminal("cancel", arguments(), result), events, "settlement ignores late work")
  end
end

function cases.confirm_cancel_paths()
  local origin = api.nvim_get_current_win()
  for _, route in ipairs({
    "escape",
    "q",
    "external",
    "background",
    "cancel",
    "close",
    "all",
    "client",
    "token",
    "fast",
  }) do
    local events = {}
    local token = guard.token()
    local handle =
      confirm({ title = "Approve?", cancel_on = token, client = "confirm" }, record(events, "done"))
    local winid, bufnr = api.nvim_get_current_win(), api.nvim_get_current_buf()
    watch_terminal(handle, "cancel", events)
    keys("l")
    local expected_focus = origin
    if route == "escape" or route == "q" then
      keys(route == "escape" and "<Esc>" or "q")
    elseif route == "external" or route == "background" then
      if route == "background" then
        expected_focus =
          api.nvim_open_win(api.nvim_win_get_buf(origin), false, { win = origin, split = "right" })
        api.nvim_set_current_win(expected_focus)
      end
      api.nvim_win_close(winid, true)
    elseif route == "all" then
      devon.close_all()
    elseif route == "client" then
      devon.close_all({ client = "unrelated" })
      assert(handle:is_open(), "other clients cannot close the confirmation")
      devon.close_all({ client = "confirm" })
    elseif route == "fast" then
      local timer = assert(vim.uv.new_timer())
      timer:start(0, 0, function()
        assert(vim.in_fast_event(), "using a real fast event")
        timer:close()
        token:cancel()
      end)
    elseif route == "token" then
      token:cancel()
    else
      handle[route](handle)
    end
    wait_for(function()
      return #events >= 3
    end, "confirmation did not cancel via " .. route)
    handle:cancel()
    token:cancel()
    drain()
    expect(
      expected_terminal("cancel", arguments(), false),
      events,
      "cancel exactly once via " .. route
    )
    still_closed(handle, bufnr)
    expect(expected_focus, api.nvim_get_current_win(), "focus after " .. route)
    if route == "background" then
      api.nvim_win_close(expected_focus, true)
    end
  end
end

function cases.confirm_bind_membership()
  local tree = require("devon.tree").new()
  local function nodes(with_child)
    return {
      {
        id = "root",
        label = "Root",
        children = with_child and { { id = "child", label = "Child" } } or nil,
      },
    }
  end
  tree:render(nodes(true))
  tree:expand("root")
  local calls = {}
  local handle =
    confirm({ title = "Approve?", bind = { widget = tree, id = "child" } }, record(calls, "done"))
  tree:collapse("root")
  assert(handle:is_open(), "collapsed child remains present")
  tree:batch(function()
    tree:render(nodes(false))
    expect(
      { { "done", arguments(false) } },
      calls,
      "removal cancels synchronously inside the batch"
    )
  end)

  tree:render(nodes(true))
  tree:expand("root")
  calls = {}
  handle = confirm(
    { title = "Approve?", bind = { widget = tree, id = "child", cancel_on_hidden = true } },
    record(calls, "done")
  )
  tree:collapse("root")
  expect(false, handle:is_open(), "opt-in collapse cancels")
  expect({ { "done", arguments(false) } }, calls, "collapse cancels once")
  tree:destroy()

  local tbl = require("devon.table").new({ columns = { { id = "name", title = "Name" } } })
  local row = { id = "row", cells = { name = "Visible" } }
  local token = guard.token()
  tbl:render({ row })
  calls = {}
  handle = confirm({ title = "Approve?", cancel_on = token }, record(calls, "done"))
  tbl:render({})
  assert(handle:is_open(), "external filtering alone leaves a token-only dialog open")
  token:cancel()
  expect({ { "done", arguments(false) } }, calls, "backend token cancels the filtered dialog")
  for _, token_first in ipairs({ true, false }) do
    tbl:render({ row })
    token, calls = guard.token(), {}
    handle = confirm({
      title = "Approve?",
      cancel_on = token,
      bind = { widget = tbl, id = "row" },
    }, record(calls, "done"))
    local drop = function()
      tbl:render({})
    end
    local cancel = function()
      token:cancel()
    end
    local first, second = drop, cancel
    if token_first then
      first, second = cancel, drop
    end
    first()
    expect(false, handle:is_open(), "either cancellation source settles immediately")
    second()
    expect({ { "done", arguments(false) } }, calls, "second cancellation source cannot resettle")
  end
  tbl:render({ row })
  calls = {}
  handle =
    confirm({ title = "Approve?", bind = { widget = tbl, id = "row" } }, record(calls, "done"))
  local timer = assert(vim.uv.new_timer())
  timer:start(0, 0, function()
    assert(vim.in_fast_event(), "model change runs in a real fast event")
    timer:close()
    tbl:render({})
    tbl:render({ row })
  end)
  wait_for(function()
    return #calls == 1
  end, "a fast-event removal must cancel even if the row reappears before delivery")
  expect(false, handle:is_open(), "membership loss cancels the original dialog")
  expect({ { "done", arguments(false) } }, calls, "fast-event model cancellation settles once")
  tbl:destroy()
end

function cases.confirm_checks_membership_immediately_and_before_submit()
  local present, visible, listeners = true, true, 0
  local widget = {
    _membership = function()
      return present, visible
    end,
    _on_model_change = function()
      listeners = listeners + 1
      return function()
        listeners = listeners - 1
      end
    end,
  }
  for _, initial in ipairs({ false, true }) do
    present = initial
    local events = {}
    local handle = confirm({
      title = "Approve?",
      bind = { widget = widget, id = "row" },
    }, record(events, "done"))
    if initial then
      present = false
      keys("l<CR>")
    end
    expect(false, handle:is_open(), "missing item prevents confirmation")
    expect(
      { { "done", arguments(false) } },
      events,
      "membership checked before a success can be delivered"
    )
    expect(0, listeners, "model subscription removed")
  end
  local token = guard.token()
  token:cancel()
  local events = {}
  local handle = confirm({ title = "Approve?", cancel_on = token }, record(events, "done"))
  expect(false, handle:is_open(), "pre-cancelled token settles before open returns")
  expect({ { "done", arguments(false) } }, events, "pre-cancelled token delivers once")
end

function cases.modal_event_errors_and_unsubscribe()
  for _, open in ipairs({ prompt, confirm }) do
    for _, scenario in ipairs({ "ok", "listener_errors", "done_error" }) do
      local first_error, close_error, done_error = {}, {}, {}
      local origin = api.nvim_get_current_win()
      local events, handle, bufnr = {}
      local result
      if open == confirm then
        result = false
      end
      handle = open({ title = "Cancel safely" }, function(...)
        record(events, "done")(...)
        if scenario == "done_error" or scenario == "listener_errors" then
          error(done_error, 0)
        end
      end)
      bufnr = api.nvim_get_current_buf()
      local locked = false
      api.nvim_create_autocmd("BufWipeout", {
        buffer = bufnr,
        once = true,
        callback = function()
          locked = not vim.bo[bufnr].modifiable
        end,
      })
      fails(function()
        handle:on("unknown", function() end)
      end, "unknown")
      local unsubscribe
      handle:on("cancel", function(...)
        still_closed(handle, bufnr)
        assert(locked, "scratch buffer was locked before disposal")
        expect(origin, api.nvim_get_current_win(), "outcome listener runs after focus restoration")
        record(events, "cancel 1")(...)
        unsubscribe()
        unsubscribe()
        handle:close()
        if scenario == "listener_errors" then
          error(first_error, 0)
        end
      end)
      unsubscribe = handle:on("cancel", record(events, "unsubscribed"))
      handle:on("cancel", record(events, "cancel 2"))
      handle:on("close", function(...)
        record(events, "close 1")(...)
        if scenario == "listener_errors" then
          error(close_error, 0)
        end
      end)
      handle:on("close", record(events, "close 2"))
      local ok, err = pcall(handle.cancel, handle)
      expect(scenario == "ok", ok, "callback failures propagate only at the end")
      if scenario ~= "ok" then
        assert(
          rawequal(scenario == "listener_errors" and first_error or done_error, err),
          "original error preserved"
        )
      end
      handle:cancel()
      handle:close()
      expect({
        { "cancel 1", arguments() },
        { "cancel 2", arguments() },
        { "close 1", arguments(result) },
        { "close 2", arguments(result) },
        { "done", arguments(result) },
      }, events, "terminal outcome, close and done dispatch in order")
    end
  end
end

function cases.modal_option_validation()
  local wins, buffers = api.nvim_list_wins(), api.nvim_list_bufs()
  expect(true, devon.has("confirm.preview"), "preview capability")
  for _, reserved in ipairs({ "preview", "on_regenerate", "arm_delay_ms", "enabled", "reason" }) do
    for _, value in ipairs({ false, 0 }) do
      fails(function()
        confirm({ title = "Approve?", [reserved] = value }, function() end)
      end, "preview")
    end
  end
  fails(function()
    confirm({}, function() end)
  end, "title")
  fails(function()
    prompt({ debounce_ms = -1 }, function() end)
  end, "debounce_ms")
  fails(function()
    prompt({}, false)
  end, "done")
  expect(wins, api.nvim_list_wins(), "invalid options open no windows")
  expect(buffers, api.nvim_list_bufs(), "invalid options allocate no buffers")
  local handle = confirm({ title = "Approve?" }, function() end)
  expect(nil, handle:mark_stale(), "ordinary confirmations cannot regenerate")
  expect(nil, handle:approved(), "no reviewed target")
  for _, reserved in ipairs({ "preview", "on_regenerate", "arm_delay_ms", "enabled", "reason" }) do
    for _, value in ipairs({ false, 0 }) do
      fails(function()
        handle:update({ [reserved] = value })
      end, "preview")
    end
  end
  handle:close()
end

function cases.prompt_from_terminal_mode()
  local scenarios = {
    {
      name = "float_sync_burst",
      surface = "float",
      trigger = "sync",
      burst = true,
      expected = "abhello",
    },
    { name = "float_timer", surface = "float", trigger = "timer", expected = "hello" },
    { name = "float_schedule", surface = "float", trigger = "schedule", expected = "hello" },
    {
      name = "embedded_sync_burst",
      surface = "embedded",
      trigger = "sync",
      burst = true,
      expected = "abhello",
    },
    { name = "embedded_timer", surface = "embedded", trigger = "timer", expected = "hello" },
    { name = "float_normal_esc", surface = "float", trigger = "sync", esc_behavior = "normal" },
    {
      name = "embedded_normal_esc",
      surface = "embedded",
      trigger = "sync",
      esc_behavior = "normal",
    },
    { name = "float_imm_cancel", surface = "float", trigger = "sync", immediate = "cancel" },
    { name = "embedded_imm_cancel", surface = "embedded", trigger = "sync", immediate = "cancel" },
    {
      name = "float_eventignore_all",
      surface = "float",
      trigger = "sync",
      eventignore = "all",
      expected = "hello",
    },
    {
      name = "float_key_i_entry",
      surface = "float",
      trigger = "sync",
      enter = "key_i",
      burst = true,
      expected = "abhello",
    },
  }
  for _, spec in ipairs(scenarios) do
    attached(function(ui)
      ui.exec(
        [[
        local spec = ...
        api, fn, d = vim.api, vim.fn, require("devon")
        vim.cmd("vsplit")
        term_win = api.nvim_get_current_win()
        term_buf = api.nvim_create_buf(false, true)
        api.nvim_win_set_buf(term_win, term_buf)
        term_job = fn.jobstart({ "/bin/sh", "-c", "exec cat" }, { term = true })
        assert(term_job > 0)
        assert(vim.wait(1000, function()
          return vim.bo[term_buf].buftype == "terminal" and fn.jobwait({ term_job }, 0)[1] == -1
        end))
        if spec.surface == "embedded" then
          form = d.layout.new({ mode = "float", panes = { { name = "entry", title = "Entry" } } })
          assert(form:open())
          pane = form:pane("entry")
          api.nvim_set_current_win(term_win)
        end
        init_lines = api.nvim_buf_get_lines(term_buf, 0, -1, true)
        on_key_before = vim.on_key()
        cmdline_events, insert_enters = 0, 0
        api.nvim_create_autocmd({ "CmdlineEnter", "CmdlineLeave" }, {
          callback = function()
            cmdline_events = cmdline_events + 1
          end,
        })
        api.nvim_create_autocmd("InsertEnter", {
          callback = function()
            insert_enters = insert_enters + 1
          end,
        })
        function prepare_count()
          local n = 0
          vim.uv.walk(function(h)
            if vim.uv.handle_get_type(h) == "prepare" then
              n = n + 1
            end
          end)
          return n
        end
        prep_before = prepare_count()
        results = {}
        function open_prompt()
          if spec.eventignore then
            vim.o.eventignore = spec.eventignore
          end
          local opts = {
            title = "Terminal Prompt",
            default = spec.burst and "ab" or nil,
            esc_behavior = spec.esc_behavior,
            pane = pane,
          }
          handle = d.prompt(opts, function(val)
            vim.o.eventignore = ""
            results[#results + 1] = val == nil and "NIL" or val
          end)
          pbuf = api.nvim_get_current_buf()
          if spec.immediate == "cancel" then
            handle:cancel()
          end
        end
        vim.keymap.set("t", "<F6>", function()
          if spec.trigger == "schedule" then
            vim.schedule(open_prompt)
          else
            open_prompt()
          end
        end, { buffer = term_buf, silent = true })
        api.nvim_set_current_win(term_win)
        if spec.enter ~= "key_i" then
          vim.cmd.startinsert()
        end
        ]],
        spec
      )
      if spec.enter == "key_i" then
        ui.input("i")
      end
      ui.eventually(
        spec.name .. " terminal mode",
        [[return { vim.api.nvim_get_mode().mode == "t" }]]
      )
      if spec.trigger == "timer" then
        ui.exec([[vim.defer_fn(open_prompt, 10)]])
      elseif spec.burst then
        ui.input("<F6>hello<CR>")
      else
        ui.input("<F6>")
      end
      if spec.immediate == "cancel" then
        ui.eventually(spec.name .. " immediate cancel", [[return { #results == 1 }]])
      elseif spec.burst then
        ui.eventually(spec.name .. " burst submit", [[return { #results == 1 }]])
      elseif spec.esc_behavior == "normal" then
        ui.eventually(spec.name .. " prompt insert", [[return { vim.fn.mode() == "i" }]])
        ui.input("<Esc>")
        ui.eventually(spec.name .. " prompt normal", [[return { vim.fn.mode() == "n" }]])
        vim.wait(30)
        expect(
          { "n", true, 0 },
          ui.exec([[return { vim.fn.mode(), handle:is_open(), #results }]]),
          spec.name .. " stays in normal mode"
        )
        ui.input("q")
        ui.eventually(spec.name .. " normal cancel", [[return { #results == 1 }]])
      else
        ui.eventually(spec.name .. " prompt insert", [[return { vim.fn.mode() == "i" }]])
        ui.input("hello<CR>")
        ui.eventually(spec.name .. " submit", [[return { #results == 1 }]])
      end
      ui.eventually(
        spec.name .. " terminal nt mode",
        [[return { vim.api.nvim_get_mode().mode == "nt" and vim.api.nvim_get_current_win() == term_win }]]
      )
      local expected_res = spec.expected or "NIL"
      local expected_inserts = (spec.immediate == "cancel" or spec.eventignore == "all") and 0 or 1
      expect(
        { { expected_res }, true, "nt", true, true, true, 0, 0, expected_inserts },
        ui.exec([[
          local untouched = vim.deep_equal(init_lines, api.nvim_buf_get_lines(term_buf, 0, -1, true))
          local alive = fn.jobwait({ term_job }, 0)[1] == -1
          local out = {
            results,
            api.nvim_get_current_win() == term_win,
            api.nvim_get_mode().mode,
            untouched,
            alive,
            vim.on_key() == on_key_before,
            prepare_count() - prep_before,
            cmdline_events,
            insert_enters,
          }
          if form then
            form:destroy()
          end
          fn.jobstop(term_job)
          fn.jobwait({ term_job }, 2000)
          return out
        ]]),
        spec.name
      )
    end)
  end
end

dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/review.lua").register(
  cases,
  keys,
  drain,
  from_fast_event
)

vim.o.columns, vim.o.lines = 120, 40
if arg[1] then
  assert(cases[arg[1]], "unknown modal case " .. arg[1])()
  return
end

-- These attached editors spend most of the test waiting for a quiet
-- input boundary. Overlap that wait with the remaining modal cases.
local independent = "prompt_commit_without_safe_state"
local child = vim.system({
  vim.v.progpath,
  "--headless",
  "-u",
  "NONE",
  "-i",
  "NONE",
  "-n",
  "--noplugin",
  "-l",
  fn.fnamemodify(arg[0], ":p"),
  independent,
  vim.o.runtimepath,
}, { text = true })
cases[independent] = nil
local names = vim.tbl_keys(cases)
table.sort(names)
local failures = {}
for _, name in ipairs(names) do
  -- A test of an initial refusal must run without an insert request left by a prior case.
  vim.cmd.stopinsert()
  vim.v.errmsg = ""
  local ok, err = xpcall(cases[name], debug.traceback)
  if not ok then
    failures[#failures + 1] = name .. "\n" .. err
    break
  end
end
local result = child:wait()
if result.code ~= 0 or result.signal ~= 0 then
  failures[#failures + 1] = ("%s (exit %d, signal %d)\n%s%s"):format(
    independent,
    result.code,
    result.signal,
    result.stdout or "",
    result.stderr or ""
  )
end
assert(#failures == 0, table.concat(failures, "\n"))
