local api, fn = vim.api, vim.fn
local case = vim.json.decode(vim.env.DEVON_PTY_CASE)
local result = vim.env.DEVON_PTY_RESULT
local devon
local failed = false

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
  report("ready")
  local text = " 中\n接続 "
  devon.yank(text)
  expect("unnamed,unnamedplus", vim.o.clipboard, "yank preserves clipboard settings")
  vim.o.clipboard = ""
  expect(text, fn.getreg('"'), "yank writes the unnamed register")
  expect(0, calls, "yank bypasses both clipboard providers")
  pass()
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
    if case.action == "yank" then
      clipboard_case()
    elseif case.action == "resize" then
      resize_case()
    else
      prompt_case()
    end
  end)),
})
