local ui, api = require("devon"), vim.api
local M = {}
local open = ui.confirm.open

function M.spec(version, id)
  id = id or "A"
  local lines = {}
  for i = 1, 100 do
    lines[i] = ("%s line %03d"):format(version, i)
  end
  return { review = { id = id, name = "Route " .. id, version = version }, lines = lines }
end

function M.start(opts)
  local state = { events = {}, owner = api.nvim_get_current_win() }
  local h
  local function record(event)
    table.insert(state.events, event)
  end
  h = open(
    vim.tbl_extend("force", { title = "Review", preview = M.spec("initial") }, opts or {}),
    function(ok)
      state.done = ok
      state.approved = h and h:approved()
      record("done:" .. tostring(ok))
    end
  )
  state.h = h
  h:on("confirm", function()
    state.first = h:approved()
    record("confirm")
  end)
  h:on("cancel", function()
    state.first = h:approved()
    record("cancel")
  end)
  h:on("close", function(ok)
    record("close:" .. tostring(ok))
  end)
  assert(h:approved() == nil)
  return state
end

function M.check(s, version)
  local ok = version ~= nil
  local events = { ok and "confirm" or "cancel", "close:" .. tostring(ok), "done:" .. tostring(ok) }
  assert(vim.deep_equal(s.events, events), vim.inspect(s.events))
  assert(not s.h:is_open() and s.done == ok)
  local expected = ok and M.spec(version).review or nil
  assert(vim.deep_equal(s.first, expected) and vim.deep_equal(s.approved, expected))
  if ok then
    s.first.id = "changed"
  end
  assert(vim.deep_equal(s.approved, expected) and vim.deep_equal(s.h:approved(), expected))
end

local function body(buf)
  return table.concat(api.nvim_buf_get_lines(buf, 0, -1, true), "\n")
end

local function refresh(h, token, version)
  h:update({ preview = M.spec(version), enabled = true, message = "Ready " .. version }, token)
end

-- Intercept only the 200 ms arming deadline; unrelated timers (including
-- those used to drain the main loop) keep the normal libuv implementation.
local function with_clock(work)
  local uv = vim.uv
  local original, hrtime = uv.new_timer, uv.hrtime
  local clock = { now = 0, base = hrtime(), timers = {} }
  uv.hrtime = function()
    return clock.base + clock.now * 1000000
  end
  uv.new_timer = function()
    local timer = {}
    function timer:start(ms, interval, fn)
      if ms ~= 200 then
        self.real = self.real or original()
        return self.real:start(ms, interval, fn)
      end
      assert(interval == 0)
      self.deadline = clock.now + ms
      self.fire = fn
      table.insert(clock.timers, self)
      return 0
    end
    function timer:stop()
      if self.real then
        return self.real:stop()
      end
      self.stopped = true
    end
    function timer:close()
      if self.real then
        return self.real:close()
      end
      self.closed = true
    end
    function timer:is_closing()
      if self.real then
        return self.real:is_closing()
      end
      return self.closed == true
    end
    return timer
  end
  function clock:advance(ms)
    self.now = self.now + ms
    for _, timer in ipairs(self.timers) do
      if not (timer.closed or timer.stopped or timer.fired) and timer.deadline <= self.now then
        timer.fired = true
        timer.fire()
      end
    end
  end
  local ok, err = xpcall(work, debug.traceback, clock)
  uv.new_timer, uv.hrtime = original, hrtime
  assert(ok, err)
end

function M.register(cases, keys, drain, fast)
  function cases.review_validation()
    local s = M.start()
    keys("<CR>")
    M.check(s)
    local wins, bufs = api.nvim_list_wins(), api.nvim_list_bufs()
    local callback = false
    for _, opts in ipairs({
      { preview = { lines = { "unsigned" } } },
      { preview = { review = { id = "A", name = "", version = "x" }, lines = { "x" } } },
      { preview = { review = { id = "A", name = " \t ", version = "x" }, lines = { "x" } } },
      {
        preview = { review = { id = "A", name = "\227\128\128", version = "x" }, lines = { "x" } },
      },
      { preview = { review = { id = "A", name = "A", version = "" }, lines = { "x" } } },
      { preview = M.spec("invalid"), bind = { widget = ui.tree.new(), id = "B" } },
      { preview = M.spec("invalid"), arm_delay_ms = -1 },
      { preview = M.spec("invalid"), arm_delay_ms = 0.5 },
      { preview = M.spec("invalid"), on_regenerate = false },
    }) do
      opts.title = "Review"
      assert(not pcall(open, opts, function()
        callback = true
      end))
      assert(
        not callback
          and vim.deep_equal(wins, api.nvim_list_wins())
          and vim.deep_equal(bufs, api.nvim_list_bufs())
      )
      if opts.bind then
        opts.bind.widget:destroy()
      end
    end
    for _, field in ipairs({ "title", "message", "cancel_label", "confirm_label" }) do
      s = M.start()
      keys("l")
      assert(s.h.choice == "confirm")
      s.h:update({ [field] = "Edited" })
      assert(s.h.choice == "cancel")
      keys("<CR>")
      M.check(s)
    end
    local doc = {
      review = M.spec("v1").review,
      doc = { lines = {
        { text = "Reviewed document", spans = {} },
      } },
    }
    s = M.start({ preview = doc })
    doc.review.version = "wrong"
    doc.doc.lines[1].text = "replaced"
    assert(body(s.h.detail:bufnr()) == "Reviewed document")
    keys("l<CR>")
    M.check(s, "v1")
  end

  function cases.review_presentation_interference()
    local modified = false
    local watch = api.nvim_create_autocmd("BufWinEnter", {
      callback = function(event)
        if api.nvim_buf_get_lines(event.buf, 0, 1, false)[1] == "initial line 001" then
          vim.bo[event.buf].modifiable = true
          api.nvim_buf_set_lines(event.buf, 0, -1, true, { "unreviewed replacement" })
          vim.bo[event.buf].modifiable = false
          modified = true
        end
      end,
    })
    local s = M.start()
    api.nvim_del_autocmd(watch)
    assert(modified and not s.h.armed)
    keys("l<CR>")
    M.check(s)
  end

  function cases.review_failed_choice_paint()
    local render = require("devon.render")
    local original = render._apply_internal
    local wins, bufs = api.nvim_list_wins(), api.nvim_list_bufs()
    local called, choice = false, nil
    render._apply_internal = function(b, ...)
      if b == choice then
        return { writes = 0 }, false
      end
      choice = choice or b
      return original(b, ...)
    end
    local ok = pcall(open, { title = "Review", preview = M.spec("broken") }, function()
      called = true
    end)
    render._apply_internal = original
    assert(not ok and not called)
    assert(
      vim.deep_equal(wins, api.nvim_list_wins()) and vim.deep_equal(bufs, api.nvim_list_bufs())
    )

    local s = M.start()
    render._apply_internal = function()
      return { writes = 0 }, false
    end
    keys("l")
    render._apply_internal = original
    M.check(s)
  end

  function cases.review_detail_readability()
    local function fold()
      vim.wo.foldmethod, vim.wo.foldenable = "manual", true
      vim.wo.foldtext = '"HIDDEN"'
      vim.cmd("1,$fold")
    end
    local hook = api.nvim_create_autocmd("BufWinEnter", {
      callback = function(ev)
        if api.nvim_buf_get_lines(ev.buf, 0, 1, false)[1] == "initial line 001" then
          fold()
        end
      end,
    })
    local s = M.start()
    api.nvim_del_autocmd(hook)
    assert(not s.h.armed and s.h.choice == "cancel", "folded first frame")
    keys("l<CR>")
    M.check(s)
    with_clock(function(clock)
      s = M.start({ arm_delay_ms = 200 })
      clock:advance(199)
      api.nvim_win_call(s.h.detail:winid(), fold)
      clock:advance(1)
      drain()
      assert(not s.h.armed, "folded at deadline")
      keys("l<CR>")
      M.check(s)
    end)
    for _, selected in ipairs({ false, true }) do
      for _, hide in ipairs({
        fold,
        function()
          vim.fn.matchadd("Conceal", ".*", 10, -1, { conceal = "x" })
          vim.wo.conceallevel = 3
          vim.wo.concealcursor = "n"
        end,
      }) do
        s = M.start()
        if selected then
          keys("l")
          assert(s.h.choice == "confirm")
        end
        api.nvim_win_call(s.h.detail:winid(), hide)
        if not selected then
          keys("l")
          assert(s.h.choice == "cancel")
        end
        keys("<CR>")
        M.check(s)
      end
    end
    s = M.start()
    api.nvim_win_call(s.h.detail:winid(), function()
      vim.wo.foldmethod, vim.wo.foldenable = "manual", true
      vim.cmd("1,2fold")
    end)
    keys("<C-d>l<CR>")
    M.check(s, "initial")
  end

  function cases.review_obstruction()
    local function cover(row, col, width, height, zindex)
      local b = api.nvim_create_buf(false, true)
      vim.bo[b].bufhidden = "wipe"
      return api.nvim_open_win(b, false, {
        relative = "editor",
        row = row,
        col = col,
        width = width,
        height = height,
        border = "none",
        zindex = zindex or 200,
        focusable = false,
      })
    end
    local function block(id, equal)
      local cfg = api.nvim_win_get_config(id)
      return cover(cfg.row, cfg.col, cfg.width + 2, cfg.height + 2, equal and cfg.zindex or nil)
    end
    local other = cover(0, 0, 120, 23)
    local s = M.start()
    assert(not s.h.armed, "covered first frame")
    api.nvim_win_close(other, true)
    keys("l<CR>")
    M.check(s)
    with_clock(function(clock)
      s = M.start({ arm_delay_ms = 200 })
      clock:advance(199)
      other = block(s.h.detail:winid())
      clock:advance(1)
      drain()
      assert(not s.h.armed, "covered deadline")
      api.nvim_win_close(other, true)
      refresh(s.h, s.h:mark_stale(), "fresh")
      clock:advance(200)
      drain()
      keys("l<CR>")
      M.check(s, "fresh")
    end)
    for _, side in ipairs({ "detail", "choice" }) do
      for _, selected in ipairs({ false, true }) do
        s = M.start()
        if selected then
          keys("l")
        end
        other = block(side == "detail" and s.h.detail:winid() or s.h.winid, selected)
        keys(selected and "<CR>" or "l<CR>")
        M.check(s)
        api.nvim_win_close(other, true)
      end
    end
    local under = cover(0, 0, 120, 30, 20)
    local outside = cover(1, 1, 10, 3)
    other = cover(0, 0, 120, 23)
    api.nvim_win_set_config(other, { hide = true })
    s = M.start()
    keys("l<CR>")
    M.check(s, "initial")
    for _, id in ipairs({ under, outside, other }) do
      api.nvim_win_close(id, true)
    end
  end

  function cases.review_visibility()
    for _, side in ipairs({ "detail", "choice" }) do
      local s = M.start()
      keys("l")
      local id = side == "choice" and s.h.winid or s.h.detail:winid()
      api.nvim_win_set_config(id, {
        relative = "editor",
        row = api.nvim_win_get_config(id).row,
        col = vim.o.columns + 1,
      })
      keys("<CR>")
      M.check(s)
    end
    local b = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(b, 0, -1, false, { "", " \t", "" })
    local file =
      { bufnr = b, review = M.spec("blank").review, changedtick = api.nvim_buf_get_changedtick(b) }
    local s = M.start({ preview = file })
    keys("l<CR>")
    M.check(s)
    api.nvim_buf_delete(b, { force = true })
    s = M.start({ preview = { review = M.spec("blank").review, lines = { "\194\160" } } })
    keys("l<CR>")
    M.check(s)
    for _, hide in ipairs({ "gutter", "fold", "conceal", "winbar" }) do
      local spec = M.spec("clipped")
      spec.review.name = string.rep("a", 34) .. "A"
      s = M.start({ preview = spec, message = "message" })
      keys("l")
      assert(s.h.choice == "confirm")
      if hide == "fold" then
        vim.wo.foldmethod, vim.wo.foldenable = "manual", true
        vim.cmd("1,2fold")
      elseif hide == "gutter" then
        vim.wo.wrap, vim.wo.number, vim.wo.numberwidth = false, true, 15
      elseif hide == "conceal" then
        vim.fn.matchadd("Conceal", ".*", 10, -1, { conceal = "x" })
        vim.wo.conceallevel = 2
      else
        vim.wo.winbar = "Extra row"
      end
      keys("<CR>")
      M.check(s)
    end
  end

  function cases.review_reentrant_reply()
    for _, valid in ipairs({ true, false }) do
      local s = M.start()
      local h = s.h
      local t, newer = h:mark_stale("first"), nil
      h:update(
        setmetatable({ preview = M.spec("superseded"), enabled = valid }, {
          __index = function()
            newer = newer or h:mark_stale("newer")
          end,
        }),
        t
      )
      assert(newer and not h.armed and body(h.bufnr):find("newer", 1, true))
      refresh(h, newer, "current")
      keys("l<CR>")
      M.check(s, "current")
    end
  end

  function cases.review_invalid_membership()
    for _, value in ipairs({ 42, "invalid", false }) do
      local widget = {
        _membership = function()
          return true, true
        end,
        _on_model_change = function()
          return function() end
        end,
      }
      local s = M.start({ bind = { widget = widget, id = "A" } })
      keys("l")
      widget._membership = function()
        return true, value
      end
      keys("<CR>")
      M.check(s, value == false and "initial" or nil)
    end
  end

  function cases.review_atomic_refresh()
    local s = M.start({ message = "original" })
    local h = s.h
    for _, invalid in ipairs({
      { lines = { false } },
      { bufnr = "invalid", changedtick = 0 },
      { lines = {} },
    }) do
      invalid.review = M.spec("rejected").review
      local t = h:mark_stale()
      fast(function()
        h:update({ enabled = true, message = "unverified", preview = invalid }, t)
      end)
      drain()
      h.recheck.run()
      refresh(h, t, "duplicate")
      assert(not h.armed and body(h.bufnr):find("original", 1, true))
      assert(not body(h.bufnr):find("unverified", 1, true))
    end
    refresh(h, h:mark_stale(), "fixed")
    keys("l<CR>")
    M.check(s, "fixed")
  end

  function cases.review_timer_failure()
    local original = vim.uv.new_timer
    for _, fail in ipairs({ "allocate", "start" }) do
      local closed = false
      vim.uv.new_timer = function()
        if fail == "start" then
          return {
            start = function()
              return nil, "timer unavailable"
            end,
            close = function()
              closed = true
            end,
          }
        end
      end
      local ok, s = pcall(M.start, { arm_delay_ms = 200 })
      vim.uv.new_timer = original
      assert(ok, s)
      assert(closed == (fail == "start"))
      assert(body(s.h.bufnr):find("Refresh required", 1, true))
      keys("l<CR>")
      M.check(s)
    end
  end

  function cases.review_early_wakeup()
    with_clock(function(clock)
      local s = M.start({ arm_delay_ms = 200 })
      -- libuv can wake against an older cached loop time after a synchronous draw.
      clock.timers[1].fire()
      drain()
      assert(not s.h.armed, "a timer wakeup alone cannot authorize confirmation")
      clock:advance(200)
      drain()
      assert(s.h.armed and s.h.choice == "cancel")
      keys("l<CR>")
      M.check(s, "initial")
    end)
  end

  function cases.review_deadline()
    with_clock(function(clock)
      for _, late in ipairs({ true, false }) do
        for _, bottom in ipairs({ true, false }) do
          local requests = {}
          local s = M.start({
            arm_delay_ms = 200,
            on_regenerate = function(h, token)
              assert(not vim.in_fast_event())
              table.insert(requests, { h, token })
            end,
          })
          local h = s.h
          local old = assert(clock.timers[#clock.timers], "missing initial arm timer")
          clock:advance(70)
          local r1 = h:mark_stale("first")
          drain()
          local r2 = h:mark_stale("second")
          drain()
          assert(type(r1) == "number" and r2 > r1 and requests[1][2] == r1 and requests[2][2] == r2)
          assert(requests[2][1] == h and not h.armed and h.choice == "cancel")
          clock:advance(150)
          if not late then
            refresh(h, r1, "obsolete")
            assert(not h.armed and not body(h.bufnr):find("obsolete"))
          end
          refresh(h, r2, "current")
          drain()
          local timer = assert(clock.timers[#clock.timers])
          assert(timer ~= old and timer.deadline == clock.now + 200)
          old.fire()
          drain()
          assert(not h.armed and api.nvim_win_get_height(h.detail:winid()) == 10)
          local function view()
            return vim.fn.getwininfo(h.detail:winid())[1]
          end
          assert(view().topline == 1)
          if bottom then
            keys(("<C-d>"):rep(21))
            assert(view().botline == 100)
          end
          clock:advance(199)
          if late then
            refresh(h, r1, "obsolete")
          end
          h:update({ preview = M.spec("wrong"), message = "wrong", enabled = true })
          h:update({ enabled = false, reason = "duplicate" }, r2)
          keys("l")
          assert(
            not h.armed and h.choice == "cancel" and body(h.bufnr):find("Ready current", 1, true)
          )
          assert(body(h.detail:bufnr()):find("current line 001", 1, true))
          clock:advance(1)
          drain()
          assert(h.armed and h.choice == "cancel" and h:approved() == nil)
          assert(bottom and view().botline == 100 or not bottom and view().topline == 1)
          keys("l")
          h:update({ preview = M.spec("wrong"), message = "wrong" })
          assert(h.choice == "confirm" and h.armed)
          keys("<CR>")
          M.check(s, "current")
        end
      end
      local s = M.start({ arm_delay_ms = 200 })
      clock:advance(199)
      keys("l<CR>")
      M.check(s)
      clock:advance(1)
      drain()
      M.check(s)
    end)
  end

  function cases.review_refresh()
    local a, b = M.start(), M.start({ preview = M.spec("initial", "B"), width = 33 })
    local x, y = a.h:mark_stale("first"), b.h:mark_stale("second")
    assert(y > x)
    a.h:update({ preview = false }, y)
    b.h:update({ preview = M.spec("cross", "B"), enabled = true }, x)
    assert(not a.h.armed and not b.h.armed)
    b.h:update({ preview = M.spec("current", "B"), enabled = true }, y)
    -- Both prompts must actually be readable when testing independent grants.
    for _, id in ipairs({ b.h.winid, b.h.detail:winid() }) do
      local cfg = api.nvim_win_get_config(id)
      api.nvim_win_set_config(id, { relative = "editor", row = cfg.row, col = 0 })
    end
    refresh(a.h, x, "right")
    assert(a.h.armed and b.h.armed)
    assert(a.h:_readable() and b.h:_readable())
    b.h:cancel()
    M.check(b)
    local old = a.h:mark_stale("closed")
    a.h:cancel()
    M.check(a)
    assert(a.h:mark_stale() == nil)
    refresh(a.h, old, "late")
    local s = M.start()
    local h = s.h
    local fresh = h:mark_stale("fresh")
    assert(fresh > old)
    refresh(h, old, "late")
    assert(not h.armed)
    refresh(h, fresh, "good")
    assert(h.armed)
    for _, bad in ipairs({
      { enabled = false, reason = "blocked" },
      { enabled = true },
      { enabled = true, preview = M.spec("wrong", "B") },
      { enabled = true, preview = { review = M.spec("empty").review, lines = {} } },
    }) do
      local token = h:mark_stale("refresh")
      h:update(bad, token)
      refresh(h, token, "duplicate")
      h:update({ enabled = true })
      assert(not h.armed and h.choice == "cancel")
    end
    local request = h:mark_stale("draw")
    local render = require("devon.render")
    local apply = render._apply_internal
    local failed_draw = false
    render._apply_internal = function(b, ...)
      if not failed_draw and b ~= h.bufnr then
        failed_draw = true
        error("injected preview write failure")
      end
      return apply(b, ...)
    end
    local ok, err = pcall(refresh, h, request, "broken")
    render._apply_internal = apply
    assert(ok, err)
    refresh(h, request, "duplicate")
    assert(failed_draw and not h.armed and h.choice == "cancel")
    assert(not body(h.bufnr):find("Ready broken", 1, true))
    local pending = h:mark_stale("running")
    h:update({ enabled = false, reason = "permission lost" })
    refresh(h, pending, "late")
    h:update({ message = "new wording" })
    assert(not h.armed and body(h.bufnr):find("permission lost", 1, true))
    refresh(h, h:mark_stale("retry"), "safe")
    keys("l<CR>")
    M.check(s, "safe")
    local failed = M.start({
      on_regenerate = function()
        error("backend unavailable")
      end,
    })
    local t = failed.h:mark_stale()
    drain()
    refresh(failed.h, t, "too late")
    keys("l<CR>")
    M.check(failed)
  end

  local function borrowed()
    local b = api.nvim_create_buf(true, false)
    api.nvim_buf_set_lines(b, 0, -1, true, M.spec("bound").lines)
    return b,
      { bufnr = b, review = M.spec("bound").review, changedtick = api.nvim_buf_get_changedtick(b) }
  end

  function cases.review_decorations()
    local ns = api.nvim_create_namespace("review-host")
    for _, kind in ipairs({ "overlay", "win_col", "inline", "right_align", "highlight" }) do
      local b, spec = borrowed()
      local opts = { virt_text = { { "CREATE route" } }, virt_text_pos = kind }
      if kind == "win_col" then
        opts.virt_text_pos, opts.virt_text_win_col = nil, 0
      elseif kind == "highlight" then
        opts = { end_col = 5, hl_group = "Comment" }
      end
      local id = api.nvim_buf_set_extmark(b, ns, 0, 0, opts)
      local s = M.start({ preview = spec })
      assert(s.h.armed == (kind == "highlight"), kind)
      keys("l<CR>")
      M.check(s, kind == "highlight" and "bound" or nil)
      assert(#api.nvim_buf_get_extmark_by_id(b, ns, id, {}) > 0, "host decoration lost")
      api.nvim_buf_delete(b, { force = true })
    end
    for _, side in ipairs({ "detail", "choice" }) do
      local s = M.start()
      keys("l")
      local b = side == "detail" and s.h.detail:bufnr() or s.h.bufnr
      api.nvim_buf_set_extmark(
        b,
        ns,
        0,
        0,
        { virt_text = { { "REPLACEMENT" } }, virt_text_pos = "overlay" }
      )
      keys("<CR>")
      M.check(s)
    end
  end

  function cases.review_file_mark()
    for _, replace in ipairs({ false, true }) do
      local b, spec = borrowed()
      api.nvim_buf_set_mark(b, '"', 33, 1, {})
      local s = M.start({ preview = spec })
      keys("<C-d>")
      if replace then
        refresh(s.h, s.h:mark_stale(), "fresh")
        assert(s.h.armed and s.h.detail:bufnr() ~= b)
      end
      keys("<CR>")
      M.check(s)
      assert(vim.deep_equal(api.nvim_buf_get_mark(b, '"'), { 33, 1 }), "last read position")
      api.nvim_buf_delete(b, { force = true })
    end
  end

  function cases.review_file_release()
    for _, replace in ipairs({ false, true }) do
      local b, spec = borrowed()
      local attach, old, host = api.nvim_buf_attach, 0, 0
      assert(attach(b, false, {
        on_lines = function()
          host = host + 1
        end,
      }))
      api.nvim_buf_attach = function(buf, initial, opts)
        if buf == b and opts.on_lines then
          local lines = opts.on_lines
          opts.on_lines = function(...)
            old = old + 1
            return lines(...)
          end
        end
        return attach(buf, initial, opts)
      end
      local s = M.start({ preview = spec })
      api.nvim_buf_attach = attach
      if replace then
        refresh(s.h, s.h:mark_stale(), "fresh")
      else
        s.h:cancel()
      end
      drain()
      api.nvim_buf_set_lines(b, 0, 1, true, { "edited" })
      assert(old == 0 and host == 1, "release only the review observer")
      if replace then
        keys("l<CR>")
      end
      M.check(s, replace and "fresh" or nil)
      api.nvim_buf_delete(b, { force = true })
    end
    local b, spec = borrowed()
    local s = M.start({ preview = spec })
    keys("l")
    api.nvim_buf_set_lines(b, 0, 1, true, { "edited" })
    keys("<CR>")
    M.check(s)
    api.nvim_buf_delete(b, { force = true })
  end

  function cases.review_file()
    for _, when in ipairs({ "missing", "before", "visible", "deadline", "settling", "stable" }) do
      for _, unload in ipairs({ false, true }) do
        local b = api.nvim_create_buf(true, false)
        api.nvim_buf_set_lines(b, 0, -1, true, { "bound file" })
        local spec = { bufnr = b, review = M.spec("bound").review }
        local function drift()
          if unload then
            api.nvim_buf_delete(b, { unload = true, force = true })
          else
            api.nvim_buf_set_lines(b, 0, -1, true, { "different" })
          end
        end
        local s
        if when == "missing" then
          local wins, bufs = api.nvim_list_wins(), api.nvim_list_bufs()
          assert(not pcall(open, { title = "Review", preview = spec }, function() end))
          assert(
            vim.deep_equal(wins, api.nvim_list_wins())
              and vim.deep_equal(bufs, api.nvim_list_bufs())
          )
          s = M.start()
          s.h:update({ preview = spec, enabled = true }, s.h:mark_stale())
        else
          spec.changedtick = api.nvim_buf_get_changedtick(b)
          if when == "before" then
            s = M.start()
            local token = s.h:mark_stale()
            fast(function()
              vim.schedule(drift)
              s.h:update({ preview = spec, enabled = true }, token)
            end)
          elseif when == "deadline" then
            with_clock(function(clock)
              s = M.start({ preview = spec, arm_delay_ms = 200 })
              clock:advance(199)
              drift()
              clock:advance(1)
              drain()
            end)
          else
            s = M.start({ preview = spec })
            assert(s.h.detail:bufnr() == b and s.h.armed)
            if when == "visible" then
              drift()
            elseif when == "settling" then
              api.nvim_create_autocmd("WinClosed", { once = true, callback = drift })
            end
          end
        end
        drain()
        if s.h:is_open() then
          if when ~= "stable" and when ~= "settling" then
            assert(not s.h.armed, when)
          end
          keys("l<CR>")
        end
        M.check(s, when == "stable" and "bound" or nil)
        if api.nvim_buf_is_valid(b) then
          api.nvim_buf_delete(b, { force = true })
        end
      end
    end
  end

  function cases.review_backend()
    local owner = api.nvim_get_current_win()
    local widget = ui.tree.new()
    widget:mount(owner)
    local rows = {
      { id = "A", label = "Route A" },
      { id = "B", label = "Route B" },
      {
        id = "C",
        label = "Route C",
      },
    }
    widget:render(rows)
    drain()
    for _, change in ipairs({ "valid", "recreated", "version", "revoked" }) do
      local instance = {}
      local backend = { instance = instance, version = "v2", allowed = true }
      local verified, executions = {}, 0
      assert(widget:select_by_id("A", owner))
      with_clock(function(clock)
        local s = M.start({ bind = { widget = widget, id = "A" }, arm_delay_ms = 200 })
        local h = s.h
        local first, second = h:mark_stale(), h:mark_stale()
        refresh(h, second, "v2")
        clock:advance(100)
        assert(widget:select_by_id("B", owner))
        refresh(h, first, "old")
        clock:advance(100)
        drain()
        assert(h.armed and h.choice == "cancel")
        keys("l")
        widget:render(vim.deepcopy(rows))
        drain()
        assert(h.choice == "confirm" and widget:current_id(owner) == "B")
        assert(body(h.bufnr):find("Route A", 1, true))
        h:on("confirm", function()
          assert(widget:select_by_id("C", owner))
          if change == "recreated" then
            backend.instance = {}
          elseif change == "version" then
            backend.version = "v3"
          elseif change == "revoked" then
            backend.allowed = false
          end
          h:mark_stale()
          h:update({ enabled = false })
          h:cancel()
        end)
        keys("<CR>")
        M.check(s, "v2")
        assert(widget:current_id(owner) == "C")
        local approved = s.approved
        if s.done and approved then
          table.insert(verified, approved)
          if
            approved.id == "A"
            and backend.instance == instance
            and backend.version == approved.version
            and backend.allowed
          then
            executions = executions + 1
          end
        end
        assert(vim.deep_equal(verified, { M.spec("v2").review }))
        assert(executions == (change == "valid" and 1 or 0))
      end)
    end
    widget:destroy()
  end

  function cases.review_settlement()
    for _, point in ipairs({ "WinClosed", "WinEnter", "query" }) do
      for _, cause in ipairs({ "token", "recreate", "stale", "disable", "client" }) do
        local token = ui.guard.token()
        local widget = ui.tree.new()
        local row = { id = "A", label = "Route A" }
        widget:render({ row })
        local s, invoked, regens = nil, false, 0
        local function invalidate()
          if invoked then
            return
          end
          invoked = true
          if cause == "token" then
            token:cancel()
          elseif cause == "recreate" then
            widget:render({})
            widget:render({ row })
          elseif cause == "stale" then
            assert(s.h:mark_stale() == nil)
          elseif cause == "disable" then
            s.h:update({ enabled = false })
          else
            ui.close_all({ client = "review-test" })
          end
        end
        local query = token.is_cancelled
        function token:is_cancelled()
          if point == "query" and s and s.h.phase == "finishing" then
            invalidate()
          end
          return query(self)
        end
        s = M.start({
          client = "review-test",
          bind = { widget = widget, id = "A" },
          cancel_on = token,
          on_regenerate = function()
            regens = regens + 1
          end,
        })
        if point ~= "query" then
          local opts = { once = true, callback = invalidate }
          if point == "WinClosed" then
            opts.pattern = tostring(s.h.winid)
          else
            opts.buffer = api.nvim_win_get_buf(s.owner)
          end
          api.nvim_create_autocmd(point, opts)
        end
        keys("l<CR>")
        drain()
        assert(invoked and regens == 0, point .. " " .. cause)
        M.check(s)
        widget:destroy()
      end
    end
  end

  function cases.review_errors()
    for _, first in ipairs({ "query", "listener", "unsubscribe" }) do
      local s
      local err = {}
      local unsubs = {}
      local widget = {
        _membership = function()
          if s and s.h.phase == "finishing" and first == "query" then
            error(err, 0)
          end
          return true, true
        end,
        _on_model_change = function()
          return function()
            table.insert(unsubs, "model")
            error("second unsubscribe")
          end
        end,
      }
      local token = {
        is_cancelled = function()
          return false
        end,
        on_cancel = function()
          return function()
            table.insert(unsubs, "token")
            error(first == "unsubscribe" and err or "unsubscribe", 0)
          end
        end,
      }
      s = M.start({ bind = { widget = widget, id = "A" }, cancel_on = token })
      s.h:on("confirm", function()
        if first == "listener" then
          error(err, 0)
        end
      end)
      keys("l")
      local submit = api.nvim_buf_call(s.h.bufnr, function()
        return vim.fn.maparg("<CR>", "n", false, true).callback
      end)
      local ok, failure = pcall(submit)
      assert(not ok and failure == err, first .. " " .. tostring(failure))
      M.check(s, first ~= "query" and "initial" or nil)
      assert(vim.deep_equal(unsubs, { "token", "model" }))
    end
  end
end
return M
