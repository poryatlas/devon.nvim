local api, fn = vim.api, vim.fn
local case = vim.json.decode(vim.env.DEVON_PTY_CASE)
local result = vim.env.DEVON_PTY_RESULT
local devon
local failed = false
local cleanup_term_job

local function report(name, value)
  assert(fn.writefile({ vim.json.encode({ name = name, value = value }) }, result, "a") == 0)
end

local function checked(work)
  return function(...)
    if failed then
      return
    end
    local ok, err = xpcall(work, debug.traceback, ...)
    if not ok then
      failed = true
      if cleanup_term_job then
        pcall(fn.jobstop, cleanup_term_job)
        cleanup_term_job = nil
      end
      report("failure", err)
      vim.schedule(function()
        vim.cmd("qa!")
      end)
    end
  end
end

local function expect(expected, actual, label)
  assert(
    vim.deep_equal(expected, actual),
    ("%s: expected %s, got %s"):format(label, vim.inspect(expected), vim.inspect(actual))
  )
end

local function at_safe_state(predicate, work)
  api.nvim_create_autocmd("SafeState", {
    callback = function()
      if predicate() then
        vim.schedule(checked(work))
        return true
      end
    end,
  })
end

local function pass()
  expect("", vim.o.mouse, "mouse stays disabled")
  expect("", vim.v.errmsg, "Neovim error")
  assert(
    not api.nvim_exec2("messages", { output = true }).output:find("E565", 1, true),
    "textlock error"
  )
  report("passed")
  vim.cmd("qa!")
end

local function clipboard_case()
  local calls = 0
  local function copy()
    calls = calls + 1
  end
  local function paste()
    calls = calls + 1
    return { { "clipboard sentinel" }, "v" }
  end
  vim.g.clipboard = {
    name = "devon-pty",
    copy = { ["+"] = copy, ["*"] = copy },
    paste = { ["+"] = paste, ["*"] = paste },
    cache_enabled = 0,
  }
  expect("devon-pty", fn["provider#clipboard#Executable"](), "counting clipboard provider")
  vim.o.clipboard = "unnamed,unnamedplus"
  local text = " 中\n接続 "
  local function copy_text()
    devon.yank(text)
    expect("unnamed,unnamedplus", vim.o.clipboard, "yank preserves clipboard settings")
    vim.o.clipboard = ""
    expect(text, fn.getreg('"'), "yank writes the unnamed register")
    expect(0, calls, "yank bypasses both clipboard providers")
    pass()
  end
  if case.action == "copy-key" then
    vim.keymap.set("n", "]y", checked(copy_text), { buffer = 0 })
    report("ready")
  else
    report("ready")
    copy_text()
  end
end

local function keyboard_case()
  local explicit = case.action == "close-code"
  api.nvim_buf_set_lines(0, 0, -1, false, { "first", "a x b", "last" })
  local code, host = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local tick = api.nvim_buf_get_changedtick(code)
  local closed, insertions, recordings = 0, 0, 0
  local layout = devon.layout.new({
    mode = "split",
    close_keys = (explicit or case.action == "sibling") and { "q" } or nil,
    panes = { { name = "code", role = "code", bufnr = code } },
    on_close = function()
      closed = closed + 1
    end,
  })
  assert(layout:open() and layout:focus("code"))
  if case.action == "sibling" then
    api.nvim_set_current_win(host)
  end
  api.nvim_create_autocmd("RecordingEnter", {
    callback = function()
      recordings = recordings + 1
    end,
  })
  api.nvim_create_autocmd("InsertEnter", {
    callback = function()
      insertions = insertions + 1
    end,
  })
  local follow = fn.exists("+follow") == 1
  local initial = follow and vim.bo.follow
  -- Finish only after all keystrokes, including a possible mode change, have drained.
  at_safe_state(function()
    return closed > 0
      or insertions > 0
      or (recordings > 0 and fn.reg_recording() == "" and fn.line(".") == 2)
  end, function()
    expect(0, insertions, "no accidental Insert mode")
    expect(tick, api.nvim_buf_get_changedtick(code), "source remains unchanged")
    expect("n", fn.mode(1), "not waiting for an operator")
    expect(false, api.nvim_get_mode().blocking, "no pending input")
    expect(explicit and 1 or 0, closed, "layout closes only in the explicit pane")
    expect(not explicit, layout:is_open(), "layout visibility")
    expect(explicit and 0 or 1, recordings, "native RecordingEnter")
    if not explicit then
      expect("l", fn.getreg("a"), "native macro contents")
      expect({ 2, 2 }, api.nvim_win_get_cursor(0), "reverse search")
      if follow then
        expect(not initial, vim.bo.follow, "q= toggles follow")
      end
    end
    layout:destroy()
    pass()
  end)
  report("ready")
end

local function resize_case()
  local layout
  local function focus(name, hidden)
    assert(layout:switch_pane(name))
    expect(nil, layout:winid(hidden), "inactive pane is hidden")
    expect(layout:winid(name), api.nvim_get_current_win(), "keyboard action focuses the pane")
    report(name)
  end
  layout = devon.layout.new({
    mode = "float",
    panes = {
      {
        name = "primary",
        actions = {
          {
            key = "]d",
            desc = "Detail",
            fn = checked(function()
              focus("detail", "primary")
            end),
          },
        },
      },
      {
        name = "detail",
        actions = {
          {
            key = "]p",
            desc = "Primary",
            fn = checked(function()
              focus("primary", "detail")
            end),
          },
        },
      },
    },
  })
  assert(layout:open() and layout:focus("primary"))
  expect("horizontal", layout:orientation(), "wide TUI orientation")
  local dimensions = { vertical = { 70, 55 }, single = { 40, 12 }, horizontal = { 120, 40 } }
  local transitions = { "vertical", "single", "horizontal" }
  local index = 0
  layout:on(
    "orientation",
    checked(function(orientation)
      index = index + 1
      expect(transitions[index], orientation, "PTY resize transition")
      expect(dimensions[orientation], { vim.o.columns, vim.o.lines }, "PTY resize dimensions")
      expect(layout:winid("primary"), api.nvim_get_current_win(), "resize preserves pane focus")
      expect(orientation ~= "single", layout:pane("detail"):is_visible(), "detail visibility")
      report(orientation)
      if orientation == "horizontal" then
        layout:destroy()
        pass()
      end
    end)
  )
  report("ready")
end

local function restore_rows_case()
  local rows = devon.table.new({ show_header = false, columns = { { id = "v", title = "Job" } } })
  local items = {}
  for i = 1, 90 do
    items[i] = { id = "job-" .. i, cells = { v = "Job " .. i } }
  end
  rows:render(items)
  local layout, saved
  local function action(key, target)
    return {
      key = key,
      desc = target,
      fn = checked(function()
        if target == "other" then
          expect("job-45", rows:current_id(api.nvim_get_current_win()), "keyboard row")
          saved = fn.winsaveview()
          assert(saved.topline > 1 and saved.topline < saved.lnum, "fixture must scroll")
        end
        assert(layout:switch_pane(target))
        report(target)
      end),
    }
  end
  layout = devon.layout.new({
    mode = "float",
    panes = {
      { name = "jobs", widget = rows, actions = { action("]o", "other") } },
      { name = "other", actions = { action("]j", "jobs") } },
    },
  })
  assert(layout:open() and layout:focus("jobs"))
  layout:on(
    "orientation",
    checked(function(orientation)
      assert(layout:winid("other") == api.nvim_get_current_win(), "focused pane survives")
      if orientation == "single" then
        assert(not layout:winid("jobs"), "jobs hidden at 40 columns")
      else
        assert(orientation == "horizontal" and layout:winid("jobs"), "jobs restored at 120 columns")
      end
      report(orientation)
    end)
  )
  at_safe_state(function()
    return api.nvim_buf_line_count(0) == 90
  end, function()
    report("ready")
    at_safe_state(function()
      return saved and layout:winid("jobs") == api.nvim_get_current_win()
    end, function()
      local actual = fn.winsaveview()
      expect("job-45", rows:current_id(api.nvim_get_current_win()), "restored business row")
      expect(saved.lnum - saved.topline, actual.lnum - actual.topline, "restored viewport offset")
      layout:destroy()
      pass()
    end)
  end)
end

local function embedded_pane()
  local ns = api.nvim_create_namespace("")
  local widget = { attached = 0, detached = 0 }
  function widget:attach(ctx)
    self.ctx = ctx
    self.attached = self.attached + 1
    local lease = devon.buf.attach(ctx.bufnr, ctx.attachment, { ns = ns })
    ctx.on_dispose(function()
      devon.buf.detach(ctx.bufnr, lease)
    end)
    if self.attached == 1 then
      local lines = {}
      for i = 1, 80 do
        lines[i] = { text = ("original widget %02d"):format(i), spans = {} }
      end
      devon.render.apply(ctx.bufnr, ns, { lines = lines })
    end
  end
  function widget:detach()
    self.ctx = nil
    self.detached = self.detached + 1
  end
  function widget:destroy() end

  local layout =
    devon.layout.new({ mode = "float", panes = { { name = "primary", widget = widget } } })
  assert(layout:open() and layout:focus("primary"), "could not open the occupied pane")
  local pane = layout:pane("primary")
  local win, bufnr = pane:winid(), pane:bufnr()
  local function save_view()
    return api.nvim_win_call(win, function()
      local view = fn.winsaveview()
      return { view.lnum, view.col, view.topline, view.leftcol }
    end)
  end
  api.nvim_win_call(win, function()
    fn.winrestview({ lnum = 18, col = 4, topline = 12 })
  end)
  local view = save_view()
  expect({ 18, 4, 12, 0 }, view, "seed a nontrivial pane view")

  return layout,
    pane,
    function()
      assert(layout:is_open() and pane:is_visible(), "prompt closed its enclosing layout")
      expect(win, pane:winid(), "restore the pane window")
      expect(bufnr, pane:bufnr(), "restore the pane buffer")
      expect(bufnr, api.nvim_win_get_buf(win), "restore the live window buffer")
      expect({ 2, 1 }, { widget.attached, widget.detached }, "restore the same widget once")
      assert(
        widget.ctx and widget.ctx.winid == win and widget.ctx.bufnr == bufnr,
        "restore widget binding"
      )
      expect(view, save_view(), "restore the pane cursor and scroll view")
    end
end

local function prompt_case()
  local prompt = assert(devon.prompt, "devon.prompt is unavailable")
  local action = case.action
  local debounce_ms = 60
  local prompts = {}
  local opts = { join_newlines = case.join_newlines }
  if action == "normal-escape" or action == "normal-q" then
    opts.esc_behavior = "normal"
  elseif action == "completion" then
    opts.default = "de"
    vim.o.completeopt = "menu,menuone"
  elseif action == "chain" then
    opts.default = "first"
  end
  local layout, restore
  if case.surface == "embedded" then
    layout, opts.pane, restore = embedded_pane()
  end
  local origin, tab = api.nvim_get_current_win(), api.nvim_get_current_tabpage()

  local function verify_focus()
    expect(origin, api.nvim_get_current_win(), "prompt restores its origin before done")
    expect(tab, api.nvim_get_current_tabpage(), "prompt restores its origin tab")
    if restore then
      restore()
    end
  end

  local function finish()
    -- Allow any incorrectly retained change debounce timer to fire after done().
    vim.defer_fn(
      checked(function()
        for _, state in ipairs(prompts) do
          expect(1, state.done, "exactly one done callback")
          expect(0, state.late_changes, "no on_change after settlement")
        end
        verify_focus()
        if layout then
          layout:destroy()
        end
        pass()
      end),
      debounce_ms + 50
    )
  end

  local function open(options, expected, on_done, on_ready)
    local state = { done = 0, late_changes = 0 }
    prompts[#prompts + 1] = state
    options.debounce_ms = debounce_ms
    options.on_change = function()
      if state.done > 0 or (state.handle and not state.handle:is_open()) then
        state.late_changes = state.late_changes + 1
      end
    end
    state.handle = prompt(
      options,
      checked(function(value)
        state.done = state.done + 1
        expect(1, state.done, "exactly one done callback")
        expect(expected, value, "exact committed text or cancellation")
        assert(not state.handle:is_open(), "done ran before the prompt closed")
        verify_focus()
        on_done()
      end)
    )
    assert(state.handle:is_open(), "prompt did not open")
    state.buf = api.nvim_get_current_buf()
    expect("devon_prompt", vim.bo[state.buf].filetype, "focused prompt buffer")
    at_safe_state(function()
      return fn.mode() == "i" and api.nvim_get_current_buf() == state.buf
    end, function()
      on_ready(state)
    end)
  end

  local function ready(state)
    if action == "completion" then
      api.nvim_create_autocmd("CompleteDone", {
        buffer = state.buf,
        once = true,
        callback = function()
          vim.schedule(checked(function()
            expect(0, fn.pumvisible(), "first Enter dismisses native completion")
            expect(0, state.done, "first Enter does not submit")
            assert(state.handle:is_open(), "first Enter closed the prompt")
            expect("i", fn.mode(), "first Enter stays in Insert mode")
            expect(state.buf, api.nvim_get_current_buf(), "first Enter stays in the prompt buffer")
            report("completion-dismissed")
          end))
        end,
      })
      fn.complete(1, { "devon", "device" })
      expect(1, fn.pumvisible(), "native completion menu is visible before Enter")
    elseif action == "normal-escape" or action == "normal-q" then
      at_safe_state(function()
        return fn.mode() == "n" and api.nvim_get_current_buf() == state.buf
      end, function()
        expect(0, state.done, "insert Escape does not settle the prompt in normal mode")
        assert(state.handle:is_open(), "insert Escape closed the prompt in normal mode")
        report("normal")
      end)
    end
    report("ready")
  end

  if action == "chain" then
    open(opts, "first", function()
      open({ default = "second" }, "second", finish, function()
        report("chain-ready")
      end)
    end, ready)
  else
    open(opts, action == "completion" and "devon" or case.expected, finish, ready)
  end
end

local function terminal_prompt_case()
  local prompt = assert(devon.prompt, "devon.prompt is unavailable")
  local debounce_ms = 60
  vim.cmd("vsplit")
  local term_win = api.nvim_get_current_win()
  local term_buf = api.nvim_create_buf(false, true)
  api.nvim_win_set_buf(term_win, term_buf)
  local term_job = fn.jobstart({ "/bin/sh", "-c", "exec cat" }, { term = true })
  assert(term_job > 0, "failed to start :terminal job")
  cleanup_term_job = term_job
  assert(
    vim.wait(1000, function()
      return vim.bo[term_buf].buftype == "terminal" and fn.jobwait({ term_job }, 0)[1] == -1
    end),
    "terminal buffer not ready"
  )

  local layout, pane, restore
  if case.surface == "embedded" then
    layout, pane, restore = embedded_pane()
    api.nvim_set_current_win(term_win)
  end
  local tab = api.nvim_get_current_tabpage()
  local initial_lines = api.nvim_buf_get_lines(term_buf, 0, -1, true)
  local state = { done = 0, late_changes = 0 }

  local function open_prompt()
    expect("t", api.nvim_get_mode().mode, "trigger runs in terminal mode")
    local opts = {
      default = case.default,
      esc_behavior = case.esc_behavior,
      pane = pane,
      debounce_ms = debounce_ms,
      on_change = function()
        if state.done > 0 or (state.handle and not state.handle:is_open()) then
          state.late_changes = state.late_changes + 1
        end
      end,
    }
    state.handle = prompt(
      opts,
      checked(function(value)
        state.done = state.done + 1
        expect(1, state.done, "exactly one done callback")
        expect(case.expected, value, "exact committed text or cancellation")
        assert(not state.handle:is_open(), "done ran before the prompt closed")
        expect(term_win, api.nvim_get_current_win(), "prompt restores terminal window")
        expect(tab, api.nvim_get_current_tabpage(), "prompt restores terminal tab")
        if restore then
          restore()
        end
        vim.defer_fn(
          checked(function()
            expect(1, state.done, "exactly one done callback after settle")
            expect(0, state.late_changes, "no on_change after settlement")
            expect(term_win, api.nvim_get_current_win(), "focus remains on terminal window")
            expect("nt", api.nvim_get_mode().mode, "closing prompt returns to terminal normal mode")
            expect("nt", fn.mode(1), "fn.mode(1) stays nt after prompt closes")
            expect(-1, fn.jobwait({ term_job }, 0)[1], "terminal job stays alive")
            expect(
              initial_lines,
              api.nvim_buf_get_lines(term_buf, 0, -1, true),
              "no input leaked into terminal buffer"
            )
            if layout then
              layout:destroy()
            end
            cleanup_term_job = nil
            fn.jobstop(term_job)
            fn.jobwait({ term_job }, 2000)
            if api.nvim_buf_is_valid(term_buf) then
              api.nvim_buf_delete(term_buf, { force = true })
            end
            pass()
          end),
          debounce_ms + 50
        )
      end)
    )
    assert(state.handle:is_open(), "prompt did not open from terminal mode")
    state.buf = api.nvim_get_current_buf()
    expect("devon_prompt", vim.bo[state.buf].filetype, "focused prompt buffer")
    if not case.burst then
      at_safe_state(function()
        return fn.mode() == "i" and api.nvim_get_current_buf() == state.buf
      end, function()
        if case.esc_behavior == "normal" then
          at_safe_state(function()
            return fn.mode() == "n" and api.nvim_get_current_buf() == state.buf
          end, function()
            vim.defer_fn(
              checked(function()
                expect("n", fn.mode(), "esc_behavior normal stays in Normal mode")
                expect(0, state.done, "insert Escape does not settle normal-mode prompt")
                assert(state.handle:is_open(), "insert Escape closed normal-mode prompt")
                report("normal")
              end),
              30
            )
          end)
        end
        report("prompt-insert")
      end)
    end
  end

  vim.keymap.set(
    "t",
    "<F6>",
    checked(function()
      if case.trigger == "schedule" then
        vim.schedule(checked(open_prompt))
      else
        open_prompt()
      end
    end),
    { buffer = term_buf, silent = true }
  )

  local ready_sent = false
  local function emit_ready()
    if not ready_sent and api.nvim_get_mode().mode == "t" then
      ready_sent = true
      report("ready")
    end
  end
  api.nvim_create_autocmd("ModeChanged", {
    once = true,
    callback = vim.schedule_wrap(checked(emit_ready)),
  })
  api.nvim_set_current_win(term_win)
  vim.cmd.startinsert()
  vim.schedule(checked(emit_ready))
end

api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = vim.schedule_wrap(checked(function()
    report("boot", tostring(vim.version()))
    local real_tui = false
    for _, ui in ipairs(api.nvim_list_uis()) do
      local client = api.nvim_get_chan_info(ui.chan).client
      real_tui = real_tui or (client and client.name == "nvim-tui")
    end
    assert(real_tui, "expected Neovim's real TUI")
    expect({ 120, 40 }, { vim.o.columns, vim.o.lines }, "initial PTY dimensions")
    vim.o.mouse, vim.o.laststatus, vim.o.showtabline = "", 0, 0
    vim.o.ttimeoutlen = 100
    devon = require("devon")
    if case.action == "yank" or case.action == "copy-key" then
      clipboard_case()
    elseif
      case.action == "native-code"
      or case.action == "sibling"
      or case.action == "close-code"
    then
      keyboard_case()
    elseif case.action == "resize" then
      resize_case()
    elseif case.action == "restore-rows" then
      restore_rows_case()
    elseif case.action == "terminal-prompt" then
      terminal_prompt_case()
    else
      prompt_case()
    end
  end)),
})
