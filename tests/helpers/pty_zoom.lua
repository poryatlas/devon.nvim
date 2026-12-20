return function(ui, report, checked, pass, case)
  local api = vim.api
  local form = dofile("tests/helpers/zoom.lua").new(case.mode)
  local sequence = { "routes", "detail", "log", "routes" }
  local n = 1
  local function key(lhs, target, action)
    for _, name in ipairs({ "routes", "detail", "log" }) do
      vim.keymap.set(
        "n",
        lhs,
        checked(function()
          assert(action())
          local focus = target or sequence[n]
          assert(api.nvim_get_current_win() == form:winid(focus), focus)
          report("step")
          if n == 4 then
            form:destroy()
            pass()
          end
        end),
        { buffer = form:pane(name):bufnr() }
      )
    end
  end
  assert(form:open() and form:orientation() == "horizontal")
  key("Z", nil, function()
    return form:toggle_zoom()
  end)
  key("L", "log", function()
    return form:toggle_zoom("log")
  end)
  key("C", nil, function()
    n = n + 1
    return form:cycle_pane()
  end)
  api.nvim_create_autocmd("VimResized", {
    callback = vim.schedule_wrap(checked(function()
      if vim.o.columns == 40 then
        assert(form:orientation() == "single")
        report("step")
      end
    end)),
  })
  report("ready")
end
