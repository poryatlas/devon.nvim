local api = vim.api
local ui = require("devon")
local M = {}

local function line(bufnr)
  return api.nvim_buf_get_lines(bufnr, 0, 1, true)[1]
end

local function clean(client)
  ui.close_all({ client = client })
end

local function expect_rejection(ok, err, reason)
  assert(not ok and tostring(err):find(reason, 1, true), tostring(err))
end

local function owner(kind, bufnr)
  if kind == "layout" then
    local layout = ui.layout.new({
      client = "A",
      panes = { { name = "draft", attachment = "owned_editable", bufnr = bufnr } },
    })
    return layout, layout:pane("draft")
  end
  local window = ui.win.new(kind, {
    client = "A",
    attachment = "owned_editable",
    bufnr = bufnr,
    enter = false,
  })
  return window, window
end

local function editor(bufnr, attachment)
  return ui.win.new("float", {
    client = "B",
    bufnr = bufnr,
    attachment = attachment,
    enter = false,
  })
end

-- Run after startup so native OptionSet runs during both lock and rollback.
function M.destroying_draft(kind, explicit, veto)
  local a, view = owner(kind)
  assert(a:open())
  local b = view:bufnr()
  api.nvim_buf_set_lines(b, 0, -1, true, { "draft" })
  a:close()
  assert(not vim.bo[b].modifiable and line(b) == "draft")

  local attachment = explicit and "owned_editable" or nil
  local admitted, successor, w, editable
  api.nvim_create_autocmd("OptionSet", {
    pattern = "modifiable",
    once = true,
    callback = function()
      admitted, successor = pcall(editor, b, attachment)
      if admitted then
        w = successor:open()
        editable = vim.bo[b].modifiable
      end
    end,
  })
  local delete = api.nvim_buf_delete
  if veto then
    api.nvim_buf_delete = function(target, opts)
      if target == b then
        error("draft wipe veto", 0)
      end
      return delete(target, opts)
    end
  end
  local ok, err = pcall(clean, "A")
  api.nvim_buf_delete = delete
  local label = kind .. (explicit and " explicit" or " inferred")
  assert(admitted ~= nil, label .. " OptionSet did not run")
  assert(
    not admitted,
    ("%s accepted a destroying draft (opened=%s editable=%s window_alive=%s buffer_alive=%s)"):format(
      label,
      tostring(w ~= nil),
      tostring(editable),
      tostring(w and api.nvim_win_is_valid(w)),
      tostring(api.nvim_buf_is_valid(b))
    )
  )
  expect_rejection(admitted, successor, "buffer is being destroyed")

  if veto then
    expect_rejection(ok, err, "draft wipe veto")
    assert(ui.buf.record(b).mode == "owned_editable" and not vim.bo[b].modifiable)
    local retry = editor(b, attachment)
    local retry_win = assert(retry:open())
    clean("A")
    assert(api.nvim_win_get_buf(retry_win) == b and vim.bo[b].modifiable and line(b) == "draft")
    api.nvim_buf_set_lines(b, 0, -1, true, { "retry draft" })
    retry:close()
    assert(not vim.bo[b].modifiable and line(b) == "retry draft")
    clean("B")
  else
    assert(ok, err)
  end
  assert(not api.nvim_buf_is_valid(b) and not a:is_open())
end

function M.shared_draft(kind, first, prebuilt, during_close)
  local caller = prebuilt and ui.buf.create_scratch({ attachment = "owned_editable" }) or nil
  local a, view = owner(kind, caller)
  assert(a:open())
  local b = view:bufnr()
  local other, w
  local function open_editor()
    other = editor(b, "owned_editable")
    w = assert(other:open())
  end
  if during_close then
    api.nvim_create_autocmd("OptionSet", {
      pattern = "modifiable",
      once = true,
      callback = open_editor,
    })
  else
    open_editor()
  end
  api.nvim_buf_set_lines(b, 0, -1, true, { "shared draft" })

  clean(first)
  local survivor = first == "A" and other or view
  assert(api.nvim_win_get_buf(survivor:winid()) == b and vim.bo[b].modifiable)
  assert(line(b) == "shared draft")
  if first == "A" then
    other:close()
  else
    a:close()
  end
  assert(not vim.bo[b].modifiable and line(b) == "shared draft")
  clean(first == "A" and "B" or "A")
  assert(not api.nvim_win_is_valid(w) and api.nvim_buf_is_valid(b) == prebuilt)
  if prebuilt then
    ui.buf.destroy(b)
    assert(not api.nvim_buf_is_valid(b))
  end
end

function M.open_prompt(embedded, early)
  local fixture = { origin = api.nvim_get_current_win(), events = {} }
  local unrelated = ui.win.new("float", { client = "unrelated", enter = false })
  fixture.unrelated = assert(unrelated:open())
  if embedded then
    local layout = ui.layout.new({ client = "host", panes = { { name = "display" } } })
    assert(layout:open())
    fixture.layout, fixture.pane = layout, layout:pane("display")
    fixture.original, fixture.window = fixture.pane:bufnr(), fixture.pane:winid()
  end
  if early then
    api.nvim_create_autocmd("FileType", {
      pattern = "devon_prompt",
      once = true,
      callback = function(ev)
        fixture.early_ok, fixture.early_result = pcall(editor, ev.buf, "owned_editable")
        if fixture.early_ok then
          fixture.early_result:destroy()
        end
      end,
    })
  end
  local function note(event, value)
    fixture.events[#fixture.events + 1] = event .. "=" .. tostring(value)
  end
  fixture.prompt = ui.prompt.open(
    { pane = fixture.pane, default = "draft", client = "A" },
    function(value)
      note("done", value)
    end
  )
  for _, event in ipairs({ "submit", "cancel", "close" }) do
    fixture.prompt:on(event, function(value)
      note(event, value)
    end)
  end
  fixture.bufnr = api.nvim_get_current_buf()
  fixture.prompt_win = api.nvim_get_current_win()
  return fixture
end

function M.try_prompt_editor(fixture, attachment)
  local b = fixture.bufnr
  assert(api.nvim_get_mode().mode == "i" and vim.bo[b].modifiable and line(b) == "draft")
  local ok, result = pcall(editor, b, attachment)
  fixture.admitted, fixture.result = ok, result
  if ok then
    fixture.editor_win = result:open()
    api.nvim_buf_set_lines(b, 0, -1, true, { "B-DRAFT" })
  else
    local reason = "buffer is reserved for a prompt"
    local layout_ok, layout_err = pcall(ui.layout.new, {
      client = "B",
      panes = { { name = "draft", bufnr = b, attachment = "owned_editable" } },
    })
    expect_rejection(layout_ok, layout_err, reason)
    local other = ui.win.new("float", { client = "B", enter = false })
    local w, previous = assert(other:open()), other:bufnr()
    local swap_ok, swap_err = pcall(other.set_buf, other, b)
    expect_rejection(swap_ok, swap_err, reason)
    assert(api.nvim_win_get_buf(w) == previous)
    fixture.other, fixture.other_bufnr = w, previous
  end
  clean("unrelated")
  assert(not api.nvim_win_is_valid(fixture.unrelated))
  assert(fixture.prompt:is_open() and #fixture.events == 0 and vim.bo[b].modifiable)
end

function M.closed_prompt(fixture, submit, early, cleaned_other)
  local b, w = fixture.bufnr, fixture.editor_win
  assert(
    not fixture.admitted,
    ("prompt admitted another editor (opened=%s window_alive=%s buffer_alive=%s events=%s)"):format(
      tostring(w ~= nil),
      tostring(w and api.nvim_win_is_valid(w)),
      tostring(api.nvim_buf_is_valid(b)),
      table.concat(fixture.events, ",")
    )
  )
  expect_rejection(fixture.admitted, fixture.result, "buffer is reserved for a prompt")
  if early then
    expect_rejection(fixture.early_ok, fixture.early_result, "buffer is reserved for a prompt")
  end
  local value = submit and "draft" or "nil"
  local expected =
    { submit and "submit=draft" or "cancel=nil", "close=" .. value, "done=" .. value }
  assert(vim.deep_equal(expected, fixture.events), vim.inspect(fixture.events))
  assert(not fixture.prompt:is_open() and not api.nvim_buf_is_valid(b))
  if fixture.pane then
    assert(fixture.pane:winid() == fixture.window and fixture.pane:bufnr() == fixture.original)
    assert(api.nvim_win_get_buf(fixture.window) == fixture.original)
    fixture.layout:destroy()
  else
    assert(
      not api.nvim_win_is_valid(fixture.prompt_win) and api.nvim_get_current_win() == fixture.origin
    )
  end
  clean("A")
  if cleaned_other then
    assert(not api.nvim_win_is_valid(fixture.other))
  else
    assert(api.nvim_win_get_buf(fixture.other) == fixture.other_bufnr)
  end
  clean("B")
  assert(
    not api.nvim_win_is_valid(fixture.other) and not api.nvim_buf_is_valid(fixture.other_bufnr)
  )
  assert(#fixture.events == 3 and vim.v.errmsg == "", vim.v.errmsg)
end

function M.attached()
  local transport = dofile("tests/helpers/attached_ui.lua")
  local load_cases = [[display_cases = dofile("tests/helpers/display_lifecycle.lua")]]
  transport.run(function(rpc)
    rpc.exec(load_cases)
    for _, kind in ipairs({ "float", "split", "layout" }) do
      for _, explicit in ipairs({ false, true }) do
        for _, veto in ipairs({ false, true }) do
          rpc.exec("display_cases.destroying_draft(...)", kind, explicit, veto)
        end
      end
      for _, first in ipairs({ "A", "B" }) do
        for _, prebuilt in ipairs({ false, true }) do
          rpc.exec("display_cases.shared_draft(...)", kind, first, prebuilt)
        end
      end
      rpc.exec("display_cases.shared_draft(...)", kind, "A", false, true)
    end
  end)
  transport.run(function(rpc)
    rpc.exec(load_cases)
    for _, embedded in ipairs({ false, true }) do
      for _, route in ipairs({ "A", "B", "submit", "cancel" }) do
        local early = route == "submit"
        rpc.exec("fixture = display_cases.open_prompt(...)", embedded, early)
        rpc.eventually("stable prompt insert", [[return { vim.api.nvim_get_mode().mode == "i" }]])
        rpc.exec("display_cases.try_prompt_editor(fixture, ...)", early and "owned_editable" or nil)
        if route == "A" or route == "B" then
          rpc.exec([[require("devon").close_all({client = ...})]], route)
          if route == "B" then
            rpc.exec([[
              assert(fixture.prompt:is_open() and #fixture.events == 0)
              require("devon").close_all({client = "A"})
            ]])
          end
        else
          rpc.input(route == "submit" and "<CR>" or "<Esc>")
        end
        rpc.eventually("prompt outcome and disposal", [[return { #fixture.events >= 3 }]])
        rpc.exec(
          "display_cases.closed_prompt(fixture, ...)",
          route == "submit",
          early,
          route == "B"
        )
      end
    end
  end)
end

local function host_split(side, text, view)
  local bufnr = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(bufnr, 0, -1, true, vim.fn["repeat"]({ text }, 120))
  local winid = api.nvim_open_win(bufnr, false, { split = side, win = 0, width = 25 })
  vim.wo[winid].winfixbuf = false
  api.nvim_win_call(winid, function()
    vim.fn.winrestview(view)
  end)
  assert(vim.deep_equal(api.nvim_win_get_cursor(winid), { view.lnum, view.col }))
  return {
    bufnr = bufnr,
    winid = winid,
    view = api.nvim_win_call(winid, vim.fn.winsaveview),
    text = text,
  }
end

local function check_host(host, label)
  local w = host.winid
  assert(api.nvim_win_is_valid(w), label .. " closed the host split")
  assert(api.nvim_win_get_buf(w) == host.bufnr, label .. " left the display in the host split")
  local saved = api.nvim_win_call(w, vim.fn.winsaveview)
  assert(
    vim.deep_equal(saved, host.view),
    label .. " changed the host view: " .. vim.inspect(saved)
  )
  assert(line(host.bufnr) == host.text, label .. " changed host text")
end

local function drain_raw_bindings()
  api.nvim_exec_autocmds("SafeState", {})
  local settled = false
  vim.schedule(function()
    settled = true
  end)
  assert(vim.wait(500, function()
    return settled
  end, 1))
end

function M.raw_takeover(first, second, same_window, order, route)
  local label =
    table.concat({ first, second, same_window and "same" or "cross", order, route }, " ")
  local origin = api.nvim_get_current_win()
  local a = host_split("right", "HOST", { lnum = 44, topline = 40, col = 2 })
  local b = same_window and a or host_split("left", "HOST2", { lnum = 65, topline = 60, col = 1 })
  local columns = { { id = "x", title = "X" } }
  local attachment = ({ prebuilt = "owned_display", lent = "lent_display" })[route]
  local caller
  if attachment == "owned_display" then
    caller = ui.buf.create_scratch()
  elseif attachment == "lent_display" then
    caller = api.nvim_create_buf(false, true)
  end
  local old =
    ui[first].new({ client = "A", columns = columns, bufnr = caller, attachment = attachment })
  old:mount(a.winid)
  old:set_state("loading", "before")
  local display = api.nvim_win_get_buf(a.winid)
  assert(display ~= a.bufnr)
  assert(
    vim.wait(500, function()
      return line(display):find("before", 1, true) ~= nil
    end, 1),
    label .. " first writer did not paint"
  )
  ui.buf.detach(display, assert(ui.buf.record(display).writer_token))

  if route == "blocked" then
    vim.wo[a.winid].winfixbuf = true
    local ok, err = pcall(clean, "A")
    expect_rejection(ok, err, "E1513")
    assert(api.nvim_win_get_buf(a.winid) == display and vim.wo[a.winid].winfixbuf, label)
  end
  local next_widget = ui[second].new({ client = "B", bufnr = display, columns = columns })
  if route == "failed" then
    local original = b.winid ~= a.winid and b.bufnr or display
    if same_window then
      local previous = ui.buf._watch_raw_window
      ui.buf._watch_raw_window = function()
        error("watch veto", 0)
      end
      local ok, err = pcall(next_widget.mount, next_widget, b.winid)
      ui.buf._watch_raw_window = previous
      expect_rejection(ok, err, "watch veto")
    else
      vim.wo[b.winid].winfixbuf = true
      local ok, err = pcall(next_widget.mount, next_widget, b.winid)
      expect_rejection(ok, err, "winfixbuf")
      vim.wo[b.winid].winfixbuf = false
    end
    assert(api.nvim_win_get_buf(a.winid) == display and api.nvim_win_get_buf(b.winid) == original)
  end
  next_widget:mount(b.winid)
  if route == "blocked" then
    vim.wo[a.winid].winfixbuf = false
  end
  next_widget:set_state("loading", "after")
  local token = assert(ui.buf.record(display).writer_token)
  assert(
    vim.wait(500, function()
      return line(display):find("after", 1, true) ~= nil
    end, 1),
    label .. " successor did not paint"
  )

  local replacement
  if route == "rebind" then
    replacement = api.nvim_create_buf(false, true)
    api.nvim_buf_set_lines(replacement, 0, -1, true, { "host replacement" })
    api.nvim_win_set_buf(a.winid, replacement)
    drain_raw_bindings()
  elseif route == "idle" then
    drain_raw_bindings()
  end

  clean(order)
  if order == "A" then
    if route ~= "rebind" or not same_window then
      assert(
        api.nvim_win_get_buf(b.winid) == display
          and rawequal(ui.buf.record(display).writer_token, token),
        label
      )
      next_widget:set_state("loading", "still writing")
      assert(
        vim.wait(500, function()
          return line(display):find("still writing", 1, true) ~= nil
        end, 1),
        label .. " successor stopped writing"
      )
    end
    if not same_window and not replacement then
      check_host(a, label)
    end
  elseif not same_window then
    check_host(b, label)
    if not replacement then
      assert(api.nvim_win_get_buf(a.winid) == display and api.nvim_buf_is_valid(display), label)
    end
  end
  clean(order == "A" and "B" or "A")

  if replacement then
    assert(
      api.nvim_win_get_buf(a.winid) == replacement and line(replacement) == "host replacement",
      label
    )
  else
    check_host(a, label)
  end
  if not same_window then
    check_host(b, label)
    api.nvim_win_close(b.winid, true)
    api.nvim_buf_delete(b.bufnr, { force = true })
  end
  assert(api.nvim_get_current_win() == origin, label .. " changed focus")
  assert(api.nvim_buf_is_valid(display) == (caller ~= nil), label .. " display lifetime")
  api.nvim_win_close(a.winid, true)
  api.nvim_buf_delete(a.bufnr, { force = true })
  for _, bufnr in pairs({ caller, replacement }) do
    api.nvim_buf_delete(bufnr, { force = true })
  end
end

-- Editing a file in the sole pristine window can replace the buffer in place.
-- Keep the first paint queued until the new document is visible.
function M.reused_display(kind, mounted)
  local path = vim.fn.fnamemodify(arg[0], ":p:h:h") .. "/LICENSE"
  local routes = { "edit", "noautocmd edit", "delete", "rename" }
  if mounted then
    routes[#routes + 1] = "context"
  end
  for _, route in ipairs(routes) do
    local b = api.nvim_get_current_buf()
    local widget = ui[kind].new({
      bufnr = route ~= "context" and b or nil,
      attachment = "lent_display",
      flush_ms = 0,
      columns = { { id = "label", title = "Label" } },
      show_header = false,
    })
    if route == "context" then
      widget:attach({ bufnr = b, attachment = "lent_display" })
    elseif mounted then
      widget:mount(0)
    end
    local text = "old " .. kind
    if kind == "log" then
      widget:append(text .. "\n")
    else
      widget:render({ { id = "a", cells = { label = text }, label = text } })
    end
    vim.b.original = true
    if route == "delete" then
      api.nvim_buf_delete(b, { force = true })
      api.nvim_set_current_line("HOST")
    elseif route == "rename" then
      vim.cmd("file renamed-display")
    else
      vim.cmd((route == "context" and "edit" or route) .. " " .. vim.fn.fnameescape(path))
      assert(line(b) == "MIT License")
      api.nvim_win_set_cursor(0, { 3, 0 })
    end
    assert(api.nvim_get_current_buf() == b and (vim.b.original == true) == (route == "rename"))
    local ns = api.nvim_create_namespace("")
    local mark = api.nvim_buf_set_extmark(b, ns, 0, 0, {})
    local function snapshot()
      return {
        api.nvim_buf_get_lines(b, 0, -1, false),
        api.nvim_buf_get_changedtick(b),
        api.nvim_buf_get_extmark_by_id(b, ns, mark, {}),
        api.nvim_win_get_cursor(0),
        vim.bo.modified,
        vim.bo.modifiable,
        vim.bo.filetype,
        vim.bo.undolevels,
      }
    end
    local before = snapshot()
    if route == "context" then
      local ok, err = pcall(widget.mount, widget, 0)
      expect_rejection(ok, err, "incompatible")
    end
    assert(vim.wait(1000, function()
      return not (widget.flush_pending or widget.paint_pending or widget.cursor_pending)
    end, 1))
    if route == "rename" then
      assert(line(b):find(text, 1, true), "renamed display lost its first paint")
      widget:destroy()
    else
      assert(vim.deep_equal(before, snapshot()), route .. " received " .. line(b))
      assert(not ui.buf.record(b))
      local grant = ui.buf.attach(b, "lent_display", { ns = ns })
      widget:destroy()
      assert(ui.buf.record(b).writer_token == grant and vim.deep_equal(before, snapshot()))
      ui.buf.detach(b, grant)
    end
    vim.cmd("bwipeout!")
  end
end

function M.raw_matrix()
  for _, first in ipairs({ "log", "table", "tree" }) do
    for _, second in ipairs({ "log", "table", "tree" }) do
      for _, same in ipairs({ false, true }) do
        for _, order in ipairs({ "A", "B" }) do
          for _, route in ipairs({ "direct", "idle", "blocked", "failed", "rebind" }) do
            M.raw_takeover(first, second, same, order, route)
          end
          if first == second then
            M.raw_takeover(first, second, same, order, "prebuilt")
            M.raw_takeover(first, second, same, order, "lent")
          end
        end
      end
    end
  end
end

-- Record every transition, including writes overwritten before the final frame.
function M.probe()
  local probe = { writes = {}, requests = {} }
  function probe.request(id, ctx, done)
    local item = { id = id, ctx = ctx, calls = 0 }
    function item.reply(...)
      item.calls = item.calls + 1
      return done(...)
    end
    table.insert(probe.requests, item)
  end
  function probe.capture(work)
    local lines, text = api.nvim_buf_set_lines, api.nvim_buf_set_text
    local function track(fn)
      return function(b, first, ...)
        table.insert(
          probe.writes,
          { buffer = b, row = first, writer = (ui.buf.record(b) or {}).writer_token }
        )
        return fn(b, first, ...)
      end
    end
    api.nvim_buf_set_lines, api.nvim_buf_set_text = track(lines), track(text)
    local ok, err = xpcall(work, debug.traceback)
    api.nvim_buf_set_lines, api.nvim_buf_set_text = lines, text
    assert(ok, err)
  end
  function probe.snapshot(b)
    local record = ui.buf.record(b) or {}
    return {
      writer = record.writer_token,
      attachment = record.mode,
      windows = api.nvim_list_wins(),
      buffers = api.nvim_list_bufs(),
      autocmds = #api.nvim_get_autocmds({}),
      mappings = api.nvim_buf_get_keymap(b, "n"),
    }
  end
  return probe
end

return M
