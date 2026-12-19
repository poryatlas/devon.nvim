local M = {}

function M.configure(sink)
  local ui = require("devon")
  assert(ui.has("status.native_progress"))
  ui.setup({ progress_sink = sink })
end

-- Each scenario owns an embedded editor. The direct control builds its
-- arguments independently and uses the same silent command context.
function M.start(mode, before, action)
  local api, ui = vim.api, require("devon")
  local echo = api.nvim_echo
  local state = { calls = {}, events = {}, notices = {}, received = {}, depth = 0, maximum = 0 }
  local function listen()
    api.nvim_create_autocmd("Progress", {
      callback = function(e)
        table.insert(state.events, vim.deepcopy(e.data))
        if action == "reassert" then
          -- Bound a broken implementation so an infinite retry fails promptly.
          if #state.events < 8 then
            M.configure(ui.setup_opts.progress_sink)
          end
        elseif action and e.data.status == "running" then
          local once = action
          action = nil
          if once == "disable" then
            M.configure(false)
          else
            ui.notify("ended", nil, { key = "a", done = true })
            ui.notify("latest", nil, { key = "a", percent = 62 })
          end
        end
      end,
    })
  end
  if before then
    listen()
  end
  vim.o.laststatus = 2
  local _ = vim.ui
  vim.cmd("redraw!")
  assert(vim.ui.progress_status() == "")
  if not before then
    listen()
  end
  ui.setup({
    notify_sink = function(text, level)
      table.insert(state.notices, { text, level })
    end,
  })
  local function receive(item)
    table.insert(state.received, item)
  end
  if mode == "native" then
    M.configure("native")
  elseif mode == "function" then
    M.configure(receive)
  end
  api.nvim_echo = function(chunks, history, opts)
    if opts.kind ~= "progress" then
      return echo(chunks, history, opts)
    end
    local call = vim.deepcopy(opts)
    table.insert(state.calls, call)
    if state.fault == "throw" then
      error("transport unavailable")
    end
    if state.fault == "invalid" then
      return -1
    end
    if state.fault == "wrong" then
      return "another.id"
    end
    state.depth = state.depth + 1
    state.maximum = math.max(state.depth, state.maximum)
    call.receipt = echo(chunks, history, opts)
    state.depth = state.depth - 1
    if state.fault ~= "lost" then
      return call.receipt
    end
  end
  return function(opts, level, fault)
    state.fault = fault
    if opts == "disable" then
      M.configure(false)
    elseif opts == "replace" then
      M.configure(receive)
    elseif opts == "enable" then
      M.configure("native")
    elseif opts == "ignored_finish" then
      local saved = vim.o.eventignore
      vim.o.eventignore = "BufEnter,Progress"
      ui.notify("finished", nil, { key = "a", status = "success", clear_after_ms = 0 })
      vim.o.eventignore = saved
    elseif opts == "ignored_disable" then
      vim.cmd([[noautocmd lua require("devon").setup({ progress_sink = false })]])
    elseif opts == "finish_before_retry" then
      ui.testing.run_fast_event(function()
        vim.schedule(function()
          M.configure("native")
        end)
        ui.notify("finished", nil, { key = "a", done = true, clear_after_ms = 0 })
      end)
    elseif opts == "request" then
      local call = state.calls[#state.calls]
      _G.request_probe = function()
        assert(echo({ { "cancel requested" } }, false, {
          kind = "progress",
          id = call.id,
          source = call.source,
          status = "cancel",
        }) == call.id)
      end
      vim.cmd("silent lua request_probe()")
    elseif mode == "direct" then
      local src = opts.source
      if not src or src == "" or src == "nvim" then
        src = "devon"
      end
      _G.direct_probe = function()
        api.nvim_echo({ { "work" } }, false, {
          kind = "progress",
          id = "test." .. opts.key,
          source = src,
          status = opts.status or "running",
          percent = opts.percent,
        })
      end
      vim.cmd("silent lua direct_probe()")
      vim.cmd("redrawstatus")
    else
      ui.notify("work", level, opts)
    end
    state.items = ui.status_items()
    state.summary = vim.ui.progress_status()
    return state
  end
end

local function scenario(attached, mode, run, before, action)
  local frames = {}
  attached.run(function(ui)
    ui.exec(
      [[step=dofile("tests/helpers/native_progress.lua").start(...)]],
      mode,
      before or false,
      action or false
    )
    local function frame()
      local n = ui.flushes()
      ui.rpc("nvim_command", "redraw!")
      ui.await("progress redraw", function()
        return ui.flushes() > n
      end)
      return frames[#frames]
    end
    local empty = frame()
    assert(#empty == 40 and #empty[39] == 120 and empty[39]:find("[No Name]", 1, true))
    local function step(opts, expected, level, fault)
      local start = #frames
      local state = ui.exec("return step(...)", opts, level or vim.log.levels.INFO, fault or false)
      if type(opts) == "table" and expected == "37%(1)" and #state.calls == 1 then
        ui.await("first visible native progress", function()
          return #frames > start and frames[#frames][39]:find(expected, 1, true)
        end)
      end
      local lines = frame()
      for i = start + 1, #frames do
        local grid = table.concat(frames[i], "\n")
        local _, count = grid:gsub("%d+%%", "")
        assert(count <= 1 and frames[i][40] == empty[40], "duplicate progress: " .. grid)
        local transient = frames[i][39]
        assert(
          transient == frames[start][39] or transient == lines[39],
          "stale intermediate progress: " .. transient
        )
      end
      local visible = lines[39]:match("%d+%%%(%d+%)") or ""
      if expected ~= nil then
        assert(visible == expected, vim.inspect({ mode, opts, expected, lines[39], state.summary }))
      end
      assert(state.maximum <= 1 and state.depth == 0)
      if mode == "off" or mode == "function" then
        assert(#state.calls == 0 and #state.events == 0)
      end
      return state, visible
    end
    run(step)
  end, {
    on_frame = function(lines)
      frames[#frames + 1] = lines
    end,
  })
end

function M.run(attached)
  local controls = {}
  for _, mode in ipairs({ "off", "function", "direct", "native" }) do
    scenario(attached, mode, function(step)
      local requests = 0
      local enabled = mode == "native" or mode == "direct"
      local function show(opts, expected)
        local state, visible = step(opts, not enabled and "" or expected)
        local call = state.calls[#state.calls]
        if enabled then
          assert(call.receipt == call.id and state.events[#state.events].id == call.id)
          assert(#state.events == #state.calls + requests)
        end
        if mode ~= "direct" then
          local item = state.items[1]
          assert(
            item.source == opts.source
              and item.percent == opts.percent
              and item.status == opts.status
          )
          if mode == "function" then
            assert(vim.deep_equal(item, state.received[#state.received]))
          end
        end
        return call and call.id, visible, state
      end
      local id, _, first = show({ key = "a", percent = 37 }, "37%(1)")
      if enabled then
        assert(#first.calls == 1)
      end
      assert(show({ key = "a", percent = 40 }, "40%(1)") == id)
      local other = show({ key = "b", percent = 60 }, "50%(2)")
      if enabled then
        assert(other ~= id)
      end
      show({ key = "b", status = "success" }, "40%(1)")
      show({ key = "a", status = "failed" }, "")
      local n = 0
      for _, src in ipairs({ false, "", "nvim", "client" }) do
        local task
        for _, fields in ipairs({
          {},
          { status = "running", percent = 0 },
          { percent = 100 },
          { percent = 37 },
          { status = "cancel" },
        }) do
          fields.key = "a"
          fields.source = src or nil
          n = n + 1
          local current, visible, state = show(fields, controls[n])
          if mode == "direct" then
            controls[n] = visible
          end
          if enabled then
            task = task or current
            local call = state.calls[#state.calls]
            assert(task == current and call.source == (src == "client" and src or "devon"))
            assert(call.percent == fields.percent and call.status == (fields.status or "running"))
            if fields.percent == 37 then
              requests = requests + 1
              local cancelled = step("request", "")
              if mode == "native" then
                assert(not cancelled.items[1].done)
              end
            end
          end
        end
      end
    end)
  end

  scenario(attached, "native", function(step)
    local notices = 0
    for _, level in ipairs({ vim.log.levels.INFO, vim.log.levels.WARN, vim.log.levels.ERROR }) do
      for _, status in ipairs({ false, "running", "success", "failed", "cancel" }) do
        for _, active in ipairs({ false, true }) do
          local prior = step("enable")
          if active then
            prior = step({ key = "a", percent = 37 }, "37%(1)")
          end
          local state = step({ key = "a", done = true, status = status or nil }, "", level)
          if level >= vim.log.levels.WARN then
            notices = notices + 1
          end
          assert(#state.notices == notices)
          local explicit = status and status ~= "running"
          assert(#state.calls == #prior.calls + ((active or explicit) and 1 or 0))
          if active or explicit then
            local e = state.events[#state.events]
            if active then
              assert(e.id == prior.calls[#prior.calls].id)
            end
            if explicit then
              assert(e.status == status)
            else
              assert(
                e.status == "cancel"
                  and e.data.devon.scope == "display"
                  and e.data.devon.reason == "unspecified"
              )
            end
          end
        end
      end
    end
  end)
  scenario(attached, "native", function(step)
    for _, ignored in ipairs({ "ignored_finish", "ignored_disable" }) do
      local first = step({ key = "a", percent = 37 }, "37%(1)")
      local suppressed = step(ignored, "37%(1)")
      assert(#suppressed.events == #first.events)
      local cleared = step("enable", "")
      local last = cleared.events[#cleared.events]
      assert(#cleared.events == #first.events + 1 and last.id == first.events[#first.events].id)
      assert(last.status == (ignored == "ignored_finish" and "success" or "cancel"))
      local next_task = step({ key = "a", percent = 63 }, "63%(1)")
      if ignored == "ignored_finish" then
        assert(last.id ~= next_task.events[#next_task.events].id)
      end
      step("disable", "")
      step("enable", "")
    end
  end)
  for _, before in ipairs({ true, false }) do
    for _, action in ipairs({ "disable", "restart" }) do
      scenario(attached, "native", function(step)
        local restart = action == "restart"
        local state = step({ key = "a", percent = 37 }, restart and "62%(1)" or "")
        local events = state.events
        assert(#events == (restart and 3 or 2) and state.maximum == 1)
        assert(events[2].id == events[1].id and events[2].status == "cancel")
        if restart then
          assert(events[3].id ~= events[1].id and events[3].percent == 62)
        end
      end, before, action)
    end
  end
  scenario(attached, "native", function(step)
    local first = step({ key = "a", percent = 37 }, "37%(1)", nil, "lost")
    assert(#first.calls == 1, "a listener retried an in-flight update")
    local second = step({ key = "b", percent = 63 }, "50%(2)", nil, "lost")
    assert(#second.calls == 2, "pending updates retried each other")
    local retired = step("disable", "", nil, "lost")
    assert(#retired.calls == 4, "a listener retried an in-flight withdrawal")
    local retried = step("enable", "")
    assert(#retried.calls == 6 and #retried.events == 6)
    local ids = {}
    for i = 5, 6 do
      local call = retried.calls[i]
      assert(call.status == "cancel" and call.receipt == call.id)
      ids[call.id] = true
    end
    assert(ids[first.calls[1].id] and ids[second.calls[2].id])
  end, false, "reassert")
  scenario(attached, "native", function(step)
    local active = step({ key = "a", percent = 37 }, "37%(1)")
    step({ key = "a", percent = 55 }, "37%(1)", nil, "invalid")
    local ended = step("finish_before_retry", "")
    assert(#ended.calls == 3 and #ended.events == 2 and #ended.items == 0)
    local close = ended.events[2]
    assert(close.id == active.calls[1].id and close.data.devon.reason == "unspecified")
  end)
  for _, fault in ipairs({ "throw", "invalid", "wrong", "lost" }) do
    scenario(attached, "native", function(step)
      local first = step({ key = "a", percent = 37 }, "37%(1)", nil, fault == "lost" and fault)
      local id = first.calls[1].id
      step({ key = "a", percent = 42 }, fault == "lost" and "42%(1)" or "37%(1)", nil, fault)
      local resumed = step({ key = "a", percent = 50 }, "50%(1)")
      assert(resumed.calls[3].id == id)
      local failed = step(
        { key = "a", status = "failed", clear_after_ms = 0 },
        fault == "lost" and "" or "50%(1)",
        vim.log.levels.WARN,
        fault
      )
      assert(#failed.items == 0 and #failed.notices == 1)
      local blocked =
        step({ key = "a", percent = 78 }, fault == "lost" and "" or "50%(1)", nil, fault)
      assert(#blocked.calls == 5 and blocked.calls[5].id == id)
      local cleared = step("enable", "")
      assert(#cleared.notices == 1 and cleared.calls[6].id == id)
      local fresh = step({ key = "a", percent = 78 }, "78%(1)")
      assert(fresh.calls[7].id ~= id)
      for _, choice in ipairs({ "disable", "replace" }) do
        step({ key = "a", percent = 40 }, nil, nil, fault)
        local clean = step(choice, "")
        assert(clean.events[#clean.events].data.devon.scope == "display")
        step("enable", "")
        local back = step({ key = "a", percent = 78 }, "78%(1)")
        assert(back.calls[#back.calls].id == fresh.calls[7].id)
      end
      for _, choice in ipairs({ "enable", "disable", "replace" }) do
        local prior = step({ key = "a", percent = 37 }, "37%(1)")
        local ending = step(
          { key = "a", status = "success", clear_after_ms = 0 },
          fault == "lost" and "" or "37%(1)",
          nil,
          fault
        )
        assert(#ending.items == 0)
        local clean = step(choice, "")
        local e = clean.events[#clean.events]
        assert(e.id == prior.calls[#prior.calls].id and #clean.items == 0 and #clean.notices == 1)
        assert(e.status == (choice == "enable" and "success" or "cancel"))
        step("enable", "")
      end
    end)
  end
  print("PASS native progress controls, receipts, reentry and disposal")
end

return M
