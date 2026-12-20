local attached =
  dofile(vim.fs.dirname(vim.fn.fnamemodify(arg[0], ":p")) .. "/helpers/attached_ui.lua")

local review =
  dofile(vim.fs.dirname(vim.fn.fnamemodify(arg[0], ":p")) .. "/helpers/review_attached.lua")

local zoom =
  dofile(vim.fs.dirname(vim.fn.fnamemodify(arg[0], ":p")) .. "/helpers/zoom_attached.lua")

-- Exercise the shared transport without enabling ui2.
if arg[1] == "plain" then
  local ok, err = pcall(attached.run, function(ui)
    ui.eventually("intentional timeout", "return {false}")
  end, { timeout = 250 })
  assert(not ok and tostring(err):find("timed out waiting for intentional timeout", 1, true), err)
  attached.run(function(ui)
    -- A pane can have diagnostic data before the first SafeState event.
    ui.eventually(
      "initially unset readiness",
      [[
      probe_count = (probe_count or 0) + 1
      local ready = probe_count > 1 and true or nil
      return { ready, { probe_count } }
    ]]
    )
    assert(ui.exec("return probe_count") == 2, "an unset RPC flag is not a completed check")
    ui.input("idevon_plain_surface<Esc>")
    ui.wait_marker()
    local before = ui.flushes()
    ui.resize(81, 22)
    ui.eventually(
      "plain UI input and size",
      [[
      return {vim.api.nvim_get_current_line() == "devon_plain_surface" and vim.o.columns == 81 and vim.o.lines == 22}
    ]]
    )
    ui.await("resize flush", function()
      return ui.flushes() > before
    end)
    assert(not ui.exec('return package.loaded["vim._core.ui2"] ~= nil'))
  end, { marker = "devon_plain_surface" })
  dofile(vim.fs.dirname(vim.fn.fnamemodify(arg[0], ":p")) .. "/helpers/native_progress.lua").run(
    attached
  )
  review(attached, false)
  attached.run(zoom)
  print("PASS plain attached UI")
  return
end

local marker = "devon_ui2_surface"
local exec, input, eventually
local function check_layout(cols, rows, orientation)
  eventually(
    ("%dx%d %s layout"):format(cols, rows, orientation),
    [[
    local cols, rows, orientation = ...
    local api, f = vim.api, DevonUI2
    local primary, detail = f.layout:winid("primary"), f.layout:winid("detail")
    local state = { vim.o.columns, vim.o.lines, f.layout:orientation(),
                    primary or 0, detail or 0, api.nvim_get_current_win() }
    if state[1] ~= cols or state[2] ~= rows or state[3] ~= orientation then
      return { false, state }
    end
    assert(vim.o.cmdheight == 0 and api.nvim_get_current_win() == primary, vim.inspect(state))
    assert((detail == nil) == (orientation == "single"), vim.inspect(state))
    for _, id in ipairs({ primary, detail }) do
      local cfg = f.float(id)
      assert(cfg.width > 0 and cfg.height == rows - 2, vim.inspect(cfg))
      assert(vim.deep_equal(cfg.border, f.border), vim.inspect(cfg))
    end
    return { true }
  ]],
    cols,
    rows,
    orientation
  )
end

local function check_embedded_pane_loss()
  for _, route in ipairs({ "close", "hide", "redirect" }) do
    exec(
      [[
      local api, ui = vim.api, require("devon")
      local f = { host = api.nvim_get_current_win(), events = {}, route = ... }
      DevonUI2.embedded = f
      f.buf = api.nvim_create_buf(false, true)
      f.layout = ui.layout.new({ mode = "float", panes = { { name = "rows", bufnr = f.buf } } })
      assert(f.layout:open())
      f.pane = f.layout:pane("rows")
      f.win = f.pane:winid()
      f.widget = ui.table.new({ show_header = false, columns = { { id = "v", title = "Value" } } })
      f.pane:mount(f.widget)
      local function observe(name, value)
        f.events[#f.events + 1] = { name, tostring(value), api.nvim_get_current_win() == f.host,
                                   api.nvim_buf_is_valid(f.scratch) }
      end
      local prompt = ui.prompt({ pane = f.pane, default = "draft" }, function(v) observe("done", v) end)
      f.scratch = api.nvim_win_get_buf(f.win)
      for _, name in ipairs({ "cancel", "submit", "close" }) do
        prompt:on(name, function(v) observe(name, v) end)
      end
      api.nvim_create_autocmd("User", { pattern = "DevonTestLosePane", once = true, callback = function()
        if f.route == "close" then
          api.nvim_win_close(f.win, true)
        elseif f.route == "hide" then
          api.nvim_win_set_config(f.win, { hide = true })
        else
          f.successor = api.nvim_create_buf(false, true)
          api.nvim_buf_set_lines(f.successor, 0, -1, true, { "host successor" })
          vim.wo[f.win].winfixbuf = false
          api.nvim_win_set_buf(f.win, f.successor)
        end
        api.nvim_set_current_win(f.host)
        api.nvim_create_autocmd("SafeState", { once = true, callback = function() f.safe = true end })
      end })
    ]],
      route
    )
    eventually("embedded Insert mode", [[return { vim.api.nvim_get_mode().mode == "i" }]])
    exec([[vim.api.nvim_exec_autocmds("User", { pattern = "DevonTestLosePane" })]])
    eventually(
      "embedded pane " .. route,
      [[
      local api, f = vim.api, DevonUI2.embedded
      return { f.safe and #f.events >= 3, { f.safe, f.events, api.nvim_buf_is_valid(f.scratch) } }
    ]]
    )
    exec([[
      local api, f = vim.api, DevonUI2.embedded
      local expected = { { "cancel", "nil", true, false }, { "close", "nil", true, false },
                         { "done", "nil", true, false } }
      assert(vim.deep_equal(f.events, expected), vim.inspect(f.events))
      assert(api.nvim_get_current_win() == f.host)
      if f.successor then
        assert(api.nvim_win_get_buf(f.win) == f.successor)
        assert(api.nvim_buf_get_lines(f.successor, 0, -1, true)[1] == "host successor")
      else
        if f.route == "hide" then
          assert(api.nvim_win_get_config(f.win).hide and api.nvim_win_get_buf(f.win) == f.buf)
          api.nvim_win_set_config(f.win, { hide = false })
          f.layout:close()
        end
        assert(f.layout:open())
        assert(api.nvim_win_get_buf(f.pane:winid()) == f.buf)
        f.widget:render({ { id = "row", cells = { v = "restored" } } })
      end
    ]])
    if route ~= "redirect" then
      eventually(
        "reopened original widget",
        [[
        local f = DevonUI2.embedded
        return { f.widget:current_id(f.pane:winid()) == "row" }
      ]]
      )
    end
    exec([[
      local api, f = vim.api, DevonUI2.embedded
      f.layout:destroy()
      api.nvim_buf_delete(f.buf, { force = true })
      if f.successor then api.nvim_buf_delete(f.successor, { force = true }) end
      DevonUI2.embedded = nil
    ]])
  end
end

local function check_embedded_native_close()
  for _, suppressed in ipairs({ false, true }) do
    local routes = { "restore", "quick_cancel", "redirect", "background", "hidden_origin" }
    if not suppressed then
      routes[#routes + 1] = "cancel_during_close"
    end
    for _, route in ipairs(routes) do
      exec(
        [[
        local api, devon = vim.api, require("devon")
        local route, suppressed = ...
        local f = { host = api.nvim_get_current_win(), events = {}, closed = 0 }
        DevonUI2.native_close = f
        f.layout = devon.layout.new({
          mode = "float", panes = { { name = "input" } },
          on_close = function()
            if route == "cancel_during_close" then f.prompt:cancel() end
          end,
        })
        assert(f.layout:open())
        local pane = f.layout:pane("input")
        f.win = pane:winid()
        f.chosen = api.nvim_open_win(api.nvim_win_get_buf(f.host), false, { win = f.host, split = "right" })
        f.origin = api.nvim_open_win(api.nvim_create_buf(false, true), true, {
          relative = "editor", row = 1, col = 1, width = 18, height = 3, border = "none",
        })
        f.expected = route == "redirect" and f.chosen
          or (route == "background" or route == "hidden_origin" or route == "cancel_during_close")
            and f.host or f.origin
        local function observe(name)
          return function(...)
            f.events[#f.events + 1] = { name, select("#", ...), tostring((...)),
              api.nvim_get_current_win(), api.nvim_buf_is_valid(f.scratch) }
          end
        end
        f.prompt = devon.prompt({ pane = pane, owner_win = f.host }, observe("done"))
        f.scratch = api.nvim_win_get_buf(f.win)
        for _, name in ipairs({ "cancel", "close", "submit" }) do
          f.prompt:on(name, observe(name))
        end
        local observe_close = api.nvim_create_autocmd("WinClosed", {
          pattern = tostring(f.win), once = true, callback = function() f.closed = f.closed + 1 end,
        })
        function f.close()
          api.nvim_set_current_win(f.host)
          if route ~= "background" then
            api.nvim_set_current_win(f.win)
            assert(api.nvim_get_current_win() == f.win and vim.fn.win_getid(vim.fn.winnr("#")) == f.host)
          end
          if route == "hidden_origin" then
            api.nvim_win_set_config(f.origin, { hide = true })
          end
          if suppressed then
            api.nvim_create_autocmd("User", {
              pattern = "DevonTestNativeClose", once = true, callback = function()
                api.nvim_win_close(f.win, true)
                assert(api.nvim_get_current_win() == f.host, "expected the native alternate")
                if route == "redirect" then api.nvim_set_current_win(f.chosen) end
              end,
            })
            api.nvim_exec_autocmds("User", { pattern = "DevonTestNativeClose" })
          else
            if route == "redirect" then
              api.nvim_create_autocmd("WinEnter", { once = true, callback = function()
                assert(api.nvim_get_current_win() == f.host, "expected the native alternate")
                api.nvim_set_current_win(f.chosen)
              end })
            elseif route == "cancel_during_close" then
              api.nvim_create_autocmd("WinClosed", {
                pattern = tostring(f.win), once = true, callback = function()
                  assert(api.nvim_get_current_win() == f.win)
                  api.nvim_set_current_win(f.host)
                end,
              })
            end
            api.nvim_win_close(f.win, true)
            assert(api.nvim_get_current_win() == (route == "redirect" and f.chosen or f.host))
          end
          assert(f.closed == (suppressed and 0 or 1), "unexpected WinClosed delivery")
          if suppressed then api.nvim_del_autocmd(observe_close) end
          if route == "quick_cancel" then f.prompt:cancel() end
        end
      ]],
        route,
        suppressed
      )
      eventually(
        "native-close prompt in Insert mode",
        [[return { vim.api.nvim_get_mode().mode == "i" }]]
      )
      exec([[DevonUI2.native_close.close()]])
      eventually(
        ("embedded native close (%s, suppressed=%s)"):format(route, tostring(suppressed)),
        [[
        local f = DevonUI2.native_close
        return { #f.events >= 3, f.events }
      ]]
      )
      exec([[
        local api, f = vim.api, DevonUI2.native_close
        local target = f.expected
        f.prompt:cancel()
        f.layout:destroy()
        local expected = { { "cancel", 0, "nil", target, false }, { "close", 1, "nil", target, false },
                           { "done", 1, "nil", target, false } }
        assert(vim.deep_equal(f.events, expected), vim.inspect({ observed = f.events, expected = expected }))
        assert(api.nvim_get_current_win() == target and not api.nvim_win_get_config(target).hide)
        api.nvim_set_current_win(f.host)
        local origin_buf = api.nvim_win_get_buf(f.origin)
        api.nvim_win_close(f.origin, true)
        api.nvim_buf_delete(origin_buf, { force = true })
        api.nvim_win_close(f.chosen, true)
        DevonUI2.native_close = nil
      ]])
    end
  end
end

local function check_passive_rows(attachment)
  for _, variant in ipairs({
    { kind = "table" },
    { kind = "tree" },
    { kind = "tree", hide_in_formatter = true },
  }) do
    local label = attachment
      .. " "
      .. variant.kind
      .. (variant.hide_in_formatter and " with hiding formatter" or "")
    exec(
      [[
      local api, devon = vim.api, require("devon")
      local kind, attachment, hide_in_formatter = ...
      local f = { host = api.nvim_get_current_win(), buf = api.nvim_create_buf(false, true) }
      f.hide_in_formatter = hide_in_formatter
      local target
      if attachment == "pane" then
        f.layout = devon.layout.new({
          mode = "float", width = 35, height = 4, panes = { { name = "rows", bufnr = f.buf } },
        })
        assert(f.layout:open())
        target = f.layout:pane("rows")
        f.win = assert(target:winid())
        api.nvim_set_current_win(f.host)
      else
        f.win = api.nvim_open_win(f.buf, false, {
          relative = "editor", row = 1, col = 1, width = 35, height = 4, border = "none",
        })
        target = f.win
      end
      f.widget = devon[kind].new({
        bufnr = f.buf, attachment = "lent_display", show_header = false,
        columns = { { id = "text", title = "Text" } },
        format_node = hide_in_formatter and function(node)
          if f.hide_on_format then
            f.hide_on_format = false
            api.nvim_win_set_config(f.win, { hide = true })
          end
          return node.label
        end or nil,
      })
      function f.render(id)
        f.widget:render({ { id = id, label = id, cells = { text = id } } })
      end
      f.widget:mount(target)
      f.render("original")
      DevonUI2.rows = f
    ]],
      variant.kind,
      attachment,
      variant.hide_in_formatter
    )
    eventually(
      label .. " original projection",
      [[
      local f = DevonUI2.rows
      local current = f.widget:current_id(f.win)
      return { current == "original", current }
    ]]
    )
    exec([[
      local api, f = vim.api, DevonUI2.rows
      f.initial_tick = api.nvim_buf_get_changedtick(f.buf)
      f.initial_lines = api.nvim_buf_get_lines(f.buf, 0, -1, true)
      if f.hide_in_formatter then
        f.hide_on_format = true
      else
        api.nvim_win_set_config(f.win, { hide = true })
      end
      f.render("newest")
    ]])
    eventually(
      label .. " hidden delivery",
      [[
      local api, f = vim.api, DevonUI2.rows
      if f.widget.paint_pending then return { false } end
      assert(api.nvim_win_get_config(f.win).hide, "fixture must hide the mounted float")
      assert(api.nvim_buf_get_changedtick(f.buf) == f.initial_tick, "hidden data must not paint")
      assert(vim.deep_equal(api.nvim_buf_get_lines(f.buf, 0, -1, true), f.initial_lines),
             "the previous projection must remain in the buffer")
      assert(api.nvim_get_current_win() == f.host, "hidden delivery moved focus")
      assert(f.widget:get("newest").id == "newest", "hidden data must be accepted")
      return { true }
    ]]
    )
    exec([[
      local api, f = vim.api, DevonUI2.rows
      local before = api.nvim_win_get_config(f.win)
      api.nvim_win_set_config(f.win, { hide = false })
      local after = api.nvim_win_get_config(f.win)
      assert(not after.hide and before.width == after.width and before.height == after.height)
      api.nvim_create_autocmd("SafeState", { once = true, callback = function()
        vim.schedule(function()
          f.revealed = { line = api.nvim_buf_get_lines(f.buf, 0, 1, true)[1],
                         current = f.widget:current_id(f.win), focus = api.nvim_get_current_win() }
        end)
      end })
      vim.cmd.redraw()
    ]])
    eventually(
      label .. " passive background reveal at SafeState",
      [[
      local f = DevonUI2.rows
      if not f.revealed then return { false } end
      assert(f.revealed.line:find("newest", 1, true) and f.revealed.current == f.widget:get("newest").id,
             vim.inspect(f.revealed))
      assert(f.revealed.focus == f.host, "revealing the float moved focus")
      return { true }
    ]]
    )
    exec([[
      local api, f = vim.api, DevonUI2.rows
      f.revealed_tick = api.nvim_buf_get_changedtick(f.buf)
      api.nvim_win_set_config(f.win, { hide = false })
      vim.cmd.redraw()
      if not f.layout then
        api.nvim_set_current_win(f.win)
        api.nvim_set_current_win(f.host)
      end
      api.nvim_create_autocmd("SafeState", { once = true, callback = function()
        vim.schedule(function() f.checked = true end)
      end })
    ]])
    eventually(
      label .. " undisturbed redraw and focus",
      [[
      local api, f = vim.api, DevonUI2.rows
      assert(api.nvim_buf_get_changedtick(f.buf) == f.revealed_tick, "redraw or focus wrote text")
      assert(api.nvim_get_current_win() == f.host, "redraw moved focus")
      return { f.checked == true and not f.widget.paint_pending, f.checked }
    ]]
    )
    if attachment == "pane" then
      exec([[
        local api, f = vim.api, DevonUI2.rows
        api.nvim_win_set_config(f.win, { hide = true })
        f.render("outdated writer output")
      ]])
      eventually(
        "hidden pane drain before writer replacement",
        [[
        local f = DevonUI2.rows
        return { not f.widget.paint_pending and f.widget.effective_width == nil }
      ]]
      )
      exec([[
        local api, buf, f = vim.api, require("devon.buf"), DevonUI2.rows
        local record = buf.record(f.buf)
        buf.detach(f.buf, record.writer_token)
        f.successor = buf.attach(f.buf, "lent_display", { ns = record.text_writer })
        api.nvim_buf_set_lines(f.buf, 0, -1, true, { "successor text" })
        f.successor_tick = api.nvim_buf_get_changedtick(f.buf)
        api.nvim_win_set_config(f.win, { hide = false })
        api.nvim_create_autocmd("SafeState", { once = true, callback = function()
          vim.schedule(function() f.replaced = true end)
        end })
        vim.cmd.redraw()
      ]])
      eventually(
        label .. " reveal after writer replacement",
        [[
        local api, buf, f = vim.api, require("devon.buf"), DevonUI2.rows
        assert(api.nvim_get_current_win() == f.host, "writer replacement moved focus")
        assert(api.nvim_buf_get_changedtick(f.buf) == f.successor_tick, "old widget wrote after reveal")
        assert(rawequal(f.successor, buf.record(f.buf).writer_token), "successor keeps its exact grant")
        return { f.replaced and not f.widget.paint_pending and f.widget:current_id(f.win) == nil }
      ]]
      )
    end
    exec([[
      local api, f = vim.api, DevonUI2.rows
      if f.layout then
        f.layout:destroy()
        local buf = require("devon.buf")
        assert(rawequal(f.successor, buf.record(f.buf).writer_token), "old teardown preserves the grant")
        buf.detach(f.buf, f.successor)
      else
        f.widget:destroy()
        api.nvim_win_close(f.win, true)
      end
      api.nvim_buf_delete(f.buf, { force = true })
      DevonUI2.rows = nil
    ]])
  end
end

local function check_command_rows(ui)
  for _, margin in ipairs({ 0, 4 }) do
    ui.resize(80, 22)
    eventually("initial command geometry", "return {vim.o.columns==80 and vim.o.lines==22}")
    exec(
      [[
      local f=DevonUI2
      local margin=...
      f.layout=f.devon.layout.new({
        mode="float", hysteresis=margin==0 and 0 or nil, panes={{name="a"},{name="b"}},
      })
      assert(f.layout:open() and f.layout:orientation()=="vertical")
      f.primary,f.detail=f.layout:winid("a"),f.layout:winid("b")
      f.orientations={}
      f.layout:on("orientation",function(o) table.insert(f.orientations,o) end)
    ]],
      margin
    )
    input(":" .. string.rep("x", 178))
    eventually(
      "three-line command",
      [[
      local f=DevonUI2
      local id=f.ui2.wins.cmd
      local height=vim.api.nvim_win_is_valid(id) and vim.api.nvim_win_get_height(id)
      return {height==3 and #vim.fn.getcmdline()==178,{height,vim.o.cmdheight,#vim.fn.getcmdline()}}
    ]]
    )
    ui.resize(81, 22)
    local overlay = exec("return vim.fn.has('nvim-0.13')==1")
    local function check(width, height, reserved, orientation)
      eventually(
        "command layout " .. orientation,
        [[
        local w,h,ch,orientation=...
        local f=DevonUI2
        local actual={vim.o.columns,vim.o.lines,vim.o.cmdheight,f.layout:orientation()}
        return {vim.deep_equal({w,h,ch,orientation},actual),actual}
      ]],
        width,
        height,
        reserved,
        orientation
      )
    end
    check(81, 22, overlay and 0 or 3, overlay and "vertical" or "single")
    input("<Esc>")
    eventually(
      "leave long command",
      "return {vim.api.nvim_get_mode().mode=='n' and vim.o.cmdheight==0}"
    )
    check(81, 22, 0, (overlay or margin == 0) and "vertical" or "single")
    ui.resize(81, 24)
    check(81, 24, 0, "vertical")
    exec(
      [[
      local f=DevonUI2
      assert(f.primary==f.layout:winid("a") and vim.api.nvim_get_current_win()==f.primary)
      if ... then
        assert(f.detail==f.layout:winid("b") and #f.orientations==0,"overlay changed the layout")
      else
        assert(vim.deep_equal(f.orientations,{"single","vertical"}),vim.inspect(f.orientations))
      end
      f.layout:destroy()
    ]],
      overlay
    )
  end
end

local function run(ui)
  exec, input, eventually = ui.exec, ui.input, ui.eventually
  exec([[
    local api = vim.api
    assert(#api.nvim_list_uis() >= 1, "expected a real RPC UI")
    vim.o.laststatus, vim.o.showtabline, vim.o.showmode, vim.o.ruler = 0, 0, false, false
    local ui2 = require("vim._core.ui2")
    ui2.enable({})
    vim.o.cmdheight = 0
    assert(vim.o.cmdheight == 0, "failed to enable cmdheight=0")
    DevonUI2 = { ui2 = ui2, host = api.nvim_get_current_win(), tab = api.nvim_get_current_tabpage() }
  ]])

  input(":echo '" .. marker .. "'")
  eventually(
    "visible ui2 command line",
    [[
    local marker = ...
    local api, ui2 = vim.api, DevonUI2.ui2
    local win = ui2.wins.cmd
    local live = api.nvim_win_is_valid(win) and not api.nvim_win_get_config(win).hide
    local text = live and table.concat(api.nvim_buf_get_lines(ui2.bufs.cmd, 0, -1, false), "\n") or ""
    return { vim.fn.getcmdline() == "echo '" .. marker .. "'" and text:find(marker, 1, true) ~= nil,
             { win = win, visible = live, text = text, mode = api.nvim_get_mode().mode } }
  ]],
    marker
  )
  ui.wait_marker()
  input("<Esc>")
  eventually(
    "ui2 command line hidden",
    [[
    local api, f = vim.api, DevonUI2
    local cfg = api.nvim_win_get_config(f.ui2.wins.cmd)
    local mode = api.nvim_get_mode().mode
    return { mode == "n" and cfg.hide == true and vim.o.cmdheight == 0, { mode, cfg.hide, vim.o.cmdheight } }
  ]]
  )

  exec([[
    local api, f = vim.api, DevonUI2
    f.devon = require("devon")
    f.border = { "+", "-", "+", "|", "+", "-", "+", "|" }
    function f.float(win, lower)
      local cfg = api.nvim_win_get_config(win)
      assert(cfg.zindex and cfg.zindex > (lower or 0) and cfg.zindex < 100, vim.inspect(cfg))
      return cfg
    end

    -- Compare actual native float geometry with and without a reserved command row.
    local popup = f.devon.popup({ width = 20, height = 100, border = f.border, enter = false })
    local id = assert(popup:open())
    assert(f.float(id).height == 38, "cmdheight=0 must use the released row")
    vim.o.cmdheight = 1
    popup:update({})
    assert(f.float(id).height == 37, "cmdheight=1 must reserve a row")
    vim.o.cmdheight = 0
    popup:update({})
    assert(f.float(id).height == 38, "returning to cmdheight=0 must reclaim the row")
    popup:destroy()

    f.layout = f.devon.layout.new({
      mode = "float", height = 100, border = f.border,
      panes = { { name = "primary", title = "Primary" }, { name = "detail", title = "Detail" } },
    })
    assert(f.layout:open() and f.layout:focus("primary"), "cannot open the two-pane layout")
    f.orientations = {}
    f.layout:on("orientation", function(next, previous)
      table.insert(f.orientations, { previous, next })
    end)
  ]])
  check_layout(120, 40, "horizontal")
  ui.resize(40, 12)
  check_layout(40, 12, "single")

  exec([[
    local api, f = vim.api, DevonUI2
    -- A full border fits on the editor grid but not inside this one-row split.
    local anchor = api.nvim_open_win(0, false, { win = f.host, split = "below", height = 1 })
    assert(api.nvim_win_get_height(anchor) == 1, "expected a real one-row anchor")
    local tiny = f.devon.popup({
      relative = "win", owner_win = anchor, width = 20, height = 100,
      border = f.border, title = "Rescued", enter = false,
    })
    local id = assert(tiny:open(), "borderless fit rescue failed")
    local cfg = f.float(id)
    assert(cfg.width == 20 and cfg.height == 1 and cfg.border == "none", vim.inspect(cfg))
    assert(vim.wo[id].winbar == "", "a one-row borderless float cannot have a winbar")
    tiny:destroy()
    api.nvim_win_close(anchor, true)
  ]])
  ui.resize(120, 40)
  check_layout(120, 40, "horizontal")

  exec([[
    local api, f = vim.api, DevonUI2
    assert(vim.deep_equal(f.orientations, { { "horizontal", "single" }, { "single", "horizontal" } }),
           vim.inspect(f.orientations))
    f.primary = f.layout:winid("primary")
    f.events = {}
    function f.record(event, value)
      table.insert(f.events, { event, value, api.nvim_get_current_win(), api.nvim_get_current_tabpage() })
    end
    local prompt = assert(f.devon.prompt, "devon.prompt is unavailable")
    f.prompt = prompt({ owner_win = f.primary, default = "ui2 ", esc_behavior = "normal" }, function(value)
      f.record("prompt done", value)
    end)
    f.prompt:on("submit", function(value) f.record("prompt submit", value) end)
    f.prompt:on("close", function(value) f.record("prompt close", value) end)
    f.prompt_win = api.nvim_get_current_win()
    f.prompt_z = f.float(f.prompt_win, f.float(f.primary).zindex).zindex
  ]])
  local prompt_mode = [[
    local mode = ...
    local api, f = vim.api, DevonUI2
    local state = { api.nvim_get_mode().mode, api.nvim_get_current_win(), vim.bo.filetype }
    return { f.prompt:is_open() and state[1] == mode and state[2] == f.prompt_win and state[3] == "devon_prompt", state }
  ]]
  eventually("focused prompt in Insert mode", prompt_mode, "i")
  input("<Esc>")
  eventually("prompt remains open in Normal mode", prompt_mode, "n")

  exec([[
    local api, f = vim.api, DevonUI2
    local confirm = assert(f.devon.confirm, "devon.confirm is unavailable")
    f.confirm = confirm({ title = "UI2 confirmation", owner_win = f.prompt_win }, function(value)
      f.record("confirm done", value)
    end)
    f.confirm:on("cancel", function() f.record("confirm cancel", false) end)
    f.confirm:on("close", function(value) f.record("confirm close", value) end)
    f.confirm_win = api.nvim_get_current_win()
    local zindex = f.float(f.confirm_win, f.prompt_z).zindex
    f.help = assert(f.devon.help({ { key = "x", desc = "Example action", fn = function() end } }, {
      owner_win = f.confirm_win,
    }), "cannot open nested help")
    local help_win = assert(f.help:winid())
    f.float(help_win, zindex)
    assert(api.nvim_get_current_win() == help_win, "help must receive focus")
  ]])
  input("q")
  eventually(
    "help restores confirm focus",
    [[
    local f = DevonUI2
    local win = vim.api.nvim_get_current_win()
    return { not f.help:is_open() and f.confirm:is_open() and win == f.confirm_win, win }
  ]]
  )
  input("<CR>")
  eventually(
    "Cancel-default confirm restores prompt focus",
    [[
    local f = DevonUI2
    local win = vim.api.nvim_get_current_win()
    return { not f.confirm:is_open() and f.prompt:is_open() and win == f.prompt_win,
             { win, f.events } }
  ]]
  )
  input("A")
  eventually("prompt resumes Insert mode", prompt_mode, "i")
  input("词<CR>")
  eventually(
    "prompt commit restores layout focus",
    [[
    local f = DevonUI2
    local win = vim.api.nvim_get_current_win()
    return { not f.prompt:is_open() and win == f.primary, { win, f.events } }
  ]]
  )
  exec([[
    local api, f = vim.api, DevonUI2
    local expected = {
      { "confirm cancel", false, f.prompt_win, f.tab },
      { "confirm close", false, f.prompt_win, f.tab },
      { "confirm done", false, f.prompt_win, f.tab },
      { "prompt submit", "ui2 词", f.primary, f.tab },
      { "prompt close", "ui2 词", f.primary, f.tab },
      { "prompt done", "ui2 词", f.primary, f.tab },
    }
    assert(vim.deep_equal(f.events, expected), vim.inspect(f.events))
    f.layout:close()
    assert(api.nvim_get_current_win() == f.host, "layout must restore editor focus")
    f.layout:destroy()
    assert(vim.v.errmsg == "", vim.v.errmsg)
  ]])
  check_command_rows(ui)
  ui.resize(120, 40)
  eventually("restore initial size", "return {vim.o.columns==120 and vim.o.lines==40}")
  check_passive_rows("raw")
  check_passive_rows("pane")
  check_embedded_pane_loss()
  check_embedded_native_close()
  zoom(ui)
end

review(attached, true)
local version, flushes = attached.run(run, { marker = marker })
print(("PASS ui2 + cmdheight=0 (Neovim %s, %d redraw flushes)"):format(version, flushes))
