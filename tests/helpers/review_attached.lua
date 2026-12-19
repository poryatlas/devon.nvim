return function(attached, ui2)
  local grid
  attached.run(function(ui)
    ui.exec(
      [[
      if ... then
        require("vim._core.ui2").enable({})
        vim.o.cmdheight=0
      end
      review=dofile("tests/helpers/review.lua")
      api=vim.api
    ]],
      ui2
    )
    local function screen(...)
      local before = ui.flushes()
      ui.rpc("nvim_command", "redraw!")
      ui.await("review grid", function()
        return ui.flushes() > before
      end)
      for _, value in ipairs({ ... }) do
        assert(grid:find(value, 1, true), "invisible: " .. value .. "\n" .. grid)
      end
    end
    local function finish(keys, version)
      ui.input(keys)
      ui.eventually("review completion", [[return {s.done~=nil,s.events}]])
      ui.exec(
        [[
        review.check(s,(...) or nil)
        assert(api.nvim_get_current_win()==s.owner)
      ]],
        version or false
      )
    end
    ui.exec([[
      s=review.start()
      assert(api.nvim_win_get_height(s.h.detail:winid())==10 and s.h.winid==api.nvim_get_current_win())
    ]])
    screen("Route A", "initial line 001", "initial line 010", "[Cancel]")
    assert(not grid:find("initial line 011", 1, true))
    finish("<CR>")
    ui.exec([[s=review.start()]])
    ui.input(("<C-d>"):rep(21))
    ui.eventually("last page", [[return {vim.fn.getwininfo(s.h.detail:winid())[1].botline==100}]])
    screen("Route A", "initial line 100", "[Cancel]")
    ui.input(("<C-u>"):rep(21))
    ui.eventually("first page", [[return {vim.fn.getwininfo(s.h.detail:winid())[1].topline==1}]])
    screen("Route A", "initial line 001")
    finish("l<CR>", "initial")
    ui.exec([[s=review.start()]])
    ui.input("l")
    ui.eventually("active confirmation", [[return {s.h.choice=="confirm"}]])
    ui.exec([[s.h:update({message="Revised"})]])
    screen("Revised", "Route A", "[Cancel]")
    finish("<CR>")
    ui.exec([[s=review.start()]])
    ui.input("l")
    ui.eventually("selected before fold", [[return {s.h.choice=="confirm"}]])
    ui.exec([[
      api.nvim_win_call(s.h.detail:winid(), function()
        vim.wo.foldmethod, vim.wo.foldenable = "manual", true
        vim.wo.foldtext = '"HIDDEN"'
        vim.cmd("1,$fold")
      end)
    ]])
    ui.eventually("fold blocks approval", [[return {not s.h.armed and s.h.choice=="cancel"}]])
    screen("Route A", "[Cancel]", "Refresh required")
    finish("l<CR>")
    ui.exec([[s=review.start()]])
    ui.input("l")
    ui.eventually("selected before obstruction", [[return {s.h.choice=="confirm"}]])
    ui.exec([[
      local cfg=api.nvim_win_get_config(s.h.detail:winid())
      local b=api.nvim_create_buf(false,true)
      vim.bo[b].bufhidden="wipe"
      api.nvim_buf_set_lines(b,0,-1,false,{"HOST OVERLAY"})
      cover=api.nvim_open_win(b,false,{relative="editor", row=cfg.row, col=cfg.col,
        width=cfg.width+2, height=cfg.height+1, border="none", focusable=false, zindex=200})
    ]])
    ui.eventually(
      "obstruction revoked consent",
      [[return {not s.h.armed and s.h.choice=="cancel"}]]
    )
    screen("HOST OVERLAY")
    assert(not grid:find("initial line 003", 1, true))
    ui.exec([[api.nvim_win_close(cover,true)]])
    screen("Route A", "[Cancel]", "Refresh required")
    finish("l<CR>")
    ui.exec([[s=review.start({arm_delay_ms=200})]])
    ui.eventually("armed before shrink", [[return {s.h.armed}]])
    ui.input("l")
    ui.eventually("select before shrink", [[return {s.h.choice=="confirm"}]])
    ui.resize(14, 5)
    ui.eventually(
      "insufficient review area",
      [[return {vim.o.columns==14 and vim.o.lines==5 and not s.h.armed}]]
    )
    ui.exec([[restoring=vim.uv.hrtime()]])
    ui.resize(120, 40)
    ui.eventually(
      "review restored",
      [[return {s.h.armed and s.h.choice=="cancel" and s.h.winid==api.nvim_get_current_win()}]]
    )
    ui.exec([[assert(vim.uv.hrtime()-restoring >= 199e6,"resize reused an old arming deadline")]])
    screen("Route A", "initial line 001", "[Cancel]")
    finish("<CR>")
    ui.exec([[
      s=review.start()
      token=s.h:mark_stale("Target changed")
    ]])
    screen("Target changed", "[Cancel]")
    ui.exec([[s.h:update({preview=review.spec("current"),enabled=true},token)]])
    screen("Route A", "current line 001", "[Cancel]")
    finish("l<CR>", "current")
    for _, when in ipairs({ "before", "visible", "settling" }) do
      ui.exec(
        [[
        file=api.nvim_create_buf(true,false)
        api.nvim_buf_set_lines(file,0,-1,true,{"bound version"})
        spec={bufnr=file,review=review.spec("file").review}
        local buffers,wins=api.nvim_list_bufs(),api.nvim_list_wins()
        assert(not pcall(review.start,{preview=spec}))
        assert(vim.deep_equal(buffers,api.nvim_list_bufs()) and vim.deep_equal(wins,api.nvim_list_wins()))
        spec.changedtick=api.nvim_buf_get_changedtick(file)
        function edit() api.nvim_buf_set_lines(file,0,-1,true,{"stale version"}) end
        if ...=="before" then
          s=review.start()
          local token=s.h:mark_stale()
          require("devon").testing.run_fast_event(function()
            vim.schedule(edit)
            s.h:update({preview=spec,enabled=true},token)
          end)
        else
          s=review.start({preview=spec})
        end
      ]],
        when
      )
      if when ~= "before" then
        screen("Route A", "bound version", "[Cancel]")
        ui.input("l")
        ui.eventually("borrowed approval", [[return {s.h.choice=="confirm"}]])
        if when == "settling" then
          ui.exec([[api.nvim_create_autocmd("WinClosed",{once=true,callback=edit})]])
        else
          ui.exec([[edit()]])
        end
      end
      if when ~= "settling" then
        ui.eventually("file drift disabled", [[return {not s.h.armed and s.h.choice=="cancel"}]])
        screen("Route A", "[Cancel]")
        assert(grid:lower():find("refresh", 1, true) or grid:lower():find("changed", 1, true), grid)
      end
      finish("l<CR>")
      ui.exec([[
        assert(api.nvim_buf_is_loaded(file) and vim.bo[file].modifiable)
        assert(api.nvim_buf_get_lines(file,0,1,true)[1]=="stale version")
        api.nvim_buf_delete(file,{force=true})
      ]])
    end
  end, {
    on_frame = function(lines)
      grid = table.concat(lines, "\n")
    end,
  })
end
