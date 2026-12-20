local api, fn = vim.api, vim.fn
local devon = require("devon")
local buf = require("devon.buf")
local Log = require("devon.log")

local function expect(expected, actual, label)
  if not vim.deep_equal(expected, actual) then
    error(
      ("%s\nexpected %s\nactual   %s"):format(label, vim.inspect(expected), vim.inspect(actual)),
      2
    )
  end
end

local function wait_for(check, label)
  assert(vim.wait(2000, check, 1), label)
end

local function checkpoint()
  local reached = false
  vim.schedule(function()
    reached = true
  end)
  wait_for(function()
    return reached
  end, "scheduled checkpoint did not run")
end

local function patch(target, key, wrap, run)
  local original = target[key]
  target[key] = wrap(original)
  local ok, err = xpcall(run, debug.traceback)
  target[key] = original
  if not ok then
    error(err, 0)
  end
end

local function lines(bufnr)
  return api.nvim_buf_get_lines(bufnr, 0, -1, true)
end

local function expect_lines(log, expected)
  local bufnr = log:bufnr()
  vim.wait(2000, function()
    return log.state.queued_bytes == 0 and vim.deep_equal(expected, lines(bufnr))
  end, 1)
  expect(0, log.state.queued_bytes, "log queue has drained")
  expect(expected, lines(bufnr), "log buffer text")
end

local function caller_buffer(contents)
  local bufnr = api.nvim_create_buf(false, false)
  api.nvim_buf_set_lines(bufnr, 0, -1, true, contents)
  return bufnr
end

local function window(bufnr, row)
  local winid = api.nvim_open_win(bufnr, false, {
    relative = "editor",
    row = row,
    col = 0,
    width = 30,
    height = 4,
    border = "none",
  })
  vim.wo[winid].scrolloff = 0
  return winid
end

local function view(winid)
  return api.nvim_win_call(winid, fn.winsaveview)
end

local function move(winid, lnum, topline, col)
  api.nvim_win_call(winid, function()
    fn.winrestview({ lnum = lnum, topline = topline, col = col or 0 })
  end)
end

local function fast_event(run)
  local done, ok, err
  local handle
  handle = assert(vim.uv.new_async(function()
    handle:close()
    ok, err = xpcall(run, debug.traceback)
    done = true
  end))
  assert(handle:send())
  local delivered = vim.wait(2000, function()
    return done == true
  end, 1)
  if not handle:is_closing() then
    handle:close()
  end
  assert(delivered, "libuv did not deliver the async event")
  assert(ok, err)
end

local function streaming_and_owned_undo()
  local log = Log.new({ flush_ms = 0 })
  local bufnr = log:bufnr()
  local writes = 0
  local function inspect_write(original)
    return function(target, ...)
      if target == bufnr then
        writes = writes + 1
        expect(-1, vim.bo[target].undolevels, "owned undo is disabled before writing")
      end
      return original(target, ...)
    end
  end
  patch(api, "nvim_buf_set_lines", inspect_write, function()
    patch(api, "nvim_buf_set_text", inspect_write, function()
      local glyph = "界"
      log:append({ "pre " .. glyph:sub(1, 1), glyph:sub(2, 2) })
      log:append(glyph:sub(3) .. "\27")
      log:append({ "[31", "m红\27[0", "m\r" })
      log:append("\n")
      log:append({ "100%\r", "\27]8;;exa", "mple\27", "\\done\27]0;title", "\7\n" })
      log:append("tab\tNUL\0BEL\7DEL\127\n")
      expect_lines(log, { "pre 界红", "done", "tab\tNUL BEL DEL " })
    end)
  end)
  assert(writes > 0, "owned write observer was exercised")
  expect("nofile", vim.bo[bufnr].buftype, "log uses a scratch buffer")
  expect(false, vim.bo[bufnr].modifiable, "owned display locks after the write")

  api.nvim_buf_delete(bufnr, { force = true })
  log:append({ "a malformed \240\159", "\n" })
  expect_lines(log, { "pre 界红", "done", "tab\tNUL BEL DEL ", "a malformed �" })
  local replacement = log:bufnr()
  assert(replacement ~= bufnr, "the first flush after a wipe uses a fresh buffer")
  log:destroy()
  expect(false, api.nvim_buf_is_valid(replacement), "destroy wipes owned scratch")
end

local function osc_termination()
  for _, fixture in ipairs({
    { name = "BEL", prefix = "", terminator = "\7" },
    { name = "ESC backslash", prefix = "\27", terminator = "\\" },
    { name = "CAN", prefix = "", terminator = "\24" },
    { name = "SUB", prefix = "", terminator = "\26" },
    { name = "CAN after ESC", prefix = "\27", terminator = "\24" },
    { name = "SUB after ESC", prefix = "\27", terminator = "\26" },
  }) do
    local log = Log.new({ flush_ms = 0 })
    local bufnr = log:bufnr()
    log:append("pre \27]0;")
    log:append("ignored" .. fixture.prefix)
    log:append(fixture.terminator .. "界\n")
    log:append("好\n")
    checkpoint()
    expect({ "pre 界", "好" }, lines(bufnr), fixture.name .. " resumes UTF-8 text after OSC")
    log:destroy()
  end
end

local function osc_interruption()
  for _, fixture in ipairs({
    { name = "CSI", chunks = { "\27", "[", "32m" } },
    { name = "new OSC", chunks = { "\27", "]0;still hidden", "\27", "\\" } },
  }) do
    local log = Log.new({ flush_ms = 0, max_partial_bytes = 16 })
    local bufnr = log:bufnr()
    log:append("before\nX\27]0;")
    log:append(string.rep("hidden", 512))
    expect("X", log.state.parser.partial, "the unterminated OSC does not consume the partial cap")
    for _, chunk in ipairs(fixture.chunks) do
      log:append(chunk)
    end
    log:append("甲乙\n")
    log:append("下一行\n")
    checkpoint()
    expect(
      { "before", "X甲乙", "下一行" },
      lines(bufnr),
      fixture.name .. " interrupts the malformed OSC"
    )
    log:destroy()
  end
end

local function csi_embedded_controls()
  local log = Log.new({ flush_ms = 0 })
  local bufnr = log:bufnr()
  log:append("BEL:\27[31")
  log:append("\7;1")
  log:append("m界\n")
  for _, fixture in ipairs({ { "CAN:", "\24" }, { "SUB:", "\26" } }) do
    local glyph = "好"
    log:append(fixture[1] .. "\27[38;")
    log:append(fixture[2] .. "ok" .. glyph:sub(1, 1))
    log:append(glyph:sub(2) .. "\n")
  end
  log:append("ordinary\7text\tdel\127\n")
  checkpoint()
  expect({
    "BEL:界",
    "CAN:ok好",
    "SUB:ok好",
    "ordinary text\tdel ",
  }, lines(bufnr), "split CSI control bytes do not reach the displayed text")
  log:destroy()
end

local function queue_and_partial_caps()
  local log = Log.new({ flush_ms = 0, max_lines = 2, max_queue_bytes = 8, max_partial_bytes = 5 })
  log:append({ "old\n", "bb\n", "\n", "new\n" })
  expect(8, log.state.queued_bytes, "the queue counts delimiters, including an empty line")
  expect_lines(log, { "", "new" })
  log:append("1234567\nabcdefghi")
  expect(6, log.state.queued_bytes, "clamped complete record plus delimiter")
  expect("abcde", log.state.parser.partial, "fragment has its own bound")
  expect_lines(log, { "new", "12345" })
  log:clear()
  log:append("new\n")
  expect_lines(log, { "new" })
  expect(0, log.state.queued_bytes, "drain clears the ingress charge")

  log:append("界界")
  expect("界", log.state.parser.partial, "an unterminated line clamps at a codepoint boundary")
  log:append("a")
  expect("界", log.state.parser.partial, "a clamped line keeps a prefix of the incoming text")
  log:append("\n")
  expect_lines(log, { "new", "界" })
  log:append("123456789\r好\n")
  expect_lines(log, { "界", "好" })
  log:destroy()

  for _, fixture in ipairs({
    { cap = 1, charge = 1, retained = "" },
    { cap = 5, charge = 4, retained = "界" },
  }) do
    log = Log.new({ flush_ms = 0, max_queue_bytes = fixture.cap })
    log:append("界界\n")
    expect(fixture.charge, log.state.queued_bytes, "oversize payload is charged after UTF-8 clamp")
    expect_lines(log, { fixture.retained })
    expect({ fixture.retained }, log.state.ring_lines, "oversize payload retains one complete line")
    log:destroy()
  end
end

local function first_append_in_fast_event()
  local log = Log.new({ flush_ms = 0, max_lines = 3, max_queue_bytes = 5, max_partial_bytes = 6 })
  local replacements, fast_calls, drains = {}, {}, 0
  for name, original in pairs(api) do
    if
      name:match("^nvim_buf_")
      or name:match("^nvim_win_")
      or name:match("^nvim_get_current_")
      or name == "nvim_create_buf"
      or name == "nvim_open_win"
      or name == "nvim_create_namespace"
    then
      replacements[name] = original
    end
  end
  for name, original in pairs(replacements) do
    api[name] = function(...)
      if vim.in_fast_event() then
        fast_calls[#fast_calls + 1] = name
      end
      return original(...)
    end
  end
  local ok, err = xpcall(function()
    patch(vim, "schedule", function(original)
      return function(callback)
        if vim.in_fast_event() then
          drains = drains + 1
        end
        return original(callback)
      end
    end, function()
      expect(nil, log.state.bufnr, "constructor leaves the scratch unallocated")
      fast_event(function()
        assert(vim.in_fast_event(), "the first append runs in a real fast event")
        for _ = 1, 1000 do
          log:append("old\n\n")
          assert(log.state.queued_bytes <= 5, "each fast append observes the queue budget")
        end
        log:append({ "界", "界\n\n", "progress\r", "final" })
        expect(5, log.state.queued_bytes, "fast ingress evicts older complete lines")
        expect("final", log.state.parser.partial, "fast ingress retains the overwritten partial")
        expect(nil, log.state.bufnr, "fast ingress has not allocated a buffer")
        expect({}, fast_calls, "fast ingress invokes zero buffer and window APIs")
        expect(1, drains, "fast ingress coalesces the drain across the burst")
      end)
      wait_for(function()
        return log.state.bufnr ~= nil and log.state.queued_bytes == 0
      end, "scheduled drain did not allocate the scratch and consume the queue")
    end)
  end, debug.traceback)
  for name, original in pairs(replacements) do
    api[name] = original
  end
  assert(ok, err)
  expect_lines(log, { "界", "" })
  log:append("\n")
  expect_lines(log, { "界", "", "fina" })
  log:destroy()
end

local function clear_resets_parser_and_preserves_overlay()
  local log = Log.new({ flush_ms = 0, max_lines = 2 })
  log:append("initial\n")
  expect_lines(log, { "initial" })
  for _, fixture in ipairs({
    { chunk = "stale\npartial\27]unterminated", ansi_mode = "osc", pending_cr = false },
    { chunk = "stale\npartial\r", ansi_mode = "text", pending_cr = true },
  }) do
    log:append(fixture.chunk)
    expect(6, log.state.queued_bytes, "clear fixture has pending complete output")
    expect(fixture.ansi_mode, log.state.parser.ansi_mode, "clear fixture ANSI mode")
    expect(fixture.pending_cr, log.state.parser.pending_cr, "clear fixture carriage return")
    log:clear()
    expect(0, log.state.queued_bytes, "clear removes pending lines")
    expect({}, log.state.ring_lines, "clear removes retained lines")
    expect("", log.state.parser.partial, "clear resets the partial line")
    expect("text", log.state.parser.ansi_mode, "clear resets the escape sequence")
    expect(false, log.state.parser.pending_cr, "clear resets the carriage return")
    expect({ "" }, lines(log:bufnr()), "clear removes visible log text")
    log:append("plain\n")
    expect_lines(log, { "plain" })
  end

  log:set_state("loading", "Waiting")
  expect_lines(log, { "... Waiting" })
  log:append("newer\n")
  wait_for(function()
    return log.state.queued_bytes == 0
  end, "incoming output did not drain under loading")
  expect({ "... Waiting" }, lines(log:bufnr()), "the drain preserves the loading overlay")
  log:set_state("error", { { "Failed", "DevonError" } })
  expect_lines(log, { "Failed" })
  log:append({ "old\n", "newest\n" })
  log:set_state("ready")
  expect({ "old", "newest" }, lines(log:bufnr()), "ready synchronously publishes bounded output")
  log:set_state("empty", "No output")
  expect_lines(log, { "No output" })
  log:append("stale\n\27]pending")
  log:clear()
  expect({ "No output" }, lines(log:bufnr()), "clear preserves a non-ready overlay")
  log:set_state("ready")
  expect_lines(log, { "" })
  log:destroy()
end

local function close_all_cancels_first_flush()
  for _, ingress in ipairs({ "main", "fast" }) do
    local client = "pending-" .. ingress
    local lent = caller_buffer({ "caller text" })
    local survivor = caller_buffer({ "survivor text" })
    local closed_lent = Log.new({ client = client, bufnr = lent, flush_ms = 0 })
    local closed_owned = Log.new({ client = client, flush_ms = 0 })
    local live = Log.new({ client = "survivor", bufnr = survivor, flush_ms = 0 })
    local partial = {}
    for _, prefix in ipairs({ "beg", "\228", "\27[", "\r" }) do
      partial[#partial + 1] = {
        prefix = prefix,
        lent = Log.new({ client = client, bufnr = lent, flush_ms = 0 }),
        owned = Log.new({ client = client, flush_ms = 0 }),
      }
    end
    local allocations, tick = 0, api.nvim_buf_get_changedtick(lent)
    local function append()
      closed_owned:append("unwanted scratch\n")
      closed_lent:append("unwanted write\n")
      live:append("visible output\n")
      for _, item in ipairs(partial) do
        item.lent:append(item.prefix)
        item.owned:append(item.prefix)
        assert(not item.owned.flush_pending and not item.owned.timer and not item.owned.state.bufnr)
      end
    end
    local function close()
      devon.close_all({ client = client })
      for _, item in ipairs(partial) do
        item.lent:append("end\n")
        item.owned:append("end\n")
      end
    end
    patch(api, "nvim_create_buf", function(original)
      return function(...)
        assert(not vim.in_fast_event(), "fast ingress allocates no buffers")
        allocations = allocations + 1
        return original(...)
      end
    end, function()
      if ingress == "fast" then
        fast_event(function()
          assert(vim.in_fast_event(), "ingress runs in a real fast event")
          vim.schedule(close)
          append()
        end)
      else
        append()
        close()
      end
      expect_lines(live, { "visible output" })
      checkpoint()
    end)
    for _, item in ipairs(partial) do
      assert(
        item.lent.state.destroyed and item.owned.state.destroyed,
        "partial stream survived close"
      )
      assert(not item.owned.state.bufnr)
    end
    expect({ "caller text" }, lines(lent), "closing before the first flush preserves caller text")
    expect(tick, api.nvim_buf_get_changedtick(lent), "the closed client performs zero writes")
    expect(0, allocations, "the first queued flush cannot allocate after client teardown")
    expect(nil, closed_owned.state.bufnr, "the closed log never has a scratch buffer")
    expect(nil, buf.record(lent), "the closed log never claims a writer")
    closed_owned:destroy()
    closed_lent:destroy()
    live:destroy()
    api.nvim_buf_delete(lent, { force = true })
    api.nvim_buf_delete(survivor, { force = true })
  end
end

local function rejected_target_is_never_reused()
  for _, allocated in ipairs({ false, true }) do
    for _, immediate in ipairs({ false, true }) do
      local old = Log.new({ client = "before", flush_ms = 0 })
      local b = old:bufnr()
      old:append("original\n")
      expect_lines(old, { "original" })
      old:detach()
      local tick = api.nvim_buf_get_changedtick(b)
      local log = Log.new({ client = "after", flush_ms = 0 })
      local prior
      if allocated then
        prior = log:bufnr()
        log:append("before\n")
        expect_lines(log, { "before" })
      end
      local ok, err = pcall(log.attach, log, {
        bufnr = b,
        attachment = "owned_display",
        on_dispose = function(dispose)
          if immediate then
            return dispose()
          end
          error("denied")
        end,
      })
      assert(ok == immediate and (ok or tostring(err):find("denied", 1, true)))
      assert(log.state.bufnr == prior, "rejected target was retained")
      if allocated then
        assert(buf.record(prior).writer_token == log.writer and log.writer)
      end
      log:append("after\n")
      expect_lines(log, allocated and { "before", "after" } or { "after" })
      assert(log:bufnr() ~= b and api.nvim_buf_get_changedtick(b) == tick)
      devon.close_all({ client = "before" })
      assert(not api.nvim_buf_is_valid(b))
      log:destroy()
    end
  end
end

local function direct_scratch_attachment()
  for _, detach in ipairs({ false, true }) do
    local source = Log.new({ client = "producer" })
    local b = source:bufnr()
    source:detach()
    local sink = Log.new({ client = "consumer" })
    local first, second = window(b, 0), window(b, 6)
    local function attach(w)
      local ctx =
        { pane = "output", generation = 1, bufnr = b, winid = w, attachment = "owned_display" }
      sink:attach(ctx)
      return ctx
    end
    local a, other = attach(first), attach(second)
    sink:set_state("loading", "successor")
    expect_lines(sink, { "... successor" })
    devon.close_all({ client = "producer" })
    sink:detach(a)
    assert(api.nvim_win_is_valid(second) and api.nvim_buf_is_valid(b))
    sink:set_state("error", "next")
    expect_lines(sink, { "next" })
    if detach then
      sink:detach(other)
      assert(not api.nvim_buf_is_valid(b))
    end
    devon.close_all({ client = "consumer" })
    assert(not api.nvim_buf_is_valid(b))
    sink:destroy()
  end
end

local function aborted_display_adoption()
  for _, route in ipairs({ "throw", "dispose", "partial", "later", "reader", "retry", "standalone" }) do
    local source = Log.new({ client = "original" })
    local b = source:bufnr()
    source:detach()
    local log = Log.new({ client = "new", bufnr = b, flush_ms = 0 })
    local reader = { bufnr = b, attachment = "owned_display" }
    if route == "partial" then
      log:append("beg")
    end
    if route == "reader" then
      log:attach(reader)
    end
    if route == "standalone" then
      log:append("before\n")
      expect_lines(log, { "before" })
    end
    local previous = buf.record(b).writer_token
    local function abort()
      local ok, err = pcall(log.attach, log, {
        bufnr = b,
        attachment = "owned_display",
        on_dispose = function(dispose)
          if route == "retry" then
            devon.close_all({ client = "original" })
          end
          if route == "later" then
            log:append("beg")
          end
          if route == "dispose" then
            return dispose()
          end
          error("attachment veto")
        end,
      })
      if route == "dispose" then
        assert(ok, err)
      else
        assert(not ok and tostring(err):find("attachment veto", 1, true), tostring(err))
      end
    end
    if route == "retry" then
      patch(api, "nvim_buf_delete", function(original)
        return function(target, ...)
          if target == b then
            error("delete veto")
          end
          return original(target, ...)
        end
      end, abort)
      assert(api.nvim_buf_is_valid(b) and log.registry_id)
    else
      abort()
    end
    assert(rawequal(previous, buf.record(b).writer_token), route)
    if route == "partial" or route == "later" then
      assert(log.registry_id and not log.scratch)
      log:append("end\n")
      expect_lines(log, { "begend" })
    end
    devon.close_all({ client = "original" })
    if route == "throw" or route == "dispose" then
      assert(not api.nvim_buf_is_valid(b), route)
      assert(not log.registry_id)
    else
      assert(api.nvim_buf_is_valid(b), route)
    end
    devon.close_all({ client = "new" })
    assert(not api.nvim_buf_is_valid(b), route)
    log:destroy()
  end
end

local function close_before_first_paint()
  for _, method in ipairs({ "clear", "set_state", "append" }) do
    for _, ingress in ipairs({ "fast", "locked", "main" }) do
      local b = caller_buffer({ "HOST" })
      local lent =
        Log.new({ client = "first", bufnr = b, attachment = "lent_display", flush_ms = 0 })
      local owned = Log.new({ client = "first", flush_ms = 0 })
      local live = Log.new({ client = "other", flush_ms = 0 })
      local tick = api.nvim_buf_get_changedtick(b)
      local function accept()
        for _, log in ipairs({ lent, owned }) do
          if method == "clear" then
            log:clear()
          elseif method == "append" then
            log:append("beg")
          else
            log:set_state("loading", "abc")
          end
        end
        live:append("beg")
      end
      local function close()
        devon.close_all({ client = "first" })
      end
      if ingress == "fast" then
        fast_event(function()
          vim.schedule(close)
          accept()
        end)
      elseif ingress == "locked" then
        local host = caller_buffer({ "trigger" })
        assert(api.nvim_buf_attach(host, false, {
          on_lines = function()
            accept()
            return true
          end,
        }))
        api.nvim_buf_set_lines(host, 0, -1, true, { "changed" })
        close()
        api.nvim_exec_autocmds("SafeState", {})
        api.nvim_buf_delete(host, { force = true })
      else
        accept()
        tick = api.nvim_buf_get_changedtick(b)
        close()
      end
      checkpoint()
      expect(tick, api.nvim_buf_get_changedtick(b), method .. " deferred paint " .. ingress)
      owned:append("end\n")
      lent:append("end\n")
      live:append("end\n")
      expect_lines(live, { "begend" })
      if ingress ~= "main" then
        expect({ "HOST" }, lines(b), method .. " " .. ingress)
      end
      expect(tick, api.nvim_buf_get_changedtick(b), "no late paint")
      for _, log in ipairs({ lent, owned }) do
        assert(
          log.state.destroyed and not log.registry_id and not log.timer and not log.flush_pending
        )
      end
      assert(not owned.scratch and not owned.state.bufnr)
      live:destroy()
      api.nvim_buf_delete(b, { force = true })
    end
  end
end

local function async_flush_waits_for_textlock()
  for _, delay in ipairs({ 0, 50 }) do
    for _, teardown in ipairs({ false, true }) do
      local host = caller_buffer({ "before edit" })
      local target = caller_buffer({ "caller text" })
      local log =
        Log.new({ bufnr = target, client = "locked-log", flush_ms = delay, max_queue_bytes = 10 })
      log:append("initial\n")
      expect_lines(log, { "initial" })
      local writer = assert(buf.record(target).writer_token)
      local tick = api.nvim_buf_get_changedtick(target)
      local calls, ingress_ok, ingress_err = 0, nil, nil
      assert(api.nvim_buf_attach(target, false, {
        on_lines = function()
          calls = calls + 1
        end,
      }))
      assert(api.nvim_buf_attach(host, false, {
        on_lines = function()
          ingress_ok, ingress_err = xpcall(function()
            fast_event(function()
              assert(vim.in_fast_event(), "log ingress is a real fast event")
              log:append({ "evicted\n", "published\n" })
              expect(10, log.state.queued_bytes, "fast ingress preserves the byte cap")
            end)
            -- Both immediate delivery and the one-shot timer can run in this nested loop.
            vim.wait(delay + 75, function()
              return false
            end, 1)
          end, debug.traceback)
          return true
        end,
      }))
      local previous_error = vim.v.errmsg
      api.nvim_buf_set_lines(host, 0, -1, true, { "host edit" })
      assert(ingress_ok, ingress_err)
      expect({ "host edit" }, lines(host), "the host edit succeeds")
      expect(
        previous_error,
        vim.v.errmsg,
        ("flush_ms=%d schedules no textlock error"):format(delay)
      )
      expect({ "initial" }, lines(target), "text is unchanged while the host holds the lock")
      expect(tick, api.nvim_buf_get_changedtick(target), "the locked flush makes no writes")

      if teardown then
        devon.close_all({ client = "locked-log" })
      end
      -- The input loop emits SafeState after the host edit returns. Drive that
      -- boundary explicitly from this non-interactive Lua runner.
      api.nvim_exec_autocmds("SafeState", {})
      if teardown then
        checkpoint()
        expect({ "initial" }, lines(target), "teardown cancels the deferred write")
        expect(0, calls, "the old log never writes after its grant is released")
        expect(nil, buf.record(target), "the old writer grant is released")
        local successor = Log.new({ bufnr = target, flush_ms = 0 })
        successor:append("successor\n")
        expect_lines(successor, { "successor" })
        local replacement = assert(buf.record(target).writer_token)
        assert(not rawequal(writer, replacement), "the successor receives its own writer grant")
        log:append("late\n")
        checkpoint()
        expect({ "successor" }, lines(target), "late work preserves the successor's text")
        assert(
          rawequal(replacement, buf.record(target).writer_token),
          "the successor keeps its grant"
        )
        successor:destroy()
      else
        expect_lines(log, { "initial", "published" })
        checkpoint()
        expect(1, calls, "the accepted output paints exactly once without another append")
        log:destroy()
      end
      api.nvim_buf_delete(host, { force = true })
      api.nvim_buf_delete(target, { force = true })
    end
  end
end

local function close_during_first_allocation()
  local display = caller_buffer({ "borrowed" })
  local other =
    Log.new({ client = "B", bufnr = display, attachment = "lent_display", flush_ms = 0 })
  other:append("other\n")
  expect_lines(other, { "other" })
  for _, scope in ipairs({ { client = "A" }, {} }) do
    for _, mount in ipairs({ false, true }) do
      for _, loading in ipairs({ false, true }) do
        local host = caller_buffer({ "HOST" })
        local winid = api.nvim_open_win(
          host,
          false,
          { relative = "editor", row = 0, col = 0, width = 25, height = 5, border = "none" }
        )
        local log = Log.new({ client = "A", flush_ms = 0 })
        if loading then
          log:set_state("loading", "wait")
        end
        local allocated, clean, err
        api.nvim_create_autocmd("BufNew", {
          once = true,
          callback = function(ev)
            allocated = ev.buf
            clean, err = pcall(devon.close_all, scope)
          end,
        })
        local ok = pcall(function()
          if mount then
            log:mount(winid)
          else
            log:bufnr()
          end
        end)
        assert(clean, err)
        log:append("late\n")
        checkpoint()
        assert(not ok and log.state.destroyed, "client cleanup must abort the first allocation")
        assert(not log.writer and not log.registry_id and not log.scratch and not log.state.bufnr)
        assert(not api.nvim_buf_is_valid(allocated) and not buf.record(allocated))
        expect(host, api.nvim_win_get_buf(winid), "host binding after interrupted allocation")
        expect({ "HOST" }, lines(host), "interrupted mount leaves host content intact")
        devon.close_all({ client = "A" })
        expect_lines(other, { "other" })
        api.nvim_win_close(winid, true)
        api.nvim_buf_delete(host, { force = true })
      end
    end
  end
  other:destroy()
  api.nvim_buf_delete(display, { force = true })
  local retry = Log.new({ client = "A", flush_ms = 0 })
  patch(buf, "create_scratch", function()
    return function()
      error("refused allocation")
    end
  end, function()
    assert(not pcall(retry.bufnr, retry))
    assert(not retry.registry_id and not retry.creating_scratch)
    retry:set_state("loading", "waiting")
    assert(not pcall(retry.bufnr, retry))
    devon.close_all()
    assert(not retry.state.destroyed, "failed creation did not leave an owned display")
  end)
  assert(api.nvim_buf_is_valid(retry:bufnr()))
  retry:set_state("ready")
  retry:append("retry\n")
  expect_lines(retry, { "retry" })
  devon.close_all({ client = "A" })
end

local function reentrant_log_creation()
  for _, route in ipairs({ "close", "fast", "main", "flush" }) do
    local log = Log.new({ flush_ms = 0, client = "creating" })
    log:set_state("loading", "working")
    local ok, err, created
    api.nvim_create_autocmd("BufNew", {
      once = true,
      callback = function(ev)
        created = ev.buf
        if route == "close" then
          ok, err = pcall(devon.close_all, { client = "creating" })
          return
        end
        ok, err = pcall(log.set_state, log, "error", "retry")
      end,
    })
    local function publish()
      log:append("done\n")
      if route ~= "flush" then
        log:set_state("ready")
      end
    end
    if route == "fast" then
      fast_event(publish)
    else
      publish()
    end
    checkpoint()
    assert(ok, err)
    if route == "close" then
      assert(log.state.destroyed and not log.scratch and not log.state.bufnr)
      assert(not api.nvim_buf_is_valid(created))
    else
      expect({ "retry" }, lines(assert(log.state.bufnr)), "newest state while allocating")
      log:set_state("ready")
      expect_lines(log, { "done" })
    end
    log:destroy()
  end
end

local function ready_from_fast_event()
  for _, lent in ipairs({ true, false }) do
    for _, route in ipairs({ "fast", "main", "timer", "close", "locked" }) do
      local b = lent and caller_buffer({ "HOST" }) or nil
      local function observers()
        return #api.nvim_get_autocmds({ event = "SafeState" })
      end
      local before = observers()
      local log =
        Log.new({ client = "ready", bufnr = b, flush_ms = route == "timer" and 5000 or 0 })
      log:set_state("loading", "working")
      local tick = b and api.nvim_buf_get_changedtick(b)
      if route == "timer" then
        log:append("first\n")
        checkpoint()
        assert(log.timer)
      end
      local function publish()
        if route == "close" then
          vim.schedule(function()
            devon.close_all({ client = "ready" })
          end)
        end
        if route ~= "locked" then
          log:append("done\n")
        end
        log:set_state("ready")
      end
      if route == "main" then
        publish()
      elseif route == "locked" then
        local host = caller_buffer({ "before" })
        local ok, err
        assert(api.nvim_buf_attach(host, false, {
          on_lines = function()
            ok, err = xpcall(function()
              log:append("done\n")
              checkpoint()
              fast_event(publish)
              checkpoint()
              expect(b, log.state.bufnr, "no locked allocation")
              if b then
                expect(tick, api.nvim_buf_get_changedtick(b), "no locked paint")
              end
            end, debug.traceback)
            return true
          end,
        }))
        api.nvim_buf_set_lines(host, 0, -1, true, { "after" })
        assert(ok, err)
        api.nvim_exec_autocmds("SafeState", {})
        checkpoint()
        expect({ "done" }, lines(assert(log.state.bufnr)), "ready after textlock")
        api.nvim_buf_delete(host, { force = true })
      else
        fast_event(publish)
      end
      checkpoint()
      if route == "close" then
        expect(nil, log.scratch, "no late scratch")
        if b then
          expect(tick, api.nvim_buf_get_changedtick(b), "no late write")
        end
      elseif route ~= "locked" then
        expect(
          route == "timer" and { "first", "done" } or { "done" },
          lines(assert(log.state.bufnr)),
          route
        )
        expect(nil, log.timer, "no pending timer")
      end
      log:destroy()
      expect(before, observers(), "no orphaned safe-state observer " .. route)
      if b then
        api.nvim_buf_delete(b, { force = true })
      end
    end
  end
end

local function deferred_log_paint_respects_textlock()
  for _, teardown in ipairs({ false, true }) do
    local host, target = caller_buffer({ "before" }), caller_buffer({ "lent" })
    local winid = window(target, 0)
    local log = Log.new()
    log:set_state("loading", "Pending")
    log:attach({
      pane = "log",
      winid = winid,
      bufnr = target,
      attachment = "lent_display",
      generation = 1,
      on_dispose = function()
        return function() end
      end,
    })
    local tick = api.nvim_buf_get_changedtick(target)
    assert(api.nvim_buf_attach(host, false, {
      on_lines = function()
        -- Both the queued first paint and a subsequent overlay must defer.
        checkpoint()
        log:set_state("error", "Latest")
        return true
      end,
    }))
    api.nvim_buf_set_lines(host, 0, -1, true, { "edited" })
    expect(tick, api.nvim_buf_get_changedtick(target), "no locked overlay writes")
    if teardown then
      log:destroy()
    end
    api.nvim_exec_autocmds("SafeState", {})
    checkpoint()
    expect({ teardown and "lent" or "Latest" }, lines(target), "only the live overlay paints")
    log:destroy()
    api.nvim_win_close(winid, true)
    api.nvim_buf_delete(host, { force = true })
    api.nvim_buf_delete(target, { force = true })
  end
end

local function independent_readers()
  local log = Log.new({ flush_ms = 0, max_lines = 12 })
  local text = {}
  for row = 1, 12 do
    text[row] = ("line %02d\n"):format(row)
  end
  log:append(text)
  local bufnr = log:bufnr()
  wait_for(function()
    return api.nvim_buf_line_count(bufnr) == 12
  end, "initial log has not drained")
  local reader, tail = window(bufnr, 0), window(bufnr, 6)
  move(reader, 7, 6, 2)
  move(tail, 12, 9, 2)
  expect(6, view(reader).topline, "reader starts above the tail")
  log:append("line 13\nline 14\n")
  wait_for(function()
    return lines(bufnr)[12] == "line 14"
  end, "reader fixture did not trim")
  expect("line 03", lines(bufnr)[1], "trim removes the oldest lines")
  expect({ 5, 2 }, api.nvim_win_get_cursor(reader), "reader stays on the logical line and column")
  expect(4, view(reader).topline, "reader keeps the logical top line")
  expect({ 12, 0 }, api.nvim_win_get_cursor(tail), "tail follows to the new last line")

  log:set_state("loading")
  log:append("line 15\n")
  wait_for(function()
    return log.state.queued_bytes == 0
  end, "hidden history did not trim")
  log:set_state("error")
  log:set_state("ready")
  expect({ 4, 2 }, api.nvim_win_get_cursor(reader), "returning to ready restores the reader")
  expect(3, view(reader).topline, "returning to ready accounts for rows trimmed under an overlay")
  expect({ 12, 0 }, api.nvim_win_get_cursor(tail), "tail continues following after an overlay")

  log:set_follow(false)
  log:append("line 16\n")
  wait_for(function()
    return lines(bufnr)[12] == "line 16"
  end, "follow-disabled fixture did not trim")
  expect({ 11, 0 }, api.nvim_win_get_cursor(tail), "disabled following pins the former tail")
  expect({ 3, 2 }, api.nvim_win_get_cursor(reader), "the other reader stays pinned")
  expect(2, view(reader).topline, "the other reader's top line stays pinned")
  api.nvim_win_close(reader, true)
  api.nvim_win_close(tail, true)
  log:destroy()
end

local function mixed_readers()
  local saved = vim.o.ambiwidth
  vim.o.ambiwidth = "double"
  local function run(route, mode, extra, raw_first, late, failure)
    local display
    if mode == "lent_display" then
      display = caller_buffer({ "host" })
    elseif mode == "owned_display" then
      display = buf.create_scratch()
    end
    local opts = { bufnr = display, attachment = mode, icons = "unicode", flush_ms = 0 }
    local log = Log.new(opts)
    if not late then
      log:set_state("loading", "abcdefgh")
    end
    local narrow
    if late == "mount-first" then
      narrow = window(0, 5)
      api.nvim_win_set_config(narrow, { width = 8, height = 3 })
      log:mount(narrow)
    end
    local b = log:bufnr()
    checkpoint()
    local token
    if not late then
      token = assert(buf.record(b).writer_token, "standalone log already owns the writer")
    end
    local wide = window(b, 0)
    narrow = narrow or window((failure == "redirect" or failure == "pin") and 0 or b, 5)
    api.nvim_win_set_config(wide, { width = 18, height = 3 })
    api.nvim_win_set_config(narrow, { width = 8, height = 3 })
    local diverted
    if failure then
      local ok, err
      if failure == "redirect" then
        diverted = caller_buffer({ "redirected" })
        api.nvim_create_autocmd("BufWinEnter", {
          buffer = b,
          once = true,
          callback = function()
            api.nvim_win_set_buf(narrow, diverted)
          end,
        })
        ok, err = pcall(log.mount, log, narrow)
        assert(api.nvim_win_get_buf(narrow) == diverted and api.nvim_win_get_buf(wide) == b)
      elseif failure == "registration" then
        ok, err = pcall(log.attach, log, {
          bufnr = b,
          winid = narrow,
          on_dispose = function()
            error("reader registration veto", 0)
          end,
        })
      else
        vim.wo[narrow].winfixbuf = true
        ok, err = pcall(log.mount, log, narrow)
        assert(api.nvim_win_get_buf(narrow) ~= b)
        vim.wo[narrow].winfixbuf = false
      end
      local reason = ({
        redirect = "raw log mount lost its window",
        registration = "reader registration veto",
        pin = "winfixbuf",
      })[failure]
      assert(not ok and tostring(err):find(reason, 1, true), tostring(err))
      local record = buf.record(b)
      assert(
        not (record and record.writer_token),
        "failed first mount released its provisional writer"
      )
    end
    local panel, dispose
    if extra == "layout" then
      panel = devon.layout.new({
        client = "pane",
        panes = { { name = "p", bufnr = b, attachment = mode or "owned_display", widget = log } },
      })
      assert(panel:open())
      dispose = function()
        panel:close()
      end
    elseif extra == "context" then
      local w, life = window(b, 10), devon.guard.token()
      api.nvim_win_set_config(w, { width = 12, height = 3 })
      log:attach({
        pane = "p",
        bufnr = b,
        winid = w,
        generation = 1,
        attachment = mode or "owned_display",
        on_dispose = function(callback)
          return life:on_cancel(callback)
        end,
      })
      dispose = function()
        life:cancel()
        api.nvim_win_close(w, true)
      end
    end
    if route == "retry" then
      patch(buf, "_watch_raw_window", function()
        return function()
          error("refuse watch")
        end
      end, function()
        local ok, err = pcall(log.mount, log, narrow)
        assert(not ok and tostring(err):find("refuse watch", 1, true))
      end)
      assert(
        rawequal(token, buf.record(b).writer_token),
        "rollback preserves the standalone writer"
      )
    elseif route == "mounted" then
      log:mount(wide)
    end
    if route ~= "direct" and late ~= "mount-first" then
      log:mount(narrow)
    end
    if late then
      token = assert(buf.record(b).writer_token, "mount acquired the writer")
      log:set_state("loading", "abcdefgh")
    end
    local function check(text)
      api.nvim_exec_autocmds("SafeState", {})
      checkpoint()
      expect(
        { text },
        lines(b),
        table.concat(
          { mode or "automatic", route, failure or extra or "raw", raw_first and "last" or "first" },
          " "
        )
      )
    end
    check("... abc>")
    assert(rawequal(token, buf.record(b).writer_token), "mount shares the standalone writer")
    local successor, replacement
    if route == "last" then
      api.nvim_win_close(wide, true)
    elseif route == "expired" then
      buf.detach(b, token)
    elseif route == "revoked" then
      buf.detach(b, token)
      successor = Log.new(opts)
      successor:set_state("loading", "new")
      replacement = assert(buf.record(b).writer_token)
      assert(not rawequal(replacement, token))
    elseif route == "hidden" then
      api.nvim_win_set_config(wide, { hide = true })
    end
    if dispose and not raw_first then
      dispose()
    end
    if route == "replace" then
      api.nvim_win_set_buf(narrow, caller_buffer({ "host" }))
    elseif route == "detach" then
      log:detach()
    else
      api.nvim_win_close(narrow, true)
    end
    if route == "handoff" then
      successor = Log.new({ icons = "unicode", flush_ms = 0 })
      panel:pane("p"):mount(successor)
      successor:set_state("loading", "new")
      replacement = assert(buf.record(b).writer_token)
      assert(not rawequal(replacement, token))
    elseif dispose and raw_first then
      dispose()
    end
    if route == "hidden" then
      checkpoint()
      api.nvim_win_set_config(wide, { hide = false })
    end
    if route == "revoked" or route == "handoff" then
      check("... new")
    elseif route == "detach" or route == "last" or route == "expired" then
      checkpoint()
      local record = buf.record(b)
      assert(not (record and record.writer_token), "the last mount releases its grant")
    else
      check("... abcdefgh")
      assert(rawequal(token, buf.record(b).writer_token), "keep the original writer")
      log:set_state("loading", "ABCDEFGH")
      check("... ABCDEFGH")
      log:detach()
    end
    local tick = api.nvim_buf_get_changedtick(b)
    log:set_state("loading", "late")
    checkpoint()
    expect(tick, api.nvim_buf_get_changedtick(b), "no writes after losing the grant")
    log:destroy()
    if successor then
      assert(rawequal(replacement, buf.record(b).writer_token))
      successor:destroy()
    end
    if panel then
      panel:destroy()
    end
    if route == "replace" then
      expect({ "host" }, lines(api.nvim_win_get_buf(narrow)), "preserve replacement buffer")
    end
    for _, id in ipairs({ wide, narrow }) do
      if api.nvim_win_is_valid(id) then
        api.nvim_win_close(id, true)
      end
    end
    if display then
      assert(api.nvim_buf_is_valid(display), "the caller retains the display")
      api.nvim_buf_delete(display, { force = true })
    end
    if diverted then
      api.nvim_buf_delete(diverted, { force = true })
    end
  end
  for _, route in ipairs({ "close", "replace", "direct", "mounted", "detach", "hidden", "last" }) do
    run(route)
    run(route, "lent_display")
    run(route, "owned_display")
  end
  for _, route in ipairs({ "revoked", "expired", "retry" }) do
    run(route, "lent_display")
    run(route, "owned_display")
  end
  for _, extra in ipairs({ "layout", "context" }) do
    for _, raw_first in ipairs({ false, true }) do
      run("close", nil, extra, raw_first)
      run("close", "lent_display", extra, raw_first)
      run("close", "owned_display", extra, raw_first)
    end
    for _, route in ipairs({ "expired", "revoked", "detach", "last" }) do
      run(route, "lent_display", extra, true)
    end
  end
  run("handoff", "lent_display", "layout", true)
  for _, mode in ipairs({ false, "lent_display", "owned_display" }) do
    for _, route in ipairs({ "close", "replace", "last", "detach" }) do
      run(route, mode or nil, nil, false, true)
      run(route, mode or nil, nil, false, "mount-first")
    end
    run("close", mode or nil, "layout", true, true)
    if mode then
      run("expired", mode, nil, false, true)
      run("revoked", mode, nil, false, true)
      run("expired", mode, nil, false, "mount-first")
      run("revoked", mode, nil, false, "mount-first")
    end
  end
  run("handoff", "lent_display", "layout", true, true)
  local function failed_with_revoked_writer(mode, route, stage)
    local target = mode == "lent_display" and caller_buffer({ "original" }) or buf.create_scratch()
    local log = Log.new({ bufnr = target, attachment = mode, flush_ms = 0 })
    local wide, narrow = window(log:bufnr(), 0), window(route == "attach" and target or 0, 5)
    local replacement, grant = caller_buffer({ "redirected" }), nil
    local label = table.concat({ mode, route, stage }, " ")
    local revoked_before = stage == "before" or stage == "prior-successor"
    if revoked_before then
      log:set_state("loading", "start")
      buf.detach(target, assert(buf.record(target).writer_token))
      if stage == "prior-successor" then
        local other = Log.new({ bufnr = target, attachment = mode, flush_ms = 0 })
        other:set_state("loading", "next")
        assert(
          lines(target)[1]:find("next", 1, true),
          "successor painted before the failed attempt"
        )
        other:destroy()
      end
    end
    local function revoke_provisional()
      if not revoked_before then
        buf.detach(target, assert(buf.record(target).writer_token))
        if stage == "during-successor" then
          grant = buf.attach(target, mode, { ns = api.nvim_create_namespace("") })
        end
      end
    end
    local ok, err
    if route == "mount" then
      api.nvim_create_autocmd("BufWinEnter", {
        buffer = target,
        once = true,
        callback = function()
          revoke_provisional()
          api.nvim_win_set_buf(narrow, replacement)
        end,
      })
      ok, err = pcall(log.mount, log, narrow)
      assert(not ok and tostring(err):find("raw log mount lost its window", 1, true), tostring(err))
      assert(api.nvim_win_get_buf(narrow) == replacement)
    else
      ok, err = pcall(log.attach, log, {
        bufnr = target,
        winid = narrow,
        on_dispose = function()
          revoke_provisional()
          error("registration veto", 0)
        end,
      })
      assert(not ok and tostring(err):find("registration veto", 1, true), tostring(err))
      assert(api.nvim_win_get_buf(narrow) == target)
    end
    assert(api.nvim_win_get_buf(wide) == target)
    local tick = api.nvim_buf_get_changedtick(target)
    local record = buf.record(target)
    assert(rawequal(grant, record and record.writer_token), label .. " revived a revoked writer")
    log:set_state("loading", "late")
    checkpoint()
    expect(tick, api.nvim_buf_get_changedtick(target), label .. " cannot renew a revoked grant")
    if grant then
      assert(rawequal(grant, buf.record(target).writer_token), "preserve the successor on rollback")
      buf.detach(target, grant)
    end
    log:set_state("loading", "later")
    checkpoint()
    expect(tick, api.nvim_buf_get_changedtick(target), label .. " cannot reclaim a departed grant")
    if stage == "prior-successor" then
      assert(lines(target)[1]:find("next", 1, true), label .. " changed the successor's text")
    end
    record = buf.record(target)
    assert(not (record and record.writer_token))
    log:destroy()
    api.nvim_win_close(wide, true)
    api.nvim_win_close(narrow, true)
    api.nvim_buf_delete(target, { force = true })
    api.nvim_buf_delete(replacement, { force = true })
  end
  local function detach_during_claim(mode, route, written, keep)
    local target = mode == "lent_display" and caller_buffer({ "original" }) or buf.create_scratch()
    local opts = { bufnr = target, attachment = mode, flush_ms = 0 }
    local log, successor = Log.new(opts), Log.new(opts)
    local wide, narrow = window(log:bufnr(), 0), window(route == "attach" and target or 0, 5)
    api.nvim_win_set_config(wide, { width = 18, height = 3 })
    api.nvim_win_set_config(narrow, { width = 8, height = 3 })
    if written then
      log:set_state("loading", "start")
    end
    local tick, grant
    local function handoff()
      log:detach()
      successor:set_state("loading", "next")
      if keep then
        grant = assert(buf.record(target).writer_token)
      else
        successor:destroy()
      end
      assert(lines(target)[1]:find("next", 1, true), "successor painted")
      tick = api.nvim_buf_get_changedtick(target)
    end
    if route == "mount" then
      api.nvim_create_autocmd("BufWinEnter", { buffer = target, once = true, callback = handoff })
      local ok, err = pcall(log.mount, log, narrow)
      assert(not ok and tostring(err):find("raw log mount lost its window", 1, true), tostring(err))
    elseif route == "attach" then
      local ok, err = pcall(log.attach, log, {
        bufnr = target,
        winid = narrow,
        on_dispose = function()
          handoff()
          error("registration veto", 0)
        end,
      })
      assert(not ok and tostring(err):find("registration veto", 1, true), tostring(err))
    else
      handoff()
    end
    assert(tick, "handoff completed")
    local function unchanged()
      local record = buf.record(target)
      assert(rawequal(grant, record and record.writer_token), "detach must survive rollback")
      expect(tick, api.nvim_buf_get_changedtick(target), "detached log cannot repaint")
      assert(lines(target)[1]:find("next", 1, true), "successor text retained")
    end
    unchanged()
    log:set_state("loading", "late")
    checkpoint()
    unchanged()
    if keep then
      successor:destroy()
      grant = nil
      log:set_state("loading", "later")
      checkpoint()
      unchanged()
    end
    log:destroy()
    api.nvim_win_close(wide, true)
    api.nvim_win_close(narrow, true)
    api.nvim_buf_delete(target, { force = true })
  end
  for _, mode in ipairs({ "lent_display", "owned_display" }) do
    for _, route in ipairs({ "detach", "mount", "attach" }) do
      for _, written in ipairs({ false, true }) do
        detach_during_claim(mode, route, written, false)
        detach_during_claim(mode, route, written, true)
      end
    end
    for _, failure in ipairs({ "redirect", "registration", "pin" }) do
      for _, route in ipairs({ "close", "last", "expired", "revoked" }) do
        run(route, mode, nil, false, true, failure)
      end
    end
    for _, route in ipairs({ "mount", "attach" }) do
      for _, stage in ipairs({ "before", "prior-successor", "during", "during-successor" }) do
        failed_with_revoked_writer(mode, route, stage)
      end
    end
  end
  vim.o.ambiwidth = saved
end

local function overlay_widths()
  local before = api.nvim_get_autocmds({ event = { "OptionSet", "SafeState" } })
  for _, mounted in ipairs({ false, true }) do
    local log = Log.new({ flush_ms = 0, max_lines = 12, icons = { loading = "" } })
    for row = 1, 12 do
      log:append(("line %02d\n"):format(row))
    end
    local bufnr = log:bufnr()
    wait_for(function()
      return api.nvim_buf_line_count(bufnr) == 12
    end, "initial log")
    local reader, tail = window(bufnr, 0), window(bufnr, 6)
    for _, id in ipairs({ reader, tail }) do
      api.nvim_win_set_config(id, { width = 8 })
      if mounted then
        log:mount(id)
      end
    end
    checkpoint()
    move(reader, 7, 6, 2)
    move(tail, 12, 9, 2)
    local dots = ("·"):rep(8)
    local function check(expected)
      api.nvim_exec_autocmds("SafeState", {})
      checkpoint()
      expect({ expected }, lines(bufnr), "refit current overlay")
    end
    for _, kind in ipairs({ "loading", "empty", "error" }) do
      log:set_state(kind, dots)
      check(dots)
      vim.wo[reader].number = true
      check("···>")
      for _, gutter in ipairs({ 7, 8, 9, 7 }) do
        vim.wo[reader].numberwidth = gutter
        local expected = gutter == 7 and ">" or dots
        check(expected)
        expect(gutter, fn.getwininfo(reader)[1].textoff, "keep host gutter")
        expect(gutter == 7, fn.screenpos(reader, 1, 1).col > 0, "reader visibility")
        local unchanged = api.nvim_buf_get_changedtick(bufnr)
        check(expected)
        expect(unchanged, api.nvim_buf_get_changedtick(bufnr), "same gutter does not write")
      end
      vim.wo[reader].number = false
      vim.wo[reader].numberwidth = 4
      check(dots)
      vim.o.ambiwidth = "double"
      devon.theme.resolve_icons("nerd")
      local diagnostics = devon.theme.diagnostics()
      check("···>")
      expect(diagnostics, devon.theme.diagnostics(), "overlay measurement is read-only")
      local tick = api.nvim_buf_get_changedtick(bufnr)
      check("···>")
      expect(tick, api.nvim_buf_get_changedtick(bufnr), "no unchanged writes")
      vim.o.ambiwidth = "single"
      check(dots)
      fn.setcellwidths({ { 183, 183, 2 } })
      check("···>")
      fn.setcellwidths({})
      check(dots)
      api.nvim_win_set_config(tail, { hide = true, width = 4 })
      log:set_state(kind, "abcdefgh")
      check("abcdefgh")
      api.nvim_win_set_config(tail, { hide = false })
      check("abc>")
      api.nvim_win_set_config(tail, { hide = true })
      check("abcdefgh")
      api.nvim_win_set_config(tail, { hide = false, width = 3 })
      check("ab>")
      api.nvim_win_set_config(tail, { width = 8 })
      check("abcdefgh")
      local narrow = window(bufnr, 12)
      api.nvim_win_set_config(narrow, { width = 4 })
      if mounted then
        log:mount(narrow)
      end
      check("abc>")
      api.nvim_win_close(narrow, true)
      check("abcdefgh")
    end
    local origin = api.nvim_get_current_tabpage()
    vim.cmd.tabnew()
    local other = api.nvim_get_current_tabpage()
    local narrow = window(bufnr, 0)
    api.nvim_win_set_config(narrow, { width = 4 })
    if mounted then
      log:mount(narrow)
    end
    check("abc>")
    api.nvim_set_current_tabpage(origin)
    check("abcdefgh")
    api.nvim_set_current_tabpage(other)
    check("abc>")
    vim.cmd.tabclose()
    check("abcdefgh")
    log:append("line 13\n")
    log:set_state("ready")
    expect("line 13", lines(bufnr)[12], "preserve real records")
    expect({ 6, 2 }, api.nvim_win_get_cursor(reader), "reader keeps the same logical row")
    expect(5, view(reader).topline, "preserve scroll offset")
    expect({ 12, 0 }, api.nvim_win_get_cursor(tail), "tail keeps following")
    log:set_state("error", dots)
    vim.o.ambiwidth = "double"
    api.nvim_exec_autocmds("SafeState", {})
    log:detach()
    local tick = api.nvim_buf_get_changedtick(bufnr)
    vim.o.ambiwidth = "single"
    checkpoint()
    expect(tick, api.nvim_buf_get_changedtick(bufnr), "no late writes on detach")
    log:destroy()
    for _, id in ipairs({ reader, tail }) do
      if api.nvim_win_is_valid(id) then
        api.nvim_win_close(id, true)
      end
    end
  end
  local log = Log.new()
  log:set_state("error", "late")
  local bufnr = log:bufnr()
  log:detach()
  checkpoint()
  expect({ "" }, lines(bufnr), "detach before the first overlay paint")
  log:destroy()
  expect(
    before,
    api.nvim_get_autocmds({ event = { "OptionSet", "SafeState" } }),
    "release width observers"
  )
end

local function lent_readers()
  local history = {}
  for row = 1, 12 do
    history[row] = ("line %02d"):format(row)
  end
  local bufnr = caller_buffer(history)
  local reader, tail = window(bufnr, 0), window(bufnr, 6)
  move(reader, 7, 6, 2)
  move(tail, 12, 9, 2)
  local reader_view, tail_view = view(reader), view(tail)
  local tick = api.nvim_buf_get_changedtick(bufnr)
  local log = Log.new({ bufnr = bufnr, attachment = "lent_display", flush_ms = 0, max_lines = 12 })
  log:mount(tail)
  log:append(table.concat(history, "\n") .. "\n")
  checkpoint()
  expect(tick, api.nvim_buf_get_changedtick(bufnr), "identical first paint performs no text writes")
  expect(reader_view, view(reader), "identical first paint preserves the lent reader's view")
  expect(tail_view, view(tail), "identical first paint preserves the lent follower's view")

  api.nvim_win_set_config(reader, { hide = true })
  expect(true, api.nvim_win_get_config(reader).hide, "reader is hidden during the trim")
  expect(bufnr, api.nvim_win_get_buf(reader), "the hidden reader still displays the lent buffer")
  log:append("line 13\nline 14\n")
  checkpoint()
  api.nvim_win_set_config(reader, { hide = false })

  local retained = lines(bufnr)
  expect("line 03", retained[1], "the lent log trims two lines from the top")
  local cursor = api.nvim_win_get_cursor(reader)
  expect(history[7], retained[cursor[1]], "the hidden reader keeps reading the same text")
  expect({ 5, 2 }, cursor, "the hidden reader's cursor adjusts for the trim")
  expect(4, view(reader).topline, "the hidden reader's top line adjusts for the trim")
  expect("line 14", retained[12], "the lent log retains the newest line")
  expect({ 12, 0 }, api.nvim_win_get_cursor(tail), "the lent follower stays at the tail")
  api.nvim_win_close(reader, true)
  api.nvim_win_close(tail, true)
  log:destroy()
  api.nvim_buf_delete(bufnr, { force = true })
end

local function first_lent_projection()
  for _, overlay in ipairs({ false, true }) do
    local history = {}
    for row = 1, 14 do
      history[row] = ("line %02d"):format(row)
    end
    local original = vim.list_slice(history, 1, 12)
    local bufnr = caller_buffer(original)
    local reader, tail = window(bufnr, 0), window(bufnr, 6)
    move(reader, 7, 6, 2)
    move(tail, 12, 9, 2)
    local reader_view, tail_view = view(reader), view(tail)
    local log =
      Log.new({ bufnr = bufnr, attachment = "lent_display", flush_ms = 0, max_lines = 12 })
    log:mount(tail)
    if overlay then
      log:set_state("loading")
      expect({ "... Loading" }, lines(bufnr), "loading covers the original lent buffer")
      log:append(table.concat(original, "\n") .. "\n")
      checkpoint()
      log:set_state("ready")
      expect(original, lines(bufnr), "ready restores the original twelve lines")
      expect(reader_view, view(reader), "the reader recovers its view after the first overlay")
      expect(tail_view, view(tail), "the follower recovers its view after the first overlay")
    else
      log:append(table.concat(history, "\n") .. "\n")
      checkpoint()
      local retained = lines(bufnr)
      expect(vim.list_slice(history, 3, 14), retained, "the first ready paint trims two lines")
      local cursor = api.nvim_win_get_cursor(reader)
      expect(history[7], retained[cursor[1]], "the reader stays on the original line seven")
      expect({ 5, 2 }, cursor, "the reader's cursor accounts for the first trim")
      expect(4, view(reader).topline, "the reader's top line accounts for the first trim")
      expect({ 12, 0 }, api.nvim_win_get_cursor(tail), "the follower reaches the new tail")
    end
    api.nvim_win_close(reader, true)
    api.nvim_win_close(tail, true)
    log:destroy()
    api.nvim_buf_delete(bufnr, { force = true })
  end
end

local function first_lent_projection_with_queue_evictions()
  local history = {}
  for row = 1, 16 do
    history[row] = ("item-%02d"):format(row)
  end
  for _, max_lines in ipairs({ 12, 10 }) do
    for _, overlay in ipairs({ false, true }) do
      local bufnr = caller_buffer(vim.list_slice(history, 1, 12))
      local reader, tail = window(bufnr, 0), window(bufnr, 6)
      move(reader, 7, 6, 2)
      move(tail, 12, 9, 2)
      local log = Log.new({
        bufnr = bufnr,
        attachment = "lent_display",
        flush_ms = 0,
        max_lines = max_lines,
        max_queue_bytes = 96,
      })
      log:mount(tail)
      if overlay then
        log:set_state("loading")
      end
      log:append(table.concat(vim.list_slice(history, 1, 14), "\n") .. "\n")
      expect(96, log.state.queued_bytes, "the byte cap retains twelve records")
      checkpoint()
      log:set_state("ready")

      local shift = 14 - max_lines
      expect(
        vim.list_slice(history, shift + 1, 14),
        lines(bufnr),
        "both caps retain the newest rows"
      )
      expect({ 7 - shift, 2 }, api.nvim_win_get_cursor(reader), "first replay keeps item-07")
      expect(6 - shift, view(reader).topline, "first replay keeps the reader's top line")
      expect({ max_lines, 0 }, api.nvim_win_get_cursor(tail), "the follower reaches item-14")

      local oversized = string.rep("x", 95)
      log:append(oversized .. "\nitem-15\nitem-16\n")
      checkpoint()
      expect(
        vim.list_slice(history, shift + 3, 16),
        lines(bufnr),
        "later eviction skips queued text"
      )
      expect(
        { 5 - shift, 2 },
        api.nvim_win_get_cursor(reader),
        "only displayed rows shift the reader"
      )
      expect(math.max(1, 4 - shift), view(reader).topline, "only displayed rows shift the top line")
      expect({ max_lines, 0 }, api.nvim_win_get_cursor(tail), "the follower reaches item-16")

      log:destroy()
      api.nvim_win_close(reader, true)
      api.nvim_win_close(tail, true)
      api.nvim_buf_delete(bufnr, { force = true })
    end
  end
end

local function first_lent_projection_after_multiple_flushes()
  local history = {}
  for row = 1, 16 do
    history[row] = ("item-%02d"):format(row)
  end
  for _, max_lines in ipairs({ 12, 14 }) do
    local bufnr = caller_buffer(vim.list_slice(history, 1, 12))
    local reader, prefix, tail = window(bufnr, 0), window(bufnr, 5), window(bufnr, 10)
    move(reader, 7, 6, 2)
    move(prefix, 2, 1, 1)
    move(tail, 12, 9, 2)
    local log = Log.new({
      bufnr = bufnr,
      attachment = "lent_display",
      flush_ms = 0,
      max_lines = max_lines,
      max_queue_bytes = 96,
    })
    log:mount(tail)
    log:set_state("loading")
    log:append(table.concat(history, "\n", 1, 2) .. "\n")
    checkpoint()
    log:append(table.concat(history, "\n", 3, 16) .. "\n")
    checkpoint()
    log:set_state("ready")

    local retained = vim.list_slice(history, 5, 16)
    local prefix_count = max_lines - 12
    if prefix_count > 0 then
      retained = vim.list_extend(vim.list_slice(history, 1, 2), retained)
    end
    expect(retained, lines(bufnr), "queue eviction leaves a gap after the first batch")
    expect({ 3 + prefix_count, 2 }, api.nvim_win_get_cursor(reader), "reader keeps item-07")
    expect(2 + prefix_count, view(reader).topline, "top line keeps item-06")
    expect(math.max(1, prefix_count), view(prefix).lnum, "surviving prefix keeps item-02")
    expect(1, view(prefix).topline, "the prefix viewport stays at the top")
    expect({ max_lines, 0 }, api.nvim_win_get_cursor(tail), "follower reaches item-16")

    log:destroy()
    for _, winid in ipairs({ reader, prefix, tail }) do
      api.nvim_win_close(winid, true)
    end
    api.nvim_buf_delete(bufnr, { force = true })
  end
end

local function lent_undo()
  local previous = api.nvim_get_current_buf()
  local bufnr = api.nvim_create_buf(false, false)
  api.nvim_set_current_buf(bufnr)
  vim.bo[bufnr].undolevels = 100
  api.nvim_buf_set_lines(bufnr, 0, -1, true, { "caller one" })
  vim.cmd("let &l:undolevels = &l:undolevels")
  api.nvim_buf_set_lines(bufnr, 0, -1, true, { "caller two" })
  local log = Log.new({ bufnr = bufnr, attachment = "lent_display", flush_ms = 0 })
  vim.bo[bufnr].modifiable = false
  patch(buf, "with_undo_preserved", function()
    return function()
      error("log must use the render patcher's guarded undo boundary")
    end
  end, function()
    log:mount(api.nvim_get_current_win())
    log:append("streamed\n")
    expect_lines(log, { "streamed" })
  end)
  expect(false, vim.bo[bufnr].modifiable, "lent buffer lock is preserved")
  expect(100, vim.bo[bufnr].undolevels, "lent undo limit is preserved")
  log:destroy()
  expect(nil, buf.record(bufnr), "destroy relinquishes the lent writer")
  expect({ "streamed" }, lines(bufnr), "destroy keeps caller buffer text")
  vim.bo[bufnr].modifiable = true
  api.nvim_buf_set_lines(bufnr, 0, -1, true, { "caller three" })
  for _, expected in ipairs({ "streamed", "caller two", "caller one", "" }) do
    vim.cmd("silent undo")
    expect({ expected }, lines(bufnr), "lent writes preserve independent undo blocks")
  end
  for _, expected in ipairs({ "caller one", "caller two", "streamed", "caller three" }) do
    vim.cmd("silent redo")
    expect({ expected }, lines(bufnr), "lent writes preserve independent redo blocks")
  end
  api.nvim_set_current_buf(previous)
  api.nvim_buf_delete(bufnr, { force = true })
end

local function borrowed_mount_refusal()
  local bufnr = caller_buffer({ "user text" })
  vim.bo[bufnr].undolevels = 19
  local mounts, detaches = 0, 0
  local existing = {
    attach = function()
      mounts = mounts + 1
    end,
    detach = function()
      detaches = detaches + 1
    end,
    destroy = function() end,
  }
  local layout = devon.layout.new({
    panes = { { name = "code", role = "code", bufnr = bufnr, widget = existing } },
  })
  assert(layout:open())
  local pane = layout:pane("code")
  local log = Log.new()
  local tick = api.nvim_buf_get_changedtick(bufnr)
  local autocmds = api.nvim_get_autocmds({})
  for _, mount in ipairs({
    function()
      Log.new({ bufnr = bufnr, attachment = "borrowed_readonly" })
    end,
    function()
      log:mount(pane)
    end,
    function()
      pane:mount(log)
    end,
  }) do
    assert(not pcall(mount), "borrowed display attachment must be refused")
  end
  expect(1, mounts, "refusal leaves the existing widget attached")
  expect(0, detaches, "refusal never detaches the existing widget")
  expect(tick, api.nvim_buf_get_changedtick(bufnr), "refusal performs zero text writes")
  expect(19, vim.bo[bufnr].undolevels, "refusal leaves caller undo intact")
  expect(true, vim.bo[bufnr].modifiable, "refusal leaves caller modifiability intact")
  expect(autocmds, api.nvim_get_autocmds({}), "refusal adds no autocmds")
  expect(nil, log.state.bufnr, "refusal allocates no scratch")
  log:destroy()
  layout:destroy()
  api.nvim_buf_delete(bufnr, { force = true })
end

local function raw_restore_after_unlock()
  local host = caller_buffer({ "host" })
  local w = window(host, 0)
  local log = Log.new({ client = "locked" })
  log:mount(w)
  local b = api.nvim_win_get_buf(w)
  vim.wo[w].winfixbuf = true
  assert(not pcall(log.destroy, log))
  assert(api.nvim_win_is_valid(w) and vim.wo[w].winfixbuf)
  vim.wo[w].winfixbuf = false
  devon.close_all({ client = "locked" })
  assert(api.nvim_win_get_buf(w) == host and not api.nvim_buf_is_valid(b))
  api.nvim_win_close(w, true)
end

local function log_during_naming()
  for _, event in ipairs({ "BufNew", "BufFilePost" }) do
    for _, cancel in ipairs({ false, true }) do
      local host = caller_buffer({ "host" })
      local w = window(host, 0)
      api.nvim_win_set_config(w, { width = 25, height = 5 })
      local log = Log.new({ client = "A", flush_ms = 0 })
      local b, other, id
      api.nvim_create_autocmd(event, {
        once = true,
        callback = function(ev)
          b = ev.buf
          other = devon.win.new(
            "float",
            { client = "B", bufnr = b, attachment = "owned_display", enter = false }
          )
          id = assert(other:open())
          if cancel then
            devon.close_all({ client = "A" })
          end
        end,
      })
      local ok, err = pcall(log.mount, log, w)
      assert(ok == not cancel, tostring(err))
      if ok then
        assert(api.nvim_win_get_buf(w) == b)
        log:append("shared\n")
        expect_lines(log, { "shared" })
      end
      devon.close_all({ client = "A" })
      assert(api.nvim_win_get_buf(w) == host and api.nvim_win_is_valid(id))
      assert(api.nvim_win_get_buf(id) == b and not buf.record(b).writer_token)
      other:close()
      assert(other:open())
      devon.close_all({ client = "B" })
      assert(not api.nvim_buf_is_valid(b))
      api.nvim_win_close(w, true)
      api.nvim_buf_delete(host, { force = true })
    end
  end
end

local function writer_during_allocation(nested)
  local host = caller_buffer({ "host" })
  local w = window(host, 0)
  local creator = Log.new({ client = "A" })
  local attempted, err
  api.nvim_create_autocmd("BufNew", {
    once = true,
    nested = nested,
    callback = function(ev)
      -- The buffer does not yet have an owner. It must not be accepted
      -- as a caller-lent display and wiped by the creator's rollback.
      local function mount()
        attempted, err = pcall(function()
          local b = Log.new({ client = "B", bufnr = ev.buf, flush_ms = 0 })
          b:mount(w)
          b:set_state("loading", "accepted")
        end)
      end
      if nested then
        api.nvim_create_autocmd("User", { once = true, pattern = "EarlyWriter", callback = mount })
        api.nvim_exec_autocmds("User", { pattern = "EarlyWriter" })
        -- A nested allocation already returned to its own caller.
        local independent = Log.new({ client = "C", flush_ms = 0 })
        independent:append("other\n")
        expect_lines(independent, { "other" })
        independent:destroy()
      else
        mount()
      end
    end,
  })
  local ok, b = pcall(creator.bufnr, creator)
  assert(attempted == false and tostring(err):find("allocation", 1, true), tostring(err))
  assert(ok and api.nvim_win_get_buf(w) == host, tostring(b))
  expect({ "host" }, lines(host))
  devon.close_all({ client = "A" })
  assert(not api.nvim_buf_is_valid(b))
  api.nvim_win_close(w, true)
  api.nvim_buf_delete(host, { force = true })
end

local function log_during_filetype()
  for _, kind in ipairs({ "layout", "float", "split" }) do
    local host = api.nvim_get_current_buf()
    local w = window(host, 0)
    local b, log
    api.nvim_create_autocmd("FileType", {
      pattern = "devoncase",
      once = true,
      callback = function(ev)
        b = ev.buf
        log = Log.new({ client = "B", bufnr = b, attachment = "owned_display", flush_ms = 0 })
        log:mount(w)
        log:append("successor\n")
      end,
    })
    if kind == "layout" then
      devon.layout.new({ client = "A", panes = { { name = "output", filetype = "devoncase" } } })
    else
      devon.win.new(kind, { client = "A", enter = false, filetype = "devoncase" })
    end
    assert(api.nvim_win_get_buf(w) == b)
    expect_lines(log, { "successor" })
    local token = assert(buf.record(b).writer_token)
    devon.close_all({ client = "A" })
    assert(api.nvim_win_get_buf(w) == b and rawequal(buf.record(b).writer_token, token))
    log:append("still here\n")
    expect_lines(log, { "successor", "still here" })
    devon.close_all({ client = "B" })
    assert(not api.nvim_buf_is_valid(b) and api.nvim_win_get_buf(w) == host)
    api.nvim_win_close(w, true)
  end
end

local function window_scratch_successor()
  for _, kind in ipairs({ "layout", "float", "split" }) do
    local creator
    if kind == "layout" then
      creator = devon.layout.new({
        client = "creator",
        panes = { { name = "output", widget = Log.new({ client = "creator" }) } },
      })
    else
      creator = devon.win.new(kind, { client = "creator", enter = false })
    end
    assert(creator:open())
    local b = kind == "layout" and creator:pane("output"):bufnr() or creator:bufnr()
    creator:close()
    local original = api.nvim_get_current_buf()
    local w = window(original, 0)
    api.nvim_win_set_width(w, 25)
    local log = Log.new({ client = "successor", bufnr = b, flush_ms = 0 })
    log:mount(w)
    log:append("successor\n")
    expect_lines(log, { "successor" })
    local writer = assert(buf.record(b).writer_token)
    devon.close_all({ client = "creator" })
    devon.close_all({ client = "creator" })
    assert(api.nvim_buf_is_valid(b) and api.nvim_win_is_valid(w), kind)
    assert(api.nvim_win_get_buf(w) == b and rawequal(buf.record(b).writer_token, writer))
    log:append("later\n")
    expect_lines(log, { "successor", "later" })
    devon.close_all({ client = "successor" })
    assert(not api.nvim_buf_is_valid(b) and api.nvim_win_get_buf(w) == original)
    api.nvim_win_close(w, true)
  end
end

local function shared_scratch_lifetime()
  for _, first in ipairs({ "creator", "successor" }) do
    local log = Log.new({ client = "creator", flush_ms = 0 })
    log:append("old\n")
    expect_lines(log, { "old" })
    local b = log:bufnr()
    log:detach()
    local original = api.nvim_get_current_buf()
    local w = window(original, 0)
    local next_log = Log.new({ client = "successor", bufnr = b, flush_ms = 0 })
    next_log:mount(w)
    next_log:append("new\n")
    expect_lines(next_log, { "new" })
    local token = assert(buf.record(b).writer_token)
    devon.close_all({ client = first })
    assert(
      api.nvim_win_is_valid(w) and api.nvim_buf_is_valid(b),
      "other client retains its scratch"
    )
    if first == "creator" then
      log:destroy()
      assert(rawequal(token, buf.record(b).writer_token))
      expect(b, api.nvim_win_get_buf(w), "successor still visible")
      next_log:append("later\n")
      expect_lines(next_log, { "new", "later" })
    end
    devon.close_all({ client = first == "creator" and "successor" or "creator" })
    expect(original, api.nvim_win_get_buf(w), "restore window before releasing last scratch owner")
    assert(not api.nvim_buf_is_valid(b))
    api.nvim_win_close(w, true)
  end
end

local function pane_and_raw_window_lifecycle()
  local layout = devon.layout.new({ panes = { { name = "log" } } })
  local pane = layout:pane("log")
  local log = Log.new({ flush_ms = 0 })
  log:mount(pane)
  assert(layout:open())
  local adopted = pane:bufnr()
  expect(adopted, log:bufnr(), "mount adopts the pane's display buffer")
  local first_token = assert(buf.record(adopted).writer_token)
  log:append("stream\n")
  expect_lines(log, { "stream" })
  expect(-1, vim.bo[adopted].undolevels, "an adopted owned buffer disables undo")

  local original =
    caller_buffer({ "original 1", "original 2", "original 3", "original 4", "original 5" })
  vim.bo[original].bufhidden = "wipe"
  local raw = window(original, 0)
  move(raw, 3, 2, 2)
  local original_view = view(raw)
  log:mount(raw)
  expect(adopted, api.nvim_win_get_buf(raw), "raw mount shares the live log buffer")
  expect("wipe", vim.bo[original].bufhidden, "raw mount preserves the original buffer's options")
  assert(
    rawequal(first_token, buf.record(adopted).writer_token),
    "raw mount reuses the pane writer"
  )

  log:set_state("loading", "Waiting for backend output")
  assert(fn.strdisplaywidth(lines(adopted)[1]) > 12, "overlay fixture starts wider than the resize")
  api.nvim_win_set_config(raw, { width = 12 })
  api.nvim_exec_autocmds("VimResized", {})
  wait_for(function()
    return fn.strdisplaywidth(lines(adopted)[1]) <= 12
  end, "raw resize did not refit the overlay")
  log:set_state("ready")
  expect_lines(log, { "stream" })

  local lease = pane:_takeover(function()
    return buf.create_scratch({ attachment = "owned_editable" })
  end)
  local allowed, token = log._can_attach({
    bufnr = adopted,
    attachment = "owned_display",
    role = "panel",
  })
  assert(
    allowed and rawequal(first_token, token),
    "pane preflight reports the retained exact grant"
  )
  assert(lease:release(), "pane reuses the grant retained by the raw window")
  expect(adopted, pane:bufnr(), "takeover restores the original log buffer")

  pane:mount(nil)
  assert(
    rawequal(first_token, buf.record(adopted).writer_token),
    "detaching the pane keeps the raw writer"
  )
  log:detach()
  expect(original, api.nvim_win_get_buf(raw), "raw detach restores the previous buffer")
  expect(original_view, view(raw), "raw detach restores the previous view")
  expect(nil, buf.record(adopted).writer_token, "last detach releases the writer")

  log:append("after detach\n")
  wait_for(function()
    return log.state.queued_bytes == 0
  end, "detached log did not retain incoming data")
  expect({ "stream" }, lines(adopted), "detached log leaves the previous pane alone")

  local fallback = caller_buffer({ "fallback" })
  local redirect = window(fallback, 6)
  log:mount(redirect)
  local scratch = log:bufnr()
  expect_lines(log, { "stream", "after detach" })
  local successor = caller_buffer({ "successor" })
  api.nvim_win_set_buf(redirect, successor)
  wait_for(function()
    return buf.record(scratch).writer_token == nil
  end, "redirect did not release the raw writer")
  log:destroy()
  expect(successor, api.nvim_win_get_buf(redirect), "destroy leaves the raw successor displayed")
  expect(true, api.nvim_buf_is_valid(adopted), "log destroy preserves its adopted pane buffer")
  if scratch ~= adopted then
    expect(false, api.nvim_buf_is_valid(scratch), "log destroy wipes its own raw scratch")
  end
  expect(true, api.nvim_win_is_valid(raw), "log teardown does not close caller windows")
  api.nvim_win_close(redirect, true)
  api.nvim_win_close(raw, true)
  api.nvim_buf_delete(fallback, { force = true })
  api.nvim_buf_delete(successor, { force = true })
  layout:destroy()
end

local function raw_log_releases_closed_windows_without_winclosed()
  local bufnr = caller_buffer({ "caller text" })
  local opts = { bufnr = bufnr, attachment = "lent_display", flush_ms = 0 }
  local log = Log.new(opts)
  local first, last = window(bufnr, 0), window(bufnr, 5)
  api.nvim_create_autocmd("User", {
    pattern = "DevonReleaseLastLog",
    once = true,
    callback = function()
      api.nvim_win_close(last, true)
      log:append("queued by the closing handler\n")
    end,
  })
  log:mount(first)
  log:mount(last)
  local token = assert(buf.record(bufnr).writer_token)
  log:append("first\n")
  expect_lines(log, { "first" })

  local closed = 0
  local observer = api.nvim_create_autocmd("WinClosed", {
    pattern = { tostring(first), tostring(last) },
    callback = function()
      closed = closed + 1
    end,
  })
  local function close_from_host(winid)
    api.nvim_create_autocmd("User", {
      pattern = "DevonReleaseLog",
      once = true,
      callback = function()
        api.nvim_win_close(winid, true)
      end,
    })
    api.nvim_exec_autocmds("User", { pattern = "DevonReleaseLog" })
    checkpoint()
    assert(not api.nvim_win_is_valid(winid))
    expect(0, closed, "the host suppresses WinClosed")
  end

  close_from_host(first)
  assert(rawequal(token, buf.record(bufnr).writer_token), "the surviving view keeps its grant")
  log:append("still live\n")
  expect_lines(log, { "first", "still live" })

  api.nvim_exec_autocmds("User", { pattern = "DevonReleaseLastLog" })
  checkpoint()
  assert(not api.nvim_win_is_valid(last))
  expect(0, closed, "the host suppresses the last WinClosed")
  expect({ "first", "still live" }, lines(bufnr), "a flush already queued at close cannot write")
  local record = buf.record(bufnr)
  local stale_token = record and record.writer_token
  log:append("late\n")
  wait_for(function()
    return log.state.queued_bytes == 0
  end, "the late append did not drain")
  expect({ "first", "still live" }, lines(bufnr), "late output leaves the caller's text intact")
  expect(nil, stale_token, "the last close releases the writer")

  local replacement = window(bufnr, 0)
  local successor = Log.new(opts)
  successor:mount(replacement)
  local new_token = assert(buf.record(bufnr).writer_token)
  assert(not rawequal(token, new_token), "the successor gets its own grant")
  log:destroy()
  assert(rawequal(new_token, buf.record(bufnr).writer_token), "the old log leaves it intact")
  successor:destroy()
  api.nvim_del_autocmd(observer)
  api.nvim_win_close(replacement, true)
  api.nvim_buf_delete(bufnr, { force = true })
end

local function one_shot_and_late_append()
  local timers = {}
  patch(vim.uv, "new_timer", function(original)
    return function()
      -- vim.wait can allocate its own timer on the same loop iteration.
      if not debug.getinfo(2, "S").source:match("devon/log%.lua$") then
        return original()
      end
      assert(not vim.in_fast_event(), "flush timer is allocated on the main loop")
      local timer = assert(original())
      timers[#timers + 1] = timer
      return timer
    end
  end, function()
    local log = Log.new({ flush_ms = 20 })
    local flushes, merge = 0, log._merge_queue
    function log:_merge_queue()
      flushes = flushes + 1
      return merge(self)
    end
    log:append("one\n")
    log:append("two\n")
    expect_lines(log, { "one", "two" })
    expect(1, flushes, "one delivery for a burst")
    expect(1, #timers, "one burst creates one timer")
    assert(timers[1]:is_closing(), "the one-shot timer closes after the flush")
    checkpoint()
    vim.wait(45, function()
      return #timers > 1 or flushes > 1
    end, 1)
    expect(1, flushes, "idle log does not flush")
    expect(1, #timers, "the log schedules no idle flush")
    log:destroy()

    log = Log.new({ flush_ms = 60000 })
    local bufnr = log:bufnr()
    log:append("pending\n")
    wait_for(function()
      return #timers == 2
    end, "the pending one-shot timer was not armed")
    assert(log.timer == timers[2], "tracked the pending log timer")
    assert(timers[2]:is_active(), "the long timer is active before destroy")
    log:destroy()
    assert(timers[2]:is_closing(), "destroy closes the active timer")
    expect(0, log.state.queued_bytes, "destroy releases pending output")
    fast_event(function()
      log:append("late fast\n")
    end)
    log:append("late main\n")
    checkpoint()
    expect(0, log.state.queued_bytes, "late appends queue no bytes")
    expect(2, #timers, "late appends arm no timer")
    expect(false, api.nvim_buf_is_valid(bufnr), "late appends do not resurrect the buffer")

    log = Log.new({ flush_ms = 0 })
    log:append("scheduled\n")
    log:destroy()
    checkpoint()
    expect(nil, log.state.bufnr, "destroy invalidates a scheduled first drain")
  end)
end

local lifecycle = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/display_lifecycle.lua")
lifecycle.reused_display("log", false)
lifecycle.reused_display("log", true)
streaming_and_owned_undo()
osc_termination()
osc_interruption()
csi_embedded_controls()
queue_and_partial_caps()
first_append_in_fast_event()
close_all_cancels_first_flush()
close_before_first_paint()
aborted_display_adoption()
direct_scratch_attachment()
rejected_target_is_never_reused()
async_flush_waits_for_textlock()
ready_from_fast_event()
close_during_first_allocation()
reentrant_log_creation()
deferred_log_paint_respects_textlock()
clear_resets_parser_and_preserves_overlay()
independent_readers()
mixed_readers()
overlay_widths()
lent_readers()
first_lent_projection()
first_lent_projection_with_queue_evictions()
first_lent_projection_after_multiple_flushes()
lent_undo()
borrowed_mount_refusal()
raw_restore_after_unlock()
writer_during_allocation(false)
writer_during_allocation(true)
log_during_naming()
log_during_filetype()
window_scratch_successor()
shared_scratch_lifetime()
pane_and_raw_window_lifecycle()
raw_log_releases_closed_windows_without_winclosed()
one_shot_and_late_append()

local new_log = devon.log.new
local function resumed(log, unread, truncated)
  expect({ unread = unread, truncated = truncated }, log:resume(), "pause interval")
end

local function pause_bounds()
  local function run(opts, before, after, expected, unread, truncated)
    local log = new_log(opts)
    log:append(before)
    log:pause()
    for _, chunk in ipairs(after) do
      log:append(chunk)
      log:pause()
      local state = log.state
      assert(
        state.queued_bytes <= state.max_queue_bytes
          and #state.parser.partial <= state.max_partial_bytes
      )
      assert(#state.ring_lines <= state.max_lines and not log.timer and not log.flush_pending)
    end
    resumed(log, unread, truncated)
    expect_lines(log, expected)
    resumed(log, 0, false)
    log:destroy()
  end
  for _, endline in ipairs({ "\n", "\r\n" }) do
    run({ max_partial_bytes = 3 }, "12345", { endline }, { "123" }, 1, true)
  end
  run({ max_partial_bytes = 3 }, "12345", { "\r", "xy\n" }, { "xy" }, 1, false)
  for _, more in ipairs({ "6", "六", "\255" }) do
    run({ max_partial_bytes = 3 }, "ok\n12345", { more }, { "ok" }, 0, true)
  end
  run({ max_partial_bytes = 3 }, "", { "\n12345" }, { "" }, 1, true)
  run({ max_lines = 2 }, "", { "a\nb\n", "c\n" }, { "b", "c" }, 3, true)
  run({ max_queue_bytes = 4 }, "", { "a\nb\n", "c\n" }, { "b", "c" }, 3, true)
  run({ max_queue_bytes = 1 }, "", { "abc\n" }, { "" }, 1, true)
  run({ max_queue_bytes = 1 }, "", { "\n" }, { "" }, 1, false)
  run({ max_queue_bytes = 4 }, "", { "中a\n" }, { "中" }, 1, true)
  run({}, "\27[3", { "1m\228", "\184\173\27[0m\n\n" }, { "中", "" }, 2, false)
  run(
    { max_lines = 2, max_queue_bytes = 4, max_partial_bytes = 3 },
    "",
    { "a\nb\n", "c\n12345" },
    { "b", "c" },
    3,
    true
  )
end

local function pause_queued_ready()
  local log = new_log({ flush_ms = 0 })
  local b = log:bufnr()
  log:append("first\n")
  expect_lines(log, { "first" })
  local tick = api.nvim_buf_get_changedtick(b)
  fast_event(function()
    log:append("before\n")
    log:set_state("ready")
    log:pause()
    log:append("during\n")
  end)
  checkpoint()
  expect(tick, api.nvim_buf_get_changedtick(b), "pause supersedes queued ready paint")
  expect(2, log.state.queue_count, "pending pre-pause output stays in the queue")
  log:set_state("loading")
  log:set_state("ready")
  expect({ "first" }, lines(b), "an overlay cannot drain pending output")
  resumed(log, 1, false)
  expect_lines(log, { "first", "before", "during" })
  log:pause()
  fast_event(function()
    log:append("next\n")
    resumed(log, 1, false)
    log:pause()
  end)
  checkpoint()
  expect({ "first", "before", "during" }, lines(b), "second pause cancels queued resume")
  log:set_state("ready")
  expect({ "first", "before", "during" }, lines(b), "ready cannot reveal deferred resume")
  log:set_state("error", "offline")
  log:set_state("ready")
  expect({ "first", "before", "during" }, lines(b), "overlay restores frozen lines")
  log:mount(api.nvim_get_current_win())
  checkpoint()
  expect({ "first", "before", "during" }, lines(b), "mount preserves frozen lines")
  log:detach()
  log:mount(api.nvim_get_current_win())
  checkpoint()
  expect({ "first", "before", "during" }, lines(b), "remount preserves frozen lines")
  resumed(log, 0, false)
  expect_lines(log, { "first", "before", "during", "next" })
  log:destroy()

  log = new_log({ max_lines = 2, max_queue_bytes = 4, max_partial_bytes = 1, flush_ms = 0 })
  b = log:bufnr()
  log:append("1\n2\n")
  expect_lines(log, { "1", "2" })
  log:pause()
  fast_event(function()
    log:append("a\nb\n")
    resumed(log, 2, false)
    log:pause()
  end)
  checkpoint()
  expect(4, log.state.queued_bytes, "paused again before draining the bounded queue")
  log:append("c\ndd")
  expect(1, #log.state.parser.partial, "continued ingress respects the partial cap")
  log:append("\n")
  expect(4, log.state.queued_bytes, "new records evict the previous pending batch")
  log:set_state("error", "offline")
  log:set_state("ready")
  expect({ "1", "2" }, lines(b), "evictions do not disturb the frozen display")
  resumed(log, 2, true)
  expect_lines(log, { "c", "d" })
  resumed(log, 0, false)
  log:destroy()

  log = new_log({ flush_ms = 0 })
  local win = api.nvim_get_current_win()
  log:mount(win)
  fast_event(function()
    vim.schedule(function()
      log:detach()
    end)
    log:append("retained\n")
    log:set_state("ready")
  end)
  checkpoint()
  log:mount(win)
  expect_lines(log, { "retained" })
  log:destroy()
end

local function pause_readers()
  local log, independent = new_log({ flush_ms = 0, max_lines = 12 }), new_log({ flush_ms = 0 })
  local base = {}
  for i = 1, 10 do
    base[i] = "row " .. i
  end
  local b = log:bufnr()
  local a, c = window(b, 1), window(b, 7)
  log:mount(a)
  log:mount(c)
  log:append(table.concat(base, "\n") .. "\n")
  expect_lines(log, base)
  move(a, 6, 5)
  move(c, 10, 7)
  local before_a, before_c, tick = view(a), view(c), api.nvim_buf_get_changedtick(b)
  log:append("row 11\n")
  log:pause()
  log:append("row 12\nrow 13\n")
  log:pause()
  independent:append("moving\n")
  fast_event(function()
    log:append("row 14\n")
  end)
  expect_lines(independent, { "moving" })
  checkpoint()
  expect(tick, api.nvim_buf_get_changedtick(b), "stream must not write paused text")
  expect(before_a, view(a), "reviewer remains still")
  expect(before_c, view(c), "tail remains still")
  log:set_state("error", "offline")
  log:set_state("ready")
  expect(base, lines(b), "ready restores only frozen lines")
  log:set_state("error", "offline")
  resumed(log, 3, false)
  expect({ "offline" }, lines(b), "resume preserves overlay")
  log:set_state("ready")
  local retained = {}
  for i = 3, 14 do
    retained[#retained + 1] = "row " .. i
  end
  expect_lines(log, retained)
  expect({ 4, 3, 12 }, { view(a).lnum, view(a).topline, view(c).lnum }, "independent resumed views")
  resumed(log, 0, false)
  expect_lines(log, retained)
  assert(vim.bo[b].undolevels == -1)
  log:pause()
  log:set_follow(false)
  log:append("15\n16\n17\n18\n")
  resumed(log, 4, false)
  expect({ 1, 8 }, { view(a).lnum, view(c).lnum }, "evicted reviewer and disabled follow")
  log:pause()
  log:append("drop\npartial")
  log:clear()
  log:append("new\n")
  checkpoint()
  expect({ "" }, lines(b), "clear preserves pause")
  log:detach()
  log:mount(a)
  resumed(log, 1, false)
  expect_lines(log, { "new" })
  log:destroy()
  log:append("late\n")
  resumed(log, 0, false)
  assert(log.state.queued_bytes == 0 and not log.timer)
  independent:destroy()
  for _, id in ipairs({ a, c }) do
    if api.nvim_win_is_valid(id) then
      api.nvim_win_close(id, true)
    end
  end
end

local function pause_lent()
  local b = caller_buffer({ "caller" })
  vim.bo[b].undolevels = 100
  local log = new_log({ bufnr = b, attachment = "lent_display", flush_ms = 10 })
  local w = window(b, 1)
  log:mount(w)
  log:append("pending\n")
  wait_for(function()
    return log.timer
  end, "start flush timer")
  log:pause()
  log:append("unread\n")
  vim.wait(30, function()
    return false
  end)
  expect({ "caller" }, lines(b), "pause cancels armed flush")
  fast_event(function()
    resumed(log, 1, false)
  end)
  expect_lines(log, { "pending", "unread" })
  assert(vim.bo[b].undolevels == 100)
  log:destroy()
  api.nvim_buf_call(b, function()
    vim.cmd("silent undo")
  end)
  expect({ "caller" }, lines(b), "lent history preserved")
  api.nvim_win_close(w, true)
  api.nvim_buf_delete(b, { force = true })
end

pause_queued_ready()
pause_bounds()
pause_readers()
pause_lent()

-- Each reader owns its chrome slot. The notice survives repeat resume and
-- remount, then clears on ordinary output, clear or a new pause.
do
  local log = new_log({ max_lines = 2, flush_ms = 0 })
  local b = log:bufnr()
  local function reader()
    local ctx = { bufnr = b, attachment = "owned_display" }
    ctx._set_right_chrome = function(fragments)
      assert(not vim.in_fast_event())
      ctx.notice = fragments
    end
    log:attach(ctx)
    return ctx
  end
  local left, right = reader(), reader()
  for _, action in ipairs({ "flush", "clear", "pause" }) do
    log:pause()
    log:append("one\ntwo\nthree\n")
    resumed(log, 3, true)
    resumed(log, 0, false)
    local expected = { { "3 unread", "DevonInfo" }, { " truncated", "DevonWarn" } }
    expect(expected, left.notice, "left notice")
    expect(expected, right.notice, "right notice")
    log:detach(right)
    assert(right.notice == nil)
    right = reader()
    expect(expected, right.notice, "reattached notice")
    if action == "flush" then
      log:append("four\n")
      expect_lines(log, { "three", "four" })
    elseif action == "clear" then
      log:clear()
    else
      log:pause()
    end
    assert(left.notice == nil and right.notice == nil)
  end
  log:append("pending\n")
  log:destroy()
  checkpoint()
  assert(left.notice == nil and right.notice == nil)
end
