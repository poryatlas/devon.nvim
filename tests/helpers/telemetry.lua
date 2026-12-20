local ui, api = require("devon"), vim.api
local new = ui.tree.new

local function lazy(id, key)
  return { id = id, label = id, has_children = true, load_key = key, expanded = true }
end

local function leaf(id)
  return { id = id, label = id }
end

local function pending()
  local calls = {}
  local tree = new({
    on_expand = function(id, done)
      calls[id] = calls[id] or {}
      table.insert(calls[id], done)
    end,
  })
  return tree, calls
end

return function(cases, expect, drain, lines, window, view, offset, marks, with_apply)
  function cases.telemetry_patch()
    for _, summary in ipairs({ false, true }) do
      local opts = {
        columns = {
          { id = "lat", title = "Latency", width = 6 },
          { id = "rate", title = "Rate", width = 5 },
        },
        format_node = function(node)
          return summary and node.children and node.children[250].columns.lat or node.label
        end,
      }
      local tree = new(opts)
      local nodes = { { id = "root", label = "Root", expanded = true, children = {} } }
      local children = nodes[1].children
      for i = 1, 499 do
        children[i] =
          { id = tostring(i), label = "分支 " .. i, columns = { lat = "42ms", rate = "0" } }
      end
      local a, b = window(0, 74, 0), window(0, 80, 10)
      tree:render(nodes)
      tree:mount(a)
      tree:mount(b)
      drain(tree)
      local buf = api.nvim_win_get_buf(a)
      local ns = api.nvim_create_namespace("")
      api.nvim_buf_set_mark(buf, "a", 10, 1, {})
      api.nvim_buf_set_extmark(buf, ns, 9, 0, {})
      local external = marks(buf, ns)
      view(a, 251, 248)
      view(b, 391, 389)
      local saved = { tree:current_id(a), offset(a), tree:current_id(b), offset(b) }
      local changes = {}
      api.nvim_buf_attach(buf, false, {
        on_lines = function(_, _, _, first, last, after)
          table.insert(changes, { first, last, after })
        end,
      })
      tree:render(nodes)
      drain(tree)
      tree:update_node("250", { hl = "DevonInfo" })
      drain(tree)
      expect({}, changes, "no-op and style-only updates do not write")
      local old = tree:selection_source().item_at(1)
      local payload = {}
      tree:update_node("250", { columns = { lat = "43ms" }, data = payload })
      assert(tree:get("250").data == payload)
      assert(tree:get("root").children[250] == tree:get("250"))
      expect("0", tree:get("250").columns.rate, "untouched cell retained")
      expect("42ms", old.children[250].columns.lat, "screen snapshot remains stable")
      drain(tree)
      expect(summary and 2 or 1, #changes, "dependent rows alone are written")
      if not summary then
        expect({ 250, 251, 251 }, changes[1], "only the target row")
      end
      children[250].columns.lat = "43ms"
      children[250].hl, children[250].data = "DevonInfo", payload
      local oracle = new(opts)
      oracle:render(nodes)
      local c = window(0, 74, 20)
      oracle:mount(c)
      drain(oracle)
      expect(lines(api.nvim_win_get_buf(c)), lines(buf), "same as fresh full render")
      oracle:destroy()
      expect(
        saved,
        { tree:current_id(a), offset(a), tree:current_id(b), offset(b) },
        "independent readers"
      )
      expect({ 10, 1 }, api.nvim_buf_get_mark(buf, "a"), "unrelated mark")
      expect(external, marks(buf, ns), "unrelated extmark")
      local before = tree.dataset
      for _, patch in ipairs({
        { columns = { lat = 1 } },
        { columns = { bad = "0" } },
        { columns = { lat = { text = "bad", align = "center" } } },
        { children = {} },
        { load_key = "x" },
        { id = "x" },
        { hl = {} },
        { label = 3 },
      }) do
        assert(
          not pcall(
            tree.update_node,
            tree,
            "250",
            vim.tbl_extend("force", { label = "bad" }, patch)
          )
        )
      end
      assert(not pcall(tree.update_node, tree, "missing", {}))
      assert(tree.dataset == before)
      local paints = 0
      with_apply(function(apply)
        return function(...)
          paints = paints + 1
          return apply(...)
        end
      end, function()
        tree:batch(function()
          for i = 1, 20 do
            tree:update_node("250", { label = "node " .. i })
          end
        end)
        drain(tree)
      end)
      expect(1, paints, "batch paints once")
      tree:set_state("loading", "wait")
      drain(tree)
      local overlay = lines(buf)
      tree:update_node("250", { label = "queued" })
      drain(tree)
      expect(overlay, lines(buf), "overlay survives patch")
      for _, win in ipairs({ a, b }) do
        api.nvim_win_set_config(win, { hide = true })
      end
      tree:on_resize()
      tree:set_state("ready")
      tree:update_node("250", { label = "hidden" })
      drain(tree)
      expect(overlay, lines(buf), "no hidden writes")
      api.nvim_win_set_config(a, { hide = false })
      tree:on_resize()
      drain(tree)
      assert(lines(buf)[251]:find("hidden"))
      tree:destroy()
      for _, win in ipairs({ a, b, c }) do
        api.nvim_win_close(win, true)
      end
    end
  end

  function cases.telemetry_resubmitted_payload()
    local tree = new({
      format_node = function(node)
        return node.data.label
      end,
    })
    local data = { label = "first" }
    tree:render({ { id = "x", label = "x", data = data } })
    tree:mount(0)
    drain(tree)
    local source = tree:selection_source()
    local before = assert(source.snapshot())
    data.label = "second"
    tree:update_node("x", { data = data })
    assert(not source.snapshot(), "resubmitting an opaque table must expire old details")
    drain(tree)
    assert(lines(0)[1]:find("second"))
    local after = assert(source.snapshot())
    assert(after.content ~= before.content and after.selection == before.selection)
    assert(rawequal(data, tree:get("x").data))
    tree:destroy()
  end

  function cases.telemetry_reentrant_reply()
    for _, action in ipairs({ "delete", "collapse", "recreate", "patch" }) do
      local tree, calls = pending()
      tree:render({ lazy("x"), lazy("y") })
      local called, data = false, {}
      local child = setmetatable({ id = "child", label = "child", data = data }, {
        __index = function()
          if called then
            return
          end
          called = true
          if action == "delete" then
            tree:render({ lazy("y") })
          elseif action == "collapse" then
            tree:collapse("x")
          elseif action == "recreate" then
            tree:render({ lazy("y") })
            tree:render({ lazy("x"), lazy("y") })
            calls.x[2]({ leaf("replacement") })
          else
            tree:update_node("x", { label = "changed" })
          end
          calls.y[1]({ leaf("sibling") })
        end,
      })
      calls.x[1]({ child })
      assert(called)
      if action == "patch" then
        assert(tree:get("x").label == "changed" and rawequal(tree:get("child").data, data))
      else
        assert(not tree:get("child"), "revoked reply committed after " .. action)
        if action == "delete" then
          assert(not tree:get("x"))
        elseif action == "collapse" then
          tree:expand("x")
          expect(2, #calls.x, "collapsed load must restart")
        else
          assert(tree:get("replacement"))
        end
      end
      assert(tree:get("sibling") and #calls.y == 1, "concurrent sibling load was lost")
      tree:destroy()
    end
  end

  function cases.telemetry_fast_reply_snapshot()
    local tree, calls = pending()
    tree:render({ lazy("x"), lazy("y") })
    local data = {}
    local child = { id = "a", label = "initial", data = data, hl = { "DevonOk" } }
    local reply = { { id = "p", label = "p", children = { child } } }
    ui.testing.run_fast_event(function()
      calls.x[1](reply)
      child.label, child.hl[1] = "reused", "DevonError"
      reply[1] = leaf("replacement")
      calls.x[1](reply)
    end, { drain = false })
    calls.y[1]({ leaf("other") })
    drain(tree)
    assert(tree:get("other") and not tree:get("replacement"))
    local received = assert(tree:get("a"))
    expect("initial", received.label, "preserve the first delivered children")
    expect({ "DevonOk" }, received.hl, "nested styles captured before scheduling")
    assert(rawequal(received.data, data))
    tree:render({ lazy("x"), lazy("z") })
    ui.testing.run_fast_event(function()
      calls.z[1]({ leaf("partial"), leaf("duplicate") })
    end, { drain = false })
    tree:render({ lazy("z"), { id = "hidden", label = "h", children = { leaf("duplicate") } } })
    drain(tree)
    assert(not tree:get("partial") and not tree:get("z").children)
    tree:expand("z")
    calls.z[2]({})
    expect({}, tree:get("z").children, "late ID conflict fails atomically and allows retry")
    tree:destroy()
  end

  function cases.telemetry_generations()
    for _, kind in ipairs({
      "collapse",
      "ancestor",
      "recreate",
      "both",
      "move",
      "source",
      "branch",
      "explicit",
      "continuous",
    }) do
      local tree, calls = pending()
      local x, y, p, q = lazy("x"), lazy("y"), lazy("p"), lazy("q")
      p.children, q.children = { x }, {}
      tree:render({ p, q, y })
      if kind == "collapse" or kind == "both" then
        tree:collapse("x")
      end
      if kind == "ancestor" then
        tree:collapse("p")
      end
      if kind == "recreate" or kind == "both" then
        tree:render({ q, y })
      end
      if kind == "move" then
        p.children, q.children = {}, { x }
      end
      if kind == "source" then
        x.load_key = "2"
      end
      if kind == "branch" then
        p.load_key = "2"
      end
      if kind == "explicit" then
        x.children = {}
      end
      x.label = "X"
      tree:render(vim.deepcopy({ y, q, p }))
      tree:update_node("x", { label = "new" })
      calls.x[1]({ leaf("old") })
      calls.y[1]({ leaf("accepted") })
      calls.y[1]({ leaf("duplicate") })
      assert((tree:get("old") ~= nil) == (kind == "continuous"), kind)
      assert(tree:get("accepted") and not tree:get("duplicate"), kind)
      expect(1, #calls.y, kind)
      if kind == "source" or kind == "branch" or kind == "recreate" or kind == "move" then
        expect(2, #calls.x, kind)
        calls.x[2]({ leaf("current") })
        assert(tree:get("current"))
      end
      tree:destroy()
    end
  end

  function cases.telemetry_cache()
    local tree, calls = pending()
    local p, x, y = lazy("p"), lazy("x"), lazy("y")
    tree:render({ p })
    calls.p[1]({ x, y })
    tree:expand("x")
    expect(1, #calls.x, "already pending")
    calls.x[1]({ leaf("a") })
    tree:collapse("x")
    tree:update_node("a", { label = "cached" })
    tree:render({ p })
    assert(not pcall(tree.render, tree, { p, leaf("a") }))
    tree:expand("x")
    expect("cached", tree:get("a").label, "hidden patch persists")
    expect(1, #calls.x, "no reload")
    p.children = { x, y }
    x.load_key = "2"
    tree:render({ p })
    assert(not tree:get("a"))
    expect(2, #calls.x, "reload immediately")
    calls.y[1]({})
    calls.x[2]({ leaf("b") })
    tree:collapse("x")
    x.load_key = "3"
    tree:render({ p })
    assert(not tree:get("b"))
    expect(2, #calls.x, "wait for expand")
    tree:expand("x")
    calls.x[3]({ leaf("c") })
    tree:collapse("p")
    x.load_key = "4"
    tree:render({ p })
    assert(not tree:get("c"))
    expect(3, #calls.x, "wait for ancestor")
    tree:expand("p")
    tree:collapse("x")
    tree:expand("x")
    expect(5, #calls.x, "new request after cancel")
    calls.x[5]({ leaf("new") })
    calls.x[4]({ leaf("old") })
    assert(tree:get("new") and not tree:get("old"))
    expect(1, #calls.y, "empty list stays loaded")
    tree:destroy()
  end

  function cases.telemetry_reentrant_loader()
    local calls = 0
    local tree
    tree = new({
      on_expand = function(id, done)
        calls = calls + 1
        if calls == 1 then
          tree:collapse(id)
          tree:expand(id)
          done({ leaf("stale") })
        else
          done({})
        end
      end,
    })
    local nodes = {}
    for i = 1, 120 do
      nodes[i] = lazy(tostring(i))
    end
    tree:render(nodes)
    expect(121, calls, "each pending branch settles even with synchronous reentry")
    assert(not tree:get("stale"))
    tree:destroy()
  end

  function cases.telemetry_observer_reentry()
    local tree, calls = pending()
    tree:render({ lazy("x") })
    local reenter = true
    tree:selection_source().observe(function(event)
      if event == "invalidate" and reenter then
        reenter = false
        tree:expand("x")
      end
    end)
    tree:collapse("x")
    calls.x[1]({ leaf("stale") })
    assert(not tree:get("stale"), "collapse must revoke before calling observers")
    expect(2, #calls.x, "observer re-expansion starts another request")
    calls.x[2]({ leaf("ok") })
    assert(tree:get("ok"))
    tree:destroy()
  end

  function cases.telemetry_observer_error()
    local tree, calls = pending()
    tree:mount(0)
    drain(tree)
    local source = tree:selection_source()
    local events = {}
    local off = source.observe(function(event)
      if event == "invalidate" then
        error("broken observer")
      end
    end)
    source.observe(function(event)
      events[#events + 1] = event
    end)
    local ok, err = pcall(tree.render, tree, { lazy("x") })
    assert(not ok and tostring(err):find("broken observer"))
    drain(tree)
    expect({ "invalidate", "read" }, events, "observers and commit survive an exception")
    assert(calls.x, "first load must still start")
    off()
    calls.x[1]({ leaf("child") })
    drain(tree)
    expect("child", source.id_at(2), "child committed")
    tree:destroy()
  end

  function cases.telemetry_textlock()
    local trigger, target = api.nvim_create_buf(false, true), api.nvim_create_buf(false, true)
    local calls, locked = {}, false
    local tree = new({
      on_expand = function(id, done)
        api.nvim_buf_set_lines(target, 0, -1, false, { id })
        calls[id] = done
      end,
    })
    local work
    api.nvim_buf_attach(trigger, false, {
      on_lines = function()
        locked = true
        work()
        locked = false
      end,
    })
    local function under_lock(fn)
      work = fn
      api.nvim_buf_set_lines(trigger, 0, -1, false, { "trigger" })
    end
    under_lock(function()
      tree:render({ lazy("x"), lazy("y"), lazy("z") })
      tree:collapse("z")
    end)
    drain(tree)
    assert(calls.x and calls.y and not calls.z, "start only live loads outside textlock")
    local early = false
    tree:selection_source().observe(function()
      early = early or (locked and tree:get("child") ~= nil)
    end)
    under_lock(function()
      local list = { leaf("child") }
      calls.y(list)
      list[1].label = "mutated"
      calls.x({ leaf("stale") })
      tree:collapse("x")
    end)
    drain(tree)
    assert(not early and not tree:get("stale"), "defer commits and revoke collapsed loads")
    expect("child", tree:get("child").label, "snapshot before leaving textlock")
    tree:expand("x")
    under_lock(function()
      calls.x({ leaf("late") })
      tree:expand("z")
    end)
    tree:destroy()
    local reached = false
    vim.schedule(function()
      reached = true
    end)
    assert(vim.wait(1000, function()
      return reached
    end, 1))
    assert(not calls.z and not tree:get("late"))
    api.nvim_buf_delete(trigger, { force = true })
    api.nvim_buf_delete(target, { force = true })
  end

  function cases.telemetry_fast_start()
    local calls = {}
    local tree = new({
      on_expand = function(id, done)
        calls[#calls + 1] = { id, vim.in_fast_event() }
        api.nvim_get_current_win()
        done({ leaf("child") })
      end,
    })
    ui.testing.run_fast_event(function()
      tree:render({ lazy("x"), lazy("y") })
    end, { drain = false })
    tree:collapse("x")
    drain(tree)
    expect({ { "y", false } }, calls, "main-loop loading skips revoked requests")
    assert(tree:get("child"))
    tree:destroy()
  end

  function cases.telemetry_failure()
    local tree, calls = pending()
    local root = { id = "hidden", label = "Hidden", children = { leaf("dup") } }
    tree:render({ lazy("x"), root })
    tree:mount(0)
    calls.x[1]({ leaf("partial"), leaf("dup") })
    calls.x[1]({ leaf("late") })
    assert(not tree:get("partial") and not tree:get("late"))
    drain(tree)
    assert(lines(0)[1]:find("error"))
    tree:expand("x")
    calls.x[2](nil, "failed")
    tree:expand("x")
    calls.x[2]({ leaf("retried") })
    assert(not tree:get("retried"), "a previous failure cannot settle the retry")
    ui.testing.run_fast_event(function()
      calls.x[3]({ leaf("stale") })
    end, { drain = false })
    tree:collapse("x")
    tree:expand("x")
    ui.testing.run_fast_event(function()
      calls.x[4]({ leaf("fresh") })
    end)
    assert(tree:get("fresh") and not tree:get("stale"))
    tree:render({ lazy("z") })
    tree:destroy()
    calls.z[1]({ leaf("late") })
    assert(not tree:get("late"))
    local attempts = 0
    local sync = new({
      on_expand = function(_, done)
        attempts = attempts + 1
        if attempts == 1 then
          error("failed")
        end
        done({ leaf("ok") })
        done({})
      end,
    })
    sync:render({ lazy("x") })
    sync:expand("x")
    assert(sync:get("ok"))
    sync:destroy()
  end
end
