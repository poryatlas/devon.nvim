return function(ui, report, checked, pass, case)
  local api = vim.api
  local source = ui.tree.new()
  source:render({ { id = "a", label = "Route A" } })
  local layout = ui.layout.new({
    orientation = "horizontal",
    height = 9,
    panes = { { name = "list", widget = source }, { name = "detail" } },
  })
  assert(layout:open())
  local pane = layout:pane("detail")
  local win = layout:winid("list")
  local original = api.nvim_win_get_buf(win)
  local moves = 0
  local function top()
    return api.nvim_win_call(pane:winid(), vim.fn.winsaveview).topline
  end
  local function done()
    report("step")
  end
  local function key(b, lhs, work)
    vim.keymap.set("n", lhs, checked(work), { buffer = b })
  end
  assert(ui.has("preview.follow"))
  local observe = source:selection_source()
  local follow = ui.preview.follow
  local data = vim.tbl_map(tostring, vim.fn.range(1, 100))
  local controller = follow(observe, pane, function()
    return { lines = data }
  end)
  assert(vim.wait(1000, function()
    return api.nvim_buf_line_count(pane:bufnr()) == 100
  end))
  key(original, "L", function()
    assert(api.nvim_get_current_win() == win and (not case.burst or top() > 1))
    assert(layout:focus("detail"))
    done()
  end)
  key(pane:bufnr(), "H", function()
    assert(layout:focus("list"))
    done()
  end)
  key(original, "Q", function()
    controller:destroy()
    assert(vim.fn.maparg("<C-d>", "n") == "" and vim.fn.maparg("<C-u>", "n") == "")
    local reply
    local passive = follow(observe, pane, function(_, _, finish)
      reply = finish
    end, { scroll_keys = false })
    assert(reply and vim.fn.maparg("<C-d>", "n") == "" and vim.fn.maparg("<C-u>", "n") == "")
    passive:destroy()
    local tick = api.nvim_buf_get_changedtick(pane:bufnr())
    reply({ lines = { "late" } })
    assert(api.nvim_buf_get_changedtick(pane:bufnr()) == tick)
    layout:destroy()
    done()
    pass()
  end)
  api.nvim_create_autocmd("SafeState", {
    callback = checked(function()
      if moves < 2 and ((moves == 0 and top() > 1) or (moves == 1 and top() == 1)) then
        assert(api.nvim_get_current_win() == win)
        moves = moves + 1
        done()
      end
    end),
  })
  report("ready")
end
