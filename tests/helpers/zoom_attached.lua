return function(ui)
  for _, mode in ipairs({ "float", "split" }) do
    local function resize(cols, rows, orientation)
      ui.resize(cols, rows)
      ui.eventually(
        "zoom " .. mode .. " " .. orientation,
        [[
        local w,h,o=...
        local l=zoomTest
        local actual={vim.o.columns,vim.o.lines,l:orientation()}
        return {vim.deep_equal({w,h,o},actual),actual}
      ]],
        cols,
        rows,
        orientation
      )
    end
    ui.resize(120, 40)
    ui.eventually("zoom initial size", "return {vim.o.columns==120 and vim.o.lines==40}")
    ui.exec(
      [[
      local api=vim.api
      zoomTest=dofile("tests/helpers/zoom.lua").new(...)
      local l=zoomTest
      assert(l:open() and l:orientation()=="horizontal")
      local function pos(key) return api.nvim_win_get_position(l:winid(key)) end
      assert(pos("routes")[2]<pos("detail")[2] and pos("detail")[2]==pos("log")[2] and pos("detail")[1]<pos("log")[1])
      assert(l:toggle_zoom("detail") and l:toggle_zoom("log"))
      assert(l:winid("log")==api.nvim_get_current_win() and not l:winid("routes"))
      vim.cmd.tabnew()
      zoomHost=api.nvim_get_current_win()
    ]],
      mode
    )
    resize(70, 55, "single")
    ui.exec([[
      local api=vim.api
      assert(zoomHost==api.nvim_get_current_win())
      assert(zoomTest:toggle_zoom())
      assert(zoomHost==api.nvim_get_current_win())
      vim.cmd.tabclose()
    ]])
    ui.eventually("portrait on owning tab", [[return {zoomTest:orientation()=="vertical"}]])
    ui.exec([[
      local api=vim.api
      local function row(key) return api.nvim_win_get_position(zoomTest:winid(key))[1] end
      assert(row("routes")<row("detail") and row("detail")<row("log"))
      assert(zoomTest:focus("routes"))
      api.nvim_exec_autocmds("WinResized",{})
    ]])
    resize(40, 12, "single")
    ui.exec([[assert(zoomTest:toggle_zoom("detail"))]])
    resize(120, 40, "single")
    ui.exec([[
      local l=zoomTest
      assert(l:toggle_zoom() and l:orientation()=="horizontal")
      assert(vim.api.nvim_get_current_win()==l:winid("routes"))
    ]])
    resize(220, 65, "horizontal")
    resize(320, 80, "horizontal")
    resize(80, 24, "vertical")
    resize(60, 20, ui.exec("return vim.o.cmdheight") == 0 and "vertical" or "single")
    resize(120, 40, "horizontal")
    ui.exec([[
      local l=zoomTest
      assert(vim.api.nvim_get_current_win()==l:winid("routes"))
      l:destroy()
      zoomTest,zoomHost=nil,nil
    ]])
  end
end
