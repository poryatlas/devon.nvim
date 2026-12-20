return function(ui, report, checked, pass)
  local api, fn = vim.api, vim.fn
  local new = ui.log.new
  local log = new({ max_lines = 31, flush_ms = 0 })
  local b = log:bufnr()
  local function pane(name)
    return { name = name, widget = log, bufnr = b, attachment = "owned_display" }
  end
  local layout = ui.layout.new({ panes = { pane("review"), pane("tail") } })
  assert(layout:open() and layout:focus("review"))
  local a, c = layout:winid("review"), layout:winid("tail")
  local function view(win)
    return api.nvim_win_call(win, fn.winsaveview)
  end
  local function row(n)
    return api.nvim_buf_get_lines(b, n - 1, n, true)[1]
  end
  local function hint(win)
    local cfg = api.nvim_win_get_config(win)
    local parts = { vim.wo[win].winbar }
    for _, chunk in ipairs(cfg.footer or {}) do
      parts[#parts + 1] = chunk[1]
    end
    return table.concat(parts)
  end
  local chunks = {}
  for i = 1, 30 do
    chunks[i] = ("line %02d\n"):format(i)
  end
  log:append(chunks)
  assert(vim.wait(1000, function()
    return api.nvim_buf_line_count(b) == 30
  end, 1))
  assert(view(a).lnum == 30 and view(c).lnum == 30)
  local tick, offset
  local function bind(key, action)
    vim.keymap.set("n", key, checked(action), { buffer = b })
  end
  bind("P", function()
    if api.nvim_get_current_win() == a then
      tick = api.nvim_buf_get_changedtick(b)
      offset = view(a).lnum - view(a).topline
      assert(view(a).lnum == 8 and offset == 2 and view(c).lnum == 30, "keyboard review")
      log:pause()
      log:append("one\ntwo\n")
      assert(layout:focus("tail"))
      report("step")
    else
      assert(api.nvim_get_current_win() == c)
      log:pause()
      api.nvim_create_autocmd("InsertEnter", {
        once = true,
        callback = vim.schedule_wrap(checked(function()
          assert(fn.mode() == "i")
          log:append("three\n")
          report("step")
        end)),
      })
      ui.prompt(
        { title = "Filter" },
        checked(function(value)
          assert(
            value == "line 08" and row(8) == value and view(a).lnum == 8 and view(c).lnum == 30
          )
          assert(api.nvim_buf_get_changedtick(b) == tick and api.nvim_get_current_win() == c)
          report("step")
        end)
      )
    end
  end)
  bind("E", function()
    log:set_state("error", "offline")
    assert(row(1) == "offline")
    log:set_state("ready")
    assert(row(1) == "line 01" and row(30) == "line 30")
    log:set_state("error", "offline")
    report("step")
  end)
  bind("R", function()
    assert(vim.deep_equal(log:resume(), { unread = 3, truncated = false }))
    assert(row(1) == "offline")
    report("step")
  end)
  bind("V", function()
    log:set_state("ready")
    assert(row(6) == "line 08" and row(31) == "three")
    assert(view(a).lnum == 6 and view(a).lnum - view(a).topline == offset and view(c).lnum == 31)
    assert(layout:focus("review"))
    report("step")
  end)
  bind("Q", function()
    assert(vim.deep_equal(log:resume(), { unread = 0, truncated = false }))
    for _, win in ipairs({ a, c }) do
      assert(hint(win):find("3 unread", 1, true), hint(win))
    end
    layout:destroy()
    log:destroy()
    report("step")
    pass()
  end)
  report("ready")
end
