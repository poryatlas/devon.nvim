local api = vim.api
local function wait(predicate, label)
  assert(vim.wait(1200, predicate, 2), label)
end

local function lines(n)
  return vim.tbl_map(tostring, vim.fn.range(1, n))
end

local function run(kind, group)
  local ui = require("devon")
  assert(ui.has("preview.follow"))
  local observe = function(w)
    return w:selection_source()
  end
  local follow = ui.preview.follow
  local helpers = vim.fn.fnamemodify(arg[0], ":p:h") .. "/helpers/"
  local probe = dofile(helpers .. "display_lifecycle.lua").probe()
  local widget = kind == "tree" and ui.tree.new()
    or ui.table.new({ show_header = false, columns = { { id = "name", title = "Name" } } })
  local function model(a, b)
    local list = {}
    for _, id in ipairs({ "a", "b" }) do
      local value = id == "a" and a or b
      if id ~= "a" or a then
        list[#list + 1] = { id = id, label = value, cells = { name = value } }
      end
    end
    widget:render(list)
  end
  model("A", "B")
  local layout = ui.layout.new({
    client = "follow",
    orientation = "horizontal",
    height = 9,
    panes = { { name = "items", widget = widget }, { name = "detail" } },
  })
  assert(layout:open())
  local source, pane = observe(widget), layout:pane("detail")
  local win = layout:winid("items")
  local function first()
    return api.nvim_buf_get_lines(pane:bufnr(), 0, 1, false)[1]
  end
  local function top()
    return api.nvim_win_call(pane:winid(), vim.fn.winsaveview).topline
  end
  local function settle()
    local tick = false
    vim.schedule(function()
      tick = true
    end)
    wait(function()
      return tick and not widget.paint_pending
    end, "waiting for commit")
  end
  local function request(id)
    wait(function()
      return #probe.requests > 0 and probe.requests[#probe.requests].id == id
    end, "expected request for " .. id)
    return probe.requests[#probe.requests]
  end
  settle()
  assert(source.snapshot(win).id == "a")
  local events = {}
  local off = source.observe(function(what)
    table.insert(events, what)
  end)
  assert(not pcall(follow, widget:selection_source(), layout:pane("items"), probe.request))
  local controller = follow(source, pane, probe.request)
  local a1 = request("a")
  if group == "selection" then
    assert(widget:select_by_id("b", win))
    local b = request("b")
    assert(widget:select_by_id("a", win))
    local a2 = request("a")
    assert(a2.ctx.token > a1.ctx.token and a2 ~= a1)
    a2.reply({ lines = { "latest" } })
    wait(function()
      return first() == "latest"
    end, "missing A2")
    probe.capture(function()
      b.reply({ lines = { "obsolete B" } })
      a1.reply({ lines = { "obsolete A" } })
      a2.reply({ lines = { "duplicate" } })
      settle()
    end)
    assert(#probe.writes == 0 and first() == "latest", "obsolete write")
    for i = 1, 10 do
      local prior = request("a")
      model("A", "B" .. i)
      assert(not source.snapshot(win), "read before commit")
      prior.reply({ lines = { "old" } })
      settle()
      wait(function()
        return probe.requests[#probe.requests] ~= prior
      end, "unrelated progress")
      assert(first() ~= "old")
      if i >= 3 then
        request("a").reply({ lines = { "current" } })
        wait(function()
          return first() == "current"
        end, "starved by unrelated rows")
      end
    end
    local snap = assert(source.snapshot(win))
    model(nil, "B")
    model("A", "B")
    settle()
    assert(source.snapshot(win).selection ~= snap.selection, "lost selection epoch")
    widget:set_state("error", "failed")
    settle()
    assert(not source.snapshot(win))
    widget:set_state("ready")
    settle()
    local second = api.nvim_open_win(
      widget.bound_bufnr,
      true,
      { relative = "editor", row = 1, col = 1, width = 30, height = 5 }
    )
    widget:mount(second)
    settle()
    assert(widget:select_by_id("b", second))
    wait(function()
      return request("b").ctx.winid == second
    end, "second reader")
    assert(layout:focus("detail"))
    local active = assert(source.snapshot(), "detail forgot the active reader")
    assert(active.winid == second and active.id == "b")
    api.nvim_win_close(second, true)
    settle()
    controller:destroy()
    assert(layout:focus("items"))
    assert(widget:select_by_id("a", win))
    controller = follow(source, pane, probe.request)
    local loan = api.nvim_create_buf(true, false)
    request("a").reply({ bufnr = loan })
    assert(pane:bufnr() == loan)
    layout.on_pane_rebind = function(name)
      if name == "detail" then
        layout.on_pane_rebind = nil
        assert(widget:select_by_id("a", win))
      end
    end
    local before = #probe.requests
    assert(widget:select_by_id("b", win))
    wait(function()
      return #probe.requests > before
    end, "no request after reentrant selection")
    local latest = probe.requests[#probe.requests]
    assert(latest.id == "a", "loan return superseded a reentrant selection")
    latest.reply({ lines = { "reentrant" } })
    assert(first() == "reentrant")
    controller:destroy()
    api.nvim_buf_delete(loan, { force = true })
    local real_timer, timers = vim.uv.new_timer, {}
    vim.uv.new_timer = function()
      local timer = {}
      function timer:start(ms, interval, callback)
        assert(ms == 50 and interval == 0)
        self.callback = callback
        table.insert(timers, self)
      end
      function timer:close()
        self.closed = true
      end
      return timer
    end
    local called
    controller = follow(source, pane, function(id, ctx)
      called = ctx.item
      return { lines = { id } }
    end, { debounce_ms = 50 })
    assert(widget:select_by_id("b", win))
    assert(widget:select_by_id("a", win))
    local timer = timers[#timers]
    vim.uv.new_timer = real_timer
    for i = 1, 4 do
      model("A", "T" .. i)
      settle()
      assert(
        not called and timers[#timers] == timer and not timer.closed,
        "debounce reset by unrelated updates"
      )
    end
    timer.callback()
    wait(function()
      return first() == "a"
    end, "debounced selection not delivered")
    assert(timer.closed and called == widget:get("a"), "debounce did not read latest commit")
    assert(vim.tbl_contains(events, "invalidate") and vim.tbl_contains(events, "read"))
  else
    local long = lines(140)
    a1.reply({ lines = long })
    wait(function()
      return first() == "1"
    end, "initial preview")
    api.nvim_win_call(pane:winid(), function()
      vim.fn.winrestview({ lnum = 50, topline = 50 })
    end)
    assert(top() == 50)
    model("A2", "B")
    settle()
    request("a").reply({
      doc = {
        lines = vim.tbl_map(function(t)
          return { text = t, spans = { { 0, #t, hl = "DevonOk" } } }
        end, long),
      },
    })
    wait(function()
      return first() == "1" and top() == 50
    end, "refresh position")
    for _, id in ipairs({ "b", "a" }) do
      assert(widget:select_by_id(id, win))
      request(id).reply({ lines = long })
      wait(function()
        return top() == 1 and first() == "1"
      end, "new selection position")
    end
    local file = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(file, 0, -1, false, long)
    local user = api.nvim_get_current_win()
    local tick = api.nvim_buf_get_changedtick(file)
    model("file", "B")
    settle()
    request("a").reply({ bufnr = file })
    wait(function()
      return pane:bufnr() == file
    end, "borrow")
    controller:scroll(5)
    assert(api.nvim_get_current_win() == user and vim.bo[file].modifiable)
    model("text", "B")
    settle()
    request("a").reply({ lines = { "back" } })
    wait(function()
      return first() == "back"
    end, "return")
    assert(api.nvim_buf_get_changedtick(file) == tick and not ui.buf.record(file))
    for _, invalid in ipairs({ { 1, 3 }, { 0, 4 }, { 0, 0 } }) do
      model("bad" .. vim.inspect(invalid), "B")
      settle()
      invalid.hl = "DevonOk"
      request("a").reply({ doc = { lines = { { text = "中", spans = { invalid } } } } })
      settle()
      assert(first() ~= "中")
    end
    local old = request("a")
    layout:close()
    old.reply({ lines = { "closed" } })
    assert(layout:open())
    wait(function()
      return request("a") ~= old
    end, "remount")
    api.nvim_buf_delete(file, { force = true })
  end
  off()
  off()
  local pending = probe.requests[#probe.requests]
  controller:destroy()
  controller:destroy()
  probe.capture(function()
    pending.reply({ lines = { "late" } })
  end)
  assert(#probe.writes == 0)
  layout:destroy()
end

local function hidden(kind, route)
  vim.o.columns, vim.o.lines = 40, 12
  local ui = require("devon")
  local w = kind == "tree" and ui.tree.new()
    or ui.table.new({ show_header = false, columns = { { id = "name", title = "Name" } } })
  local function model(label)
    w:render({ { id = "x", label = label, cells = { name = label } } })
  end
  model("X")
  local pair = ui.layout.new({
    orientation = "single",
    panes = { { name = "source", widget = w }, { name = "detail" } },
  })
  assert(pair:open())
  local target = pair
  if route == "foreign" then
    target = ui.layout.new({
      orientation = "single",
      panes = { { name = "detail" }, { name = "source" } },
    })
    assert(target:open())
  end
  local pane = target:pane("detail")
  local source = w:selection_source()
  local follow = ui.preview.follow
  local replies = {}
  local control = follow(source, pane, function(id, ctx, done)
    assert(id == "x")
    if ctx.winid then
      return { lines = { "Visible" } }
    end
    table.insert(replies, done)
  end)
  wait(function()
    return source.snapshot()
  end, "visible source")
  local b = source.snapshot().bufnr
  if route == "foreign" then
    wait(function()
      return api.nvim_buf_get_lines(pane:bufnr(), 0, 1, false)[1] == "Visible"
    end, "visible source in another layout")
    pair:switch_pane("detail")
    wait(function()
      return api.nvim_buf_get_lines(pane:bufnr(), 0, 1, false)[1] == ""
    end, "withdraw foreign source")
    assert(#replies == 0, "another layout used a hidden selection")
    control:destroy()
    target:destroy()
    pair:destroy()
    w:destroy()
    return
  end
  pair:switch_pane("detail")
  wait(function()
    return #replies == 1
  end, "hidden read")
  local function edit_hidden()
    vim.bo[b].modifiable = true
    api.nvim_buf_set_lines(b, 0, -1, false, { "Host replacement" })
    vim.bo[b].modifiable = false
  end
  if route == "pending" then
    edit_hidden()
    replies[1]({ lines = { "stale" } })
    assert(api.nvim_buf_get_lines(pane:bufnr(), 0, 1, false)[1] ~= "stale", "hidden text changed")
    control:destroy()
    pair:destroy()
    w:destroy()
    return
  end
  replies[1]({ lines = { "X" } })
  wait(function()
    return api.nvim_buf_get_lines(pane:bufnr(), 0, 1, false)[1] == "X"
  end, "hidden delivery")
  if route == "edited" then
    local snapshot, reads = source.snapshot, 0
    source.snapshot = function(...)
      reads = reads + 1
      return snapshot(...)
    end
    for _ = 1, 3 do
      api.nvim_exec_autocmds("SafeState", {})
      vim.cmd("redraw!")
    end
    assert(reads == 0 and #replies == 1, "idle preview sampled its source")
    source.snapshot = snapshot
    edit_hidden()
    api.nvim_exec_autocmds("SafeState", {})
    vim.cmd("redraw!")
  else
    model("changed")
  end
  wait(function()
    return api.nvim_buf_get_lines(pane:bufnr(), 0, 1, false)[1] ~= "X"
  end, "hidden invalidation")
  assert(#replies == 1)
  pair:switch_pane("source")
  wait(function()
    return source.snapshot()
  end, "source reattached")
  if route == "edited" then
    assert(api.nvim_buf_get_lines(b, 0, 1, false)[1]:find("X", 1, true), "source not repainted")
  end
  pair:switch_pane("detail")
  wait(function()
    return #replies == 2
  end, "second hidden read")
  if route == "edited" then
    replies[2]({ lines = { "Reattached" } })
    assert(api.nvim_buf_get_lines(pane:bufnr(), 0, 1, false)[1] == "Reattached")
  end
  pair:pane("source"):mount(nil)
  replies[2]({ lines = { "wrong" } })
  assert(api.nvim_buf_get_lines(pane:bufnr(), 0, 1, false)[1] ~= "wrong")
  control:destroy()
  pair:destroy()
  w:destroy()
end

local function lifecycle(kind, case)
  local ui = require("devon")
  assert(ui.has("preview.follow"))
  local follow = ui.preview.follow
  local widget = kind == "tree" and ui.tree.new()
    or ui.table.new({ show_header = false, columns = { { id = "label", title = "Label" } } })
  local function model(label)
    widget:render(label and { { id = "a", label = label, cells = { label = label } } } or {})
  end
  model("A")
  local layout = ui.layout.new({
    height = 9,
    orientation = "horizontal",
    panes = { { name = "items", widget = widget }, { name = "detail" } },
  })
  assert(layout:open())
  local source = widget:selection_source()
  wait(function()
    return source.snapshot()
  end, "initial selection")
  local target = layout:pane("detail")
  local home = target:bufnr()
  local requests = {}
  local function request(_, ctx, done)
    requests[#requests + 1] = { reply = done, token = ctx.token, item = ctx.item }
  end
  local function next_request(label)
    local n = #requests
    model(label)
    wait(function()
      return #requests > n
    end, "request " .. label)
    return requests[#requests].reply
  end
  local function first()
    return api.nvim_buf_get_lines(target:bufnr(), 0, 1, false)[1]
  end
  local function top()
    return api.nvim_win_call(target:winid(), vim.fn.winsaveview).topline
  end
  local function mapped()
    return api.nvim_win_call(layout:winid("items"), function()
      return vim.fn.maparg("<C-d>", "n") ~= ""
    end)
  end
  if case == "subscription" then
    local released = 0
    local dead = {
      snapshot = source.snapshot,
      observe = function(callback)
        callback("read")
        callback("destroy")
        return function()
          released = released + 1
        end
      end,
    }
    local stopped = follow(dead, target, request)
    stopped:destroy()
    assert(released == 1 and not mapped() and #requests == 0, "incomplete subscription cleanup")
    local eager = {
      snapshot = source.snapshot,
      observe = function(callback)
        local unsubscribe = source.observe(callback)
        callback("read")
        return function()
          released = released + 1
          unsubscribe()
        end
      end,
    }
    local replacement = follow(eager, target, request)
    assert(#requests == 1 and released == 1 and mapped(), "eager observer lost first read")
    requests[1].reply({ lines = { "first" } })
    assert(first() == "first")
    next_request("updated")({ lines = { "updated" } })
    assert(first() == "updated" and #requests == 2)
    replacement:destroy()
    replacement:destroy()
    assert(released == 2 and not mapped())
    layout:destroy()
    return
  end
  if case == "validation" then
    for _, options in ipairs({
      { debounce_ms = false },
      { debounce_ms = -1 },
      { debounce_ms = 0.5 },
      { scroll_keys = "yes" },
    }) do
      assert(not pcall(follow, source, target, request, options), "invalid options accepted")
      assert(not mapped() and not ui.buf.record(home).writer_token)
    end
    local subscribed = false
    local same = {
      snapshot = function()
        return { winid = target:winid(), bufnr = home }
      end,
      observe = function()
        subscribed = true
      end,
    }
    assert(not pcall(follow, same, target, request, { scroll_keys = false }) and not subscribed)
    local c = follow(source, target, request, { scroll_keys = false })
    assert(not mapped())
    c:destroy()
    layout:destroy()
    return
  end
  local c = follow(source, target, request)
  local initial = requests[#requests].reply
  if case == "last_mark" or case == "external_close" or case == "external_swap" then
    local b = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(b, 0, -1, false, lines(120))
    local reply = initial
    local routes = case == "last_mark" and { "switch", "destroy", "close" } or { case }
    for _, route in ipairs(routes) do
      reply({ bufnr = b })
      assert(target:bufnr() == b)
      c:scroll(5)
      assert(top() > 1)
      -- A newer mark set while the file is on loan must survive the return.
      if route == "destroy" then
        api.nvim_buf_del_mark(b, '"')
      else
        api.nvim_buf_set_mark(b, '"', 33, 1, {})
      end
      local mark = api.nvim_buf_get_mark(b, '"')
      if route == "switch" then
        next_request("text")({ lines = { "text" } })
        assert(target:bufnr() == home)
        reply = next_request("file")
      elseif route == "destroy" then
        c:destroy()
        c = follow(source, target, request)
        reply = requests[#requests].reply
      elseif route == "close" then
        layout:close()
      else
        if route == "external_swap" then
          api.nvim_win_set_buf(target:winid(), api.nvim_create_buf(false, true))
        else
          api.nvim_win_close(target:winid(), true)
        end
        wait(function()
          return vim.deep_equal(mark, api.nvim_buf_get_mark(b, '"'))
        end, "lost last cursor on " .. route)
      end
      assert(vim.deep_equal(mark, api.nvim_buf_get_mark(b, '"')), "lost last cursor on " .. route)
    end
    c:destroy()
    layout:destroy()
    api.nvim_buf_delete(b, { force = true })
    return
  elseif case == "loan_error" then
    local loan = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(loan, 0, -1, false, { "loan" })
    layout.on_pane_rebind = function(name)
      if name == "detail" then
        layout.on_pane_rebind = nil
        error("host rebind error")
      end
    end
    local ok, err = pcall(initial, { bufnr = loan })
    assert(not ok and tostring(err):find("host rebind error", 1, true))
    c:destroy()
    assert(target:bufnr() == home and not ui.buf.record(loan), "lost loan after host failure")
    api.nvim_buf_delete(loan, { force = true })
  elseif case == "fast" then
    local spec = { lines = { "first" } }
    ui.testing.run_fast_event(function()
      initial(spec)
      spec.lines[1] = "reused"
      initial(spec)
    end)
    assert(first() == "first", "fast completion reused mutable reply data")
    local stale = next_request("old")
    ui.testing.run_fast_event(function()
      stale({ lines = { "stale" } })
      model("latest")
    end)
    assert(first() ~= "stale")
    widget.coalescer.flush()
    requests[#requests].reply({ lines = { "latest" } })
    assert(first() == "latest")
  elseif case == "visibility" then
    initial({ lines = { "shown" } })
    assert(layout:focus("detail"))
    local win = layout:winid("items")
    local function hide(id, value)
      api.nvim_win_set_config(id, { hide = value })
      api.nvim_exec_autocmds("SafeState", {})
    end
    hide(win, true)
    wait(function()
      return first() == "" and not mapped()
    end, "hidden native source retained details")
    hide(win, false)
    wait(function()
      return #requests > 1
    end, "visible source did not resume")
    local pending = requests[#requests].reply
    assert(layout:focus("items"))
    hide(target:winid(), true)
    pending({ lines = { "old" } })
    assert(first() == "")
    hide(target:winid(), false)
    wait(function()
      return requests[#requests].reply ~= pending
    end, "visible target did not resume")
    requests[#requests].reply({ lines = { "fresh" } })
    assert(first() == "fresh")
    vim.keymap.set("n", "<C-d>", "zz", { buffer = widget.bound_bufnr })
    widget:set_state("error", "wait")
    widget.coalescer.flush()
    widget:set_state("ready")
    widget.coalescer.flush()
    assert(vim.fn.maparg("<C-d>", "n") == "zz", "follow reclaimed the host mapping")
    c:destroy()
    assert(vim.fn.maparg("<C-d>", "n") == "zz" and vim.fn.maparg("<C-u>", "n") == "")
  elseif case == "payload" then
    local payload = { revision = 1 }
    local data = { { id = "a", label = "A", cells = { label = "A" }, data = payload } }
    widget:render(data)
    widget.coalescer.flush()
    local pending = requests[#requests]
    assert(rawequal(pending.item, payload))
    payload.revision = 2
    widget:render(data)
    pending.reply({ lines = { "expired" } })
    assert(first() == "" and not source.snapshot(), "old payload accepted before commit")
    widget.coalescer.flush()
    assert(requests[#requests] ~= pending)
    requests[#requests].reply({ lines = { "new" } })
    assert(first() == "new")
  elseif case == "failure" then
    c:destroy()
    c = follow(source, target, function(_, ctx)
      return { lines = { ctx.item.label } }
    end)
    assert(first() == "A")
    local apply = ui.render._apply_internal
    ui.render._apply_internal = function(b, ns, doc, ...)
      if b == home and #doc.lines > 0 then
        return {}, false
      end
      return apply(b, ns, doc, ...)
    end
    model("failed")
    widget.coalescer.flush()
    ui.render._apply_internal = apply
    assert(first() == "", "failed preview left the old selection on screen")
    model("valid")
    widget.coalescer.flush()
    assert(first() == "valid")
  elseif case == "position" then
    initial({ lines = lines(100) })
    api.nvim_win_call(target:winid(), function()
      vim.fn.winrestview({ lnum = 50, topline = 50 })
    end)
    next_request("short")({ lines = lines(12) })
    assert(top() == 12 - api.nvim_win_get_height(target:winid()) + 1, "short document clamp")
    next_request("long")({ lines = lines(140) })
    api.nvim_win_call(target:winid(), function()
      vim.fn.winrestview({ lnum = 50, topline = 50 })
    end)
    model(nil)
    next_request("new")({ lines = lines(140) })
    assert(top() == 1, "ID reuse inherited an old position")
    next_request("empty")({ lines = {} })
    assert(first() == "")
    next_request("ambiguous")({
      doc = { lines = { { text = "x\ty", spans = { { 0, 1, hl = "DevonOk" } } } } },
    })
    assert(first() == "")
    next_request("plain")({ lines = { "one\ttwo" } })
    assert(first() == "one two")
  elseif case == "redirect" then
    local successor = api.nvim_create_buf(false, true)
    api.nvim_buf_set_lines(successor, 0, -1, false, { "host successor" })
    vim.wo[target:winid()].winfixbuf = false
    api.nvim_win_set_buf(target:winid(), successor)
    initial({ lines = { "late" } })
    wait(function()
      return not mapped()
    end, "source mapping leaked after target redirect")
    c:destroy()
    assert(api.nvim_win_get_buf(target:winid()) == successor and first() == "host successor")
  elseif case == "recovery" then
    initial({ lines = { "obsolete" } })
    local apply = ui.render._apply_internal
    for _, failures in ipairs({ 1, 2 }) do
      local tries, before = 0, #requests
      ui.render._apply_internal = function(b, ...)
        if b == widget.bound_bufnr then
          tries = tries + 1
          if tries <= failures then
            return {}, false
          end
        end
        return apply(b, ...)
      end
      model("try" .. failures)
      widget.coalescer.flush()
      assert(not source.snapshot())
      widget.coalescer.flush()
      ui.render._apply_internal = apply
      assert(tries == 2)
      if failures == 2 then
        wait(function()
          return first() == ""
        end, "failed paint did not withdraw stale preview")
        assert(not source.snapshot() and before == #requests)
        next_request("retry")({ lines = { "restored" } })
      else
        assert(source.snapshot() and before < #requests)
        requests[#requests].reply({ lines = { "restored" } })
      end
      assert(first() == "restored")
    end
  elseif case == "borrow" or case == "wipe" then
    local b = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(b, 0, -1, false, lines(120))
    vim.bo[b].filetype = "lua"
    if case == "wipe" then
      initial({ bufnr = b })
      assert(target:bufnr() == b)
      api.nvim_buf_delete(b, { force = true })
      wait(function()
        return target:bufnr() == home
      end, "invalid loan not returned")
      if not layout:is_open() then
        assert(layout:open())
      end
      next_request("back")({ lines = { "ok" } })
      assert(first() == "ok")
    else
      local reader = api.nvim_open_win(
        b,
        false,
        { relative = "editor", row = 0, col = 0, width = 20, height = 6, border = "none" }
      )
      api.nvim_win_call(reader, function()
        -- End the setup undo block before comparing the caller's history.
        vim.cmd("silent undo")
        vim.cmd("silent redo")
        vim.cmd("2,3fold")
        vim.cmd("normal! 30Gma")
        vim.fn.winrestview({ lnum = 30, topline = 27 })
      end)
      local function snapshot()
        return api.nvim_win_call(reader, function()
          return {
            vim.fn.winsaveview(),
            vim.fn.undotree(),
            vim.fn.foldclosed(2),
            vim.fn.getpos("'a"),
            vim.bo.modifiable,
            vim.bo.filetype,
            vim.bo.modified,
            api.nvim_buf_get_changedtick(b),
            api.nvim_buf_get_keymap(b, "n"),
            vim.wo.winhighlight,
            vim.wo.winfixbuf,
            vim.wo.scrollbind,
          }
        end)
      end
      local prior = snapshot()
      initial({ bufnr = b })
      assert(target:bufnr() == b)
      c:scroll(5)
      local set = target.set_buf
      target.set_buf = function()
        return false
      end
      assert(not pcall(c.destroy, c) and target:bufnr() == b and not mapped())
      target.set_buf = set
      c:destroy()
      assert(target:bufnr() == home and not ui.buf.record(b))
      assert(vim.deep_equal(prior, snapshot()), "borrow changed the other reader")
      api.nvim_win_close(reader, true)
      api.nvim_buf_delete(b, { force = true })
    end
  end
  c:destroy()
  layout:destroy()
end

return function(cases, group)
  for _, kind in ipairs({ "tree", "table" }) do
    if group == "display" then
      for _, route in ipairs({ "same", "foreign", "pending", "edited" }) do
        cases["follow_hidden_" .. route .. "_" .. kind] = function()
          hidden(kind, route)
        end
      end
    end
    local scenarios = group == "display"
        and {
          "borrow",
          "wipe",
          "position",
          "redirect",
          "last_mark",
          "external_close",
          "external_swap",
          "subscription",
        }
      or { "validation", "recovery", "payload", "failure", "visibility", "fast", "loan_error" }
    for _, case in ipairs(scenarios) do
      cases["follow_" .. case .. "_" .. kind] = function()
        lifecycle(kind, case)
      end
    end
    cases["follow_" .. group .. "_" .. kind] = function()
      run(kind, group)
    end
  end
end
