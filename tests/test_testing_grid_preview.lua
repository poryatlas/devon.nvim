local console = dofile(vim.fn.fnamemodify(arg[0], ":p:h") .. "/fixture_level2_console.lua")
local api, fn = vim.api, vim.fn
local cases = {}

local canonical_tokens = {
  "DevonNormal",
  "DevonBorder",
  "DevonBorderActive",
  "DevonTitle",
  "DevonTitleActive",
  "DevonFooter",
  "DevonCursorLine",
  "DevonHeader",
  "DevonAccent",
  "DevonKey",
  "DevonDim",
  "DevonMatch",
  "DevonOk",
  "DevonWarn",
  "DevonError",
  "DevonInfo",
  "DevonMuted",
  "DevonStale",
  "DevonUnknown",
  "DevonEstimated",
  "DevonMark",
}

local function expect(expected, actual, label)
  if not vim.deep_equal(expected, actual) then
    error(
      ("%s\nexpected %s\nactual   %s"):format(label, vim.inspect(expected), vim.inspect(actual)),
      2
    )
  end
end

local function contains(value, text, label)
  assert(value:find(text, 1, true), ("%s missing %q in %q"):format(label, text, value))
end

local function doc(text)
  return { lines = { { text = text, spans = { { 0, #text, hl = "DevonAccent" } } } } }
end

local function screen_text(grid)
  return table.concat(grid.lines, "\n")
end

local function live_handle_count()
  local count = 0
  vim.uv.walk(function()
    count = count + 1
  end)
  return count
end

function cases.experimental_gate_and_load_purity()
  local autocmds = api.nvim_get_autocmds({})
  local function ui_state()
    return {
      winborder = vim.o.winborder,
      mouse = vim.o.mouse,
      clipboard = vim.o.clipboard,
      input = vim.ui.input,
      select = vim.ui.select,
      notify = vim.notify,
    }
  end
  local ui_before, handles_before = ui_state(), live_handle_count()
  local function expect_pristine(stage)
    for _, name in ipairs(canonical_tokens) do
      expect(0, fn.hlexists(name), stage .. " highlight " .. name)
    end
    expect({}, fn.getcompletion("Devon", "highlight"), stage .. " Devon highlight names")
    expect(autocmds, api.nvim_get_autocmds({}), stage .. " autocmds")
    expect(ui_before, ui_state(), stage .. " global UI options and hooks")
    expect(handles_before, live_handle_count(), stage .. " live libuv handles")
  end

  expect_pristine("fresh editor")
  local devon = require("devon")
  expect(true, devon.has("testing"), "testing capability")
  expect(true, devon.has("testing.grid"), "testing.grid capability")
  expect(console.PUBLIC_LEVEL, devon.api_level, "expected public release")
  expect(console.stable(console.PUBLIC_LEVEL), devon.features.stable, "stable capabilities")
  console.check_queries(devon, console.PUBLIC_LEVEL)
  expect({
    testing = true,
    ["testing.grid"] = true,
  }, devon.features.experimental, "experimental capabilities")
  expect(nil, package.loaded["devon.testing"], "capability checks leave testing lazy")
  expect_pristine("entrypoint and capability checks")

  local testing = require("devon.testing")
  expect_pristine("require devon.testing")
  expect({}, testing.count_hl_groups(), "testing finds no defined Devon groups")
  expect_pristine("count_hl_groups")
  expect(testing, devon.testing, "entrypoint exposes the testing module")
  expect_pristine("testing export")
end

function cases.count_hl_groups_with_fuzzy_completion()
  local testing = require("devon.testing")
  api.nvim_set_hl(0, "devonaccent", { fg = 0xF0F0F0, ctermfg = 15 })
  vim.opt.wildoptions:append("fuzzy")
  expect(1, fn.hlexists("DevonAccent"), "the mixed-case lookup finds the predefined highlight")
  expect({ devonaccent = true }, testing.count_hl_groups(), "default prefix keeps Neovim spelling")
  expect(
    { devonaccent = true },
    testing.count_hl_groups("dEvOnAcc"),
    "explicit prefix matches case-insensitively"
  )
  expect({}, testing.count_hl_groups("DevonMissing"), "unknown prefix has no matches")
  expect(0, fn.hlexists("DevonMissing"), "snapshot creates no highlight names")

  require("devon").setup()
  local expected = {}
  for _, name in ipairs(canonical_tokens) do
    expected[name == "DevonAccent" and "devonaccent" or name] = true
  end
  expect(expected, testing.count_hl_groups(), "snapshot includes all canonical highlights")
end

local grid_border = { "+", "-", "+", "|", "+", "-", "+", "|" }

function cases.grid_after_size_restore()
  local devon, testing = require("devon"), require("devon.testing")
  testing.with_size(120, 40, function()
    local layout = devon.layout.new({
      mode = "float",
      border = grid_border,
      panes = {
        { name = "primary", title = "Primary resize pane" },
        { name = "detail", role = "detail", title = "Detail resize pane" },
      },
    })
    assert(layout:open(), "resize fixture opens")
    expect("horizontal", layout:orientation(), "original orientation")
    expect(true, layout:pane("detail"):is_visible(), "detail starts visible")

    testing.with_size(40, 12, function()
      expect("single", layout:orientation(), "narrow orientation")
      expect(false, layout:pane("detail"):is_visible(), "narrow layout hides detail")
      local narrow = testing.grid()
      expect(40, narrow.width, "narrow grid width")
      local screen = screen_text(narrow)
      contains(screen, "Primary resize pane", "narrow grid primary pane")
      assert(not screen:find("Detail resize pane", 1, true), "narrow grid contains detail")
    end)

    local restored = testing.grid()
    expect({ 120, 40 }, { restored.width, restored.height }, "restored grid dimensions")
    local screen = screen_text(restored)
    contains(screen, "Primary resize pane", "restored grid primary pane")
    contains(screen, "Detail resize pane", "restored grid detail pane")
    layout:destroy()
  end)
end

function cases.grid_resolution_matrix()
  local devon, testing = require("devon"), require("devon.testing")
  local ns = api.nvim_create_namespace("")
  local panes = {
    { name = "primary", title = "Primary grid title with a narrow-screen cutoff" },
    { name = "detail", role = "detail", title = "Detail grid title" },
  }

  for _, size in ipairs({
    { 40, 12, "single" },
    { 60, 20, "vertical" },
    { 80, 24, "vertical" },
    { 70, 55, "vertical" },
    { 120, 40, "horizontal" },
    { 220, 65, "horizontal" },
    { 320, 80, "horizontal" },
  }) do
    local cols, lines, orientation = unpack(size)
    local label = ("%dx%d"):format(cols, lines)
    testing.with_size(cols, lines, function()
      local layout = devon.layout.new({
        mode = "float",
        border = grid_border,
        -- A 20-row screen reserves one row for the command line.
        breakpoints = { vertical = { lines = 19 } },
        panes = panes,
      })
      for _, spec in ipairs(panes) do
        local pane = layout:pane(spec.name)
        local bufnr = pane:bufnr()
        local token = devon.buf.attach(bufnr, "owned_display", { ns = ns })
        devon.render.apply(bufnr, ns, doc(spec.name .. " rendered cell"))
        devon.buf.detach(bufnr, token)
        pane:set_chrome("right", { { spec.name .. " footer", "DevonFooter" } })
      end

      assert(layout:open(), label .. " layout opens")
      local g1 = testing.grid({ cells = true })
      local g2 = testing.grid({ cells = true })
      expect(cols, g1.width, label .. " grid width")
      expect(lines, g1.height, label .. " grid height")
      expect(lines, #g1.lines, label .. " grid row count")
      assert(vim.deep_equal(g1, g2), label .. " consecutive grid captures differ")
      expect(orientation, layout:orientation(), label .. " orientation")
      expect(
        orientation ~= "single",
        layout:pane("detail"):is_visible(),
        label .. " detail visibility"
      )
      assert(layout:pane("primary"):is_visible(), label .. " primary pane is visible")
      if orientation == "horizontal" then
        local primary = api.nvim_win_get_config(assert(layout:winid("primary")))
        local detail = api.nvim_win_get_config(assert(layout:winid("detail")))
        assert(primary.col < detail.col, label .. " primary pane is left of detail")
      end

      for _, spec in ipairs(panes) do
        local winid = layout:winid(spec.name)
        if winid then
          local pane_label = label .. " " .. spec.name
          local cfg = api.nvim_win_get_config(winid)
          expect("editor", cfg.relative, pane_label .. " is an editor-relative float")
          local function pane_cells(row)
            return table.concat(g1.cells[row], "", cfg.col + 1, cfg.col + cfg.width + 2)
          end

          local title = spec.title
          if orientation == "single" then
            title = title:sub(1, cfg.width - 1) .. ">"
          end
          expect(
            "+" .. title .. string.rep("-", cfg.width - #title) .. "+",
            pane_cells(cfg.row + 1),
            pane_label .. " title and top border cells"
          )

          local text = spec.name .. " rendered cell"
          expect(
            "|" .. text .. string.rep(" ", cfg.width - #text) .. "|",
            pane_cells(cfg.row + 2),
            pane_label .. " body cells and vertical edges"
          )
          local footer = spec.name .. " footer"
          expect(
            "+" .. string.rep("-", cfg.width - #footer) .. footer .. "+",
            pane_cells(cfg.row + cfg.height + 2),
            pane_label .. " footer and bottom border cells"
          )
        end
      end
      layout:destroy()
    end)
  end
end

function cases.grid_wide_combining_and_spaces()
  local devon, testing = require("devon"), require("devon.testing")
  local text = "B界e\u{0301}  Z"
  local popup = devon.popup({ border = grid_border, width = 30, height = 4 })
  local bufnr, ns = popup:bufnr(), api.nvim_create_namespace("")
  local token = devon.buf.attach(bufnr, "owned_display", { ns = ns })
  devon.render.apply(bufnr, ns, doc(text))
  assert(popup:open(), "wide character fixture opens")
  contains(screen_text(testing.grid()), text, "wide, combining and space cells")
  devon.buf.detach(bufnr, token)
  popup:destroy()
end

function cases.grid_one_cell()
  local ui, testing = require("devon"), require("devon.testing")
  local function frame()
    local cells = testing.grid({ cells = true }).cells
    local lines = {}
    for row = 6, 8 do
      lines[#lines + 1] = table.concat(cells[row], "", 11, 13)
    end
    return lines
  end
  local before, focus = frame(), api.nvim_get_current_win()
  expect({ "   ", "   ", "   " }, before, "blank background")
  local outer = { avail_row = 5, avail_col = 10, avail_width = 3, avail_height = 3 }
  local inner = { avail_row = 6, avail_col = 11, avail_width = 1, avail_height = 1 }
  local popup = ui.popup(
    vim.tbl_extend("force", outer, { border = grid_border, width = 1, height = 1, enter = false })
  )
  local buf, ns = popup:bufnr(), api.nvim_create_namespace("")
  local token = ui.buf.attach(buf, "owned_display", { ns = ns })
  ui.render.apply(buf, ns, doc("X"))
  local id = assert(popup:open())
  for _, area in ipairs({ outer, inner, outer }) do
    popup:update(area)
    expect(
      area == inner and { "   ", " X ", "   " } or { "+-+", "|X|", "+-+" },
      frame(),
      "one-cell frame"
    )
    expect({ id, 1, 1, focus }, {
      popup:winid(),
      api.nvim_win_get_width(id),
      api.nvim_win_get_height(id),
      api.nvim_get_current_win(),
    }, "retained inner cell")
  end
  ui.buf.detach(buf, token)
  popup:destroy()
  expect(before, frame(), "restored background")
  for _, size in ipairs({ { 0, 1 }, { 1, 0 } }) do
    assert(not ui.style.popup_opts({ avail_width = size[1], avail_height = size[2] }).fits)
  end
end

function cases.resize_notification_order()
  local with_size = require("devon.testing").with_size
  local cols, rows = vim.o.columns, vim.o.lines
  local sizes = {}
  local id = api.nvim_create_autocmd("VimResized", {
    callback = function()
      sizes[#sizes + 1] = { vim.o.columns, vim.o.lines }
    end,
  })
  local function capture(...)
    return { n = select("#", ...), ... }
  end
  local result = capture(with_size(90, 26, function()
    with_size(80, 24, function()
      expect({ 80, 24 }, { vim.o.columns, vim.o.lines }, "silent nested dimensions")
    end, { notify = false })
    return "one", nil, 3, nil
  end))
  expect({ n = 4, "one", nil, 3 }, result, "nil return values")
  expect({ { 90, 26 }, { cols, rows } }, sizes, "only full outer sizes")
  sizes = {}
  with_size(90, 26, function() end, { notify = false })
  expect({}, sizes, "silent size notifications")
  api.nvim_del_autocmd(id)
end

function cases.with_size_restores_after_error()
  local testing = require("devon.testing")
  local orig_cols, orig_lines = vim.o.columns, vim.o.lines
  local ok, err = pcall(testing.with_size, 50, 15, function()
    expect(50, vim.o.columns, "temporary columns")
    expect(15, vim.o.lines, "temporary lines")
    error("boom")
  end)
  expect(false, ok, "with_size propagates callback errors")
  contains(tostring(err), "boom", "with_size error")
  expect(orig_cols, vim.o.columns, "columns restored after error")
  expect(orig_lines, vim.o.lines, "lines restored after error")
end

function cases.with_size_propagates_resize_errors()
  local testing = require("devon.testing")
  local orig_cols, orig_lines = vim.o.columns, vim.o.lines
  local cols, lines = orig_cols + 10, orig_lines + 2
  local entry_error, restore_error, body_error =
    "entry resize failed", "restore resize failed", "body failed"
  for _, scenario in ipairs({
    { entry = entry_error },
    { restore = restore_error },
    { entry = entry_error, restore = restore_error },
    { body = body_error, restore = restore_error },
  }) do
    local errors = { [cols] = scenario.entry, [orig_cols] = scenario.restore }
    local sizes, body_ran = {}, false
    local id = api.nvim_create_autocmd("VimResized", {
      callback = function()
        sizes[#sizes + 1] = { vim.o.columns, vim.o.lines }
        local message = errors[vim.o.columns]
        if message then
          error(message)
        end
      end,
    })
    local ok, err = pcall(testing.with_size, cols, lines, function()
      body_ran = true
      if scenario.body then
        error(scenario.body)
      end
    end)
    api.nvim_del_autocmd(id)

    expect(false, ok, "with_size propagates resize or body errors")
    contains(tostring(err), scenario.entry or scenario.body or scenario.restore, "with_size error")
    expect(scenario.entry == nil, body_ran, "body runs after a successful entry resize")
    expect(
      { { cols, lines }, { orig_cols, orig_lines } },
      sizes,
      "resize events receive both sizes"
    )
    expect({ orig_cols, orig_lines }, { vim.o.columns, vim.o.lines }, "dimensions after failure")
  end
end

function cases.size_clamping()
  local with_size = require("devon.testing").with_size
  vim.o.laststatus = 2
  local initial = { vim.o.columns, vim.o.lines }
  local before = #api.nvim_get_autocmds({ event = "OptionSet" })
  for _, case in ipairs({ { 40, 3, 4 }, { 40, 12, 12 }, { 40, 2, 4 }, { 3, 3, 4 } }) do
    local cols, rows, height = unpack(case)
    vim.o.cmdheight = height
    local allowed = pcall(vim.cmd, ("noautocmd set columns=%d lines=%d"):format(cols, rows))
    local actual = { vim.o.columns, vim.o.lines }
    local clamped = vim.o.cmdheight
    vim.cmd(
      ("noautocmd set columns=%d lines=%d cmdheight=%d"):format(initial[1], initial[2], height)
    )
    local ran = false
    local ok, err = pcall(with_size, cols, rows, function()
      ran = true
      expect(
        { cols, rows, clamped },
        { vim.o.columns, vim.o.lines, vim.o.cmdheight },
        "native size and clamping"
      )
    end, { notify = false })
    expect(allowed and vim.deep_equal({ cols, rows }, actual), ok, tostring(err))
    expect(ok, ran, "no callback at rejected sizes")
    expect(
      { initial[1], initial[2], height },
      { vim.o.columns, vim.o.lines, vim.o.cmdheight },
      "restore partial writes and clamping"
    )
  end
  for _, mode in ipairs({
    "unchanged",
    "same",
    "silent",
    "nested",
    "entry",
    "restore",
    "throw",
    "different",
  }) do
    vim.o.cmdheight = 4
    local desired = 4
    local rows = mode == "different" and 5 or 3
    local id = api.nvim_create_autocmd("VimResized", {
      -- Opt in to nested OptionSet for this observable same-value write.
      nested = true,
      callback = function()
        if mode == "entry" and vim.o.columns == 40 then
          vim.o.cmdheight = vim.o.cmdheight
          desired = vim.o.cmdheight
        elseif mode == "restore" and vim.o.columns == initial[1] then
          vim.o.cmdheight = 2
          desired = 2
        end
      end,
    })
    local ok, err = pcall(with_size, 40, rows, function()
      local function write()
        vim.o.cmdheight = vim.o.cmdheight
        desired = vim.o.cmdheight
      end
      if mode == "same" then
        write()
      elseif mode == "silent" then
        local clamped = vim.o.cmdheight
        vim.cmd("noautocmd set cmdheight=" .. clamped)
        if vim.o.cmdheight ~= clamped then
          desired = vim.o.cmdheight
        end
      elseif mode == "nested" then
        with_size(42, rows, write, { notify = false })
      elseif mode == "throw" then
        error("clamped callback")
      elseif mode == "different" then
        vim.cmd("noautocmd set cmdheight=2")
        desired = 2
      end
    end)
    api.nvim_del_autocmd(id)
    if mode == "throw" then
      assert(not ok and tostring(err):find("clamped callback", 1, true))
    else
      assert(ok, err)
    end
    expect(desired, vim.o.cmdheight, "restore " .. mode)
    expect(before, #api.nvim_get_autocmds({ event = "OptionSet" }), "temporary watcher removed")
  end
end

function cases.all_clamped_pages()
  if api.nvim_get_option_info2("cmdheight", {}).scope ~= "tab" then
    return
  end
  local resize = require("devon.testing").with_size
  vim.o.laststatus = 2
  local first = api.nvim_get_current_tabpage()
  for _, route in ipairs({ "stay", "switch", "changed", "background", "close" }) do
    vim.o.cmdheight = 5
    vim.cmd.tabnew()
    local second = api.nvim_get_current_tabpage()
    vim.o.cmdheight = 4
    local function height(tab)
      return api.nvim_get_option_value("cmdheight", { tab = tab })
    end
    resize(40, 3, function()
      expect({ 1, 1 }, { height(first), height(second) }, "both pages clamped")
      if route == "close" then
        vim.cmd.tabclose()
      elseif route == "switch" then
        api.nvim_set_current_tabpage(first)
      elseif route == "changed" then
        api.nvim_set_current_tabpage(first)
        vim.o.cmdheight = 1
      elseif route == "background" then
        api.nvim_set_current_tabpage(first)
        resize(44, 3, function()
          vim.o.cmdheight = 1
        end, { notify = false })
      end
    end, { notify = false })
    expect(
      route == "stay" and second or first,
      api.nvim_get_current_tabpage(),
      "preserve final focus"
    )
    expect(
      (route == "changed" or route == "background") and 1 or 5,
      height(first),
      route .. " surviving page"
    )
    if route ~= "close" then
      expect(4, height(second), route .. " origin")
      api.nvim_set_current_tabpage(second)
      expect(4, vim.o.cmdheight, "real height on return")
      vim.cmd.tabclose()
    end
  end
end

function cases.temporary_page_size()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, foreground in ipairs({ 4, 6 }) do
      for _, notify in ipairs({ false, true }) do
        for _, route in ipairs({
          "control",
          "clamp",
          "roomy",
          "throw",
          "write",
          "nested",
          "nested_write",
          "write_throw",
          "same_page",
        }) do
          ui.exec(
            [[
          local route, notify, foreground = ...
          local api, resize = vim.api, require("devon.testing").with_size
          vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 2, 0, 4
          local a = api.nvim_get_current_win()
          vim.cmd.tabnew()
          local b = api.nvim_get_current_win()
          vim.o.cmdheight = foreground
          local target = route == "same_page" and b or a
          local throws = route == "throw" or route == "write_throw"
          local wrote = false
          local function write()
            assert(vim.o.cmdheight == 1)
            vim.o.cmdheight = 1
            wrote = true
          end
          local count = 0
          local function watchers() return #api.nvim_get_autocmds({event="OptionSet"}) end
          local before = watchers()
          local id = api.nvim_create_autocmd("VimResized", {callback=function() count=count+1 end})
          api.nvim_win_call(target, function()
            if route == "control" then return end
            local roomy = route == "roomy"
            local ok, err = pcall(resize, roomy and 50 or 40, roomy and 14 or 3, function()
              assert(api.nvim_get_current_win() == target)
              if route == "nested" then resize(44, 3, function() end, {notify=false}) end
              if route == "nested_write" then resize(44, 3, write, {notify=false}) end
              if route == "write" or route == "write_throw" or route == "same_page" then write() end
              if throws then error("first error", 0) end
            end, { notify = notify })
            assert(ok == not throws and (ok or err == "first error"), err)
            assert(api.nvim_get_current_win() == target)
          end)
          api.nvim_del_autocmd(id)
          assert(count == (notify and route ~= "control" and 2 or 0) and watchers() == before, route)
          assert(vim.o.columns == 80 and vim.o.lines == 24 and api.nvim_get_current_win() == b)
          local expected = target == b and 1 or foreground
          local float = require("devon").win.new("float", {height=23,width=15,enter=false,border="none"})
          local height = api.nvim_win_get_config(assert(float:open())).height
          float:destroy()
          assert(vim.o.cmdheight == expected and height == 23 - expected,
            route .. " foreground " .. vim.o.cmdheight .. " float " .. height)
          api.nvim_set_current_win(a)
          assert(vim.o.cmdheight == (target == a and wrote and 1 or 4), route .. " target " .. vim.o.cmdheight)
          api.nvim_set_current_win(b)
          assert(vim.o.cmdheight == expected, route .. " returned " .. vim.o.cmdheight)
          vim.cmd.tabclose()
        ]],
            route,
            notify,
            foreground
          )
        end
      end
    end
  end, { width = 80, height = 24 })
end

function cases.ambiguous_page_size()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, closed in ipairs({ false, true }) do
      for _, notify in ipairs({ false, true }) do
        for _, route in ipairs({
          "write",
          "same",
          "nested",
          "throw",
          "untouched",
          "empty",
          "repeat",
          "next_call",
          "revisit_host",
          "resume_inside",
          "resume_outside",
          "wrapped",
          "nested_resume",
          "wrapped_throw",
          "wrapped_inner",
          "remove_previous",
          "mixed",
        }) do
          ui.exec(
            [[
            local closed,notify,route=...
            local api,resize=vim.api,require("devon.testing").with_size
            vim.o.laststatus,vim.o.showtabline=2,0
            local windows={}
            for i=1,3 do
              if i>1 then vim.cmd.tabnew() end
              windows[i]=api.nvim_get_current_win()
              vim.o.cmdheight=(route=="mixed" and i==1) and 6 or 4
            end
            local wrapped=route:match("^wrapped")~=nil
            local thrown=route=="throw" or route=="wrapped_throw"
            if closed then
              vim.cmd.tabclose()
            elseif route~="mixed" and not wrapped and route~="nested_resume" then
              api.nvim_set_current_win(windows[1])
            end
            local host=api.nvim_get_current_win()
            local target=route=="same" and host or windows[(closed or route=="mixed") and 1 or 2]
            local previous=vim.fn.tabpagenr("#")
            if route=="repeat" then debug.sethook(function() end,"l") end
            local function watchers() return #api.nvim_get_autocmds({event="OptionSet"}) end
            local before,hook=watchers(),debug.gethook()
            local events=0
            local id=api.nvim_create_autocmd("VimResized",{callback=function() events=events+1 end})
            local wrote=false
            local function write()
              assert(vim.o.cmdheight==1)
              vim.o.cmdheight=1
              wrote=true
            end
            local function exercise()
              if route=="empty" then return end
              resize(40,3,function()
                assert(api.nvim_get_current_win()==target)
                if route=="nested" then resize(44,3,write,{notify=false})
                elseif route~="untouched" then write() end
                if route=="revisit_host" then
                  api.nvim_set_current_win(host)
                  previous=vim.fn.tabpagenr()
                  api.nvim_set_current_win(target)
                end
                if route=="remove_previous" and not closed then vim.cmd("tabclose 3"); previous=0 end
                if thrown then error("original error",0) end
              end,{notify=notify})
              if route=="repeat" then resize(40,3,write,{notify=notify}) end
            end
            local function borrow()
              api.nvim_win_call(target, function()
                if route=="resume_inside" or route=="wrapped_inner" then
                  assert(coroutine.resume(coroutine.create(exercise)))
                else
                  exercise()
                end
              end)
              return vim.o.cmdheight
            end
            local ok,err
            if route=="resume_outside" then ok,err=coroutine.resume(coroutine.create(borrow))
            elseif wrapped then ok,err=pcall(coroutine.wrap(borrow))
            elseif route=="nested_resume" then
              ok,err=coroutine.resume(coroutine.create(function()
                local resumed,height=coroutine.resume(coroutine.create(borrow))
                assert(resumed,height)
                return height
              end))
            elseif route=="next_call" then ok,err=pcall(api.nvim_win_call,target,exercise)
            else ok,err=pcall(borrow) end
            local height=route=="next_call" and api.nvim_win_call(host,function() return vim.o.cmdheight end) or vim.o.cmdheight
            local wanted=host==target and wrote and 1 or 4
            assert(ok~=thrown and (ok or tostring(err):find("original error",1,true)),err)
            if ok and route~="next_call" then assert(err==wanted,route.." height "..err) end
            assert(watchers()==before and debug.gethook()==hook,route.." hook")
            if route=="repeat" then debug.sethook() end
            assert(previous==vim.fn.tabpagenr("#"),route)
            api.nvim_del_autocmd(id)
            assert(events==(notify and route~="empty" and (route=="repeat" and 4 or 2) or 0))
            assert(api.nvim_get_current_win()==host and vim.o.lines==24 and vim.o.columns==80)
            assert(api.nvim_win_get_height(host)==23-wanted,route.." host height")
            local float=require("devon").win.new("float",{height=23,width=15,border="none",enter=false})
            local actual=api.nvim_win_get_height(assert(float:open()))
            float:destroy()
            assert(height==wanted and actual==23-wanted,route.." foreground "..height.." float "..actual)
            for _,w in ipairs(windows) do
              if api.nvim_win_is_valid(w) then
                api.nvim_set_current_win(w)
                assert(vim.o.cmdheight==(w==target and wrote and 1 or 4),route)
              end
            end
            vim.cmd.tabonly()
          ]],
            closed,
            notify,
            route
          )
        end
      end
    end
  end, { width = 80, height = 24 })
end

function cases.restore_listener_selects_host_height()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, notify in ipairs({ true, false }) do
      for _, route in ipairs({ "previous", "nonprevious", "mixed", "throw", "close" }) do
        ui.exec(
          [[
          local notify,route=...
          local api,resize=vim.api,require("devon.testing").with_size
          vim.o.laststatus,vim.o.showtabline=2,0
          local windows,expected={}, {4,4,route=="mixed" and 6 or 4}
          for i=1,3 do
            if i>1 then vim.cmd.tabnew() end
            windows[i]=api.nvim_get_current_win()
            vim.o.cmdheight=expected[i]
          end
          local host,target=3,route=="nonprevious" and 1 or 2
          if route=="close" then
            vim.cmd.tabclose()
            host,target=2,1
          end
          local previous=vim.fn.tabpagenr("#")
          local count=0
          local id=api.nvim_create_autocmd("VimResized",{callback=function()
            count=count+1
            if vim.o.lines==24 then
              api.nvim_set_current_win(windows[host])
              vim.o.cmdheight=5
              expected[host]=5
              api.nvim_set_current_win(windows[target])
              previous=host
            end
          end})
          local ok,err=pcall(api.nvim_win_call,windows[target],function()
            resize(40,3,function()
              vim.o.cmdheight=1
              expected[target]=1
              if route=="throw" then error("listener test",0) end
            end,{notify=notify})
          end)
          local actual=vim.o.cmdheight
          assert(ok==(route~="throw") and (ok or tostring(err):find("listener test",1,true)),err)
          api.nvim_del_autocmd(id)
          assert(actual==expected[host],route.." foreground "..actual)
          assert(count==(notify and 2 or 0))
          assert(api.nvim_get_current_win()==windows[host] and vim.fn.tabpagenr("#")==previous)
          assert(api.nvim_win_get_height(windows[host])==23-expected[host])
          for i=1,host do
            api.nvim_set_current_win(windows[i])
            assert(vim.o.cmdheight==expected[i],route.." page "..i)
          end
          vim.cmd.tabonly()
        ]],
          notify,
          route
        )
      end
    end
  end, { width = 80, height = 24 })
end

function cases.nested_borrowed_height()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, notify in ipairs({ false, true }) do
      for _, route in ipairs({
        "api",
        "api_write",
        "call",
        "vimscript",
        "vimscript_throw",
        "nested_command",
        "outer_command",
        "outer_eval",
        "command",
        "cmd",
        "ordinary",
        "wrapped",
        "resume",
        "execute",
        "plain",
        "empty",
        "late",
        "throw",
      }) do
        ui.exec(
          [[
          local notify, route = ...
          local api, resize = vim.api, require("devon.testing").with_size
          vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 2, 0, 6
          local a = api.nvim_get_current_win()
          vim.cmd.tabnew()
          local b = api.nvim_get_current_win()
          vim.o.cmdheight = 4
          vim.cmd.tabnew()
          local c = api.nvim_get_current_win()
          vim.o.cmdheight = 4
          local function watchers() return #api.nvim_get_autocmds({event="OptionSet"}) end
          local previous, before = vim.fn.tabpagenr("#"), watchers()
          local count = 0
          local listener = api.nvim_create_autocmd("VimResized", {callback=function() count=count+1 end})
          local hook = function() end
          debug.sethook(hook,"l",37)
          local wrote = route=="resume" or route=="api_write"
          local throws = route=="throw" or route=="vimscript_throw"
          local function run()
            if route=="empty" then return end
            resize(40,3,function()
              if wrote then vim.o.cmdheight=1 end
              if throws then error("resize body",0) end
            end,{notify=notify})
          end
          local function borrow() api.nvim_win_call(b,run) end
          local code = "lua run_resize()"
          local ex = ('win_execute(%d, "%s")'):format(a,code)
          local execute = {
            api=function() api.nvim_call_function("win_execute",{a,code}) end,
            api_write=function() api.nvim_call_function("win_execute",{b,code}) end,
            call=function() vim.fn.call("win_execute",{a,code}) end,
            vimscript=function() vim.cmd("call "..ex) end,
            command=function() api.nvim_command("call "..ex) end,
            cmd=function() vim.cmd.call(ex) end,
            ordinary=function() api.nvim_call_function("luaeval",{"run_resize()"}) end,
            outer_command=function() vim.cmd(code) end,
            outer_eval=function() api.nvim_call_function("luaeval",{"run_resize()"}) end,
            execute=function() vim.fn.win_execute(a,code) end,
          }
          execute.vimscript_throw=execute.vimscript
          execute.nested_command=execute.command
          run_resize=route=="nested_command" and borrow or run
          if route:match("^outer_") then
            run_resize=function()
              api.nvim_win_call(a,run)
              assert(vim.o.cmdheight==4,route.." inner return")
            end
          end
          local ok,err = pcall(function()
            if execute[route] then return execute[route]() end
            api.nvim_win_call(a,function()
              if route=="plain" then borrow()
              elseif route=="resume" then assert(coroutine.resume(coroutine.create(borrow)))
              else coroutine.wrap(borrow)() end
              if route=="late" then
                api.nvim_set_current_win(c)
                vim.o.cmdheight=5
                previous=vim.fn.tabpagenr("#")
              end
            end)
          end)
          local live = vim.o.cmdheight
          run_resize=nil
          local f,mask,interval = debug.gethook()
          debug.sethook()
          assert(f==hook and mask=="l" and interval==37 and watchers()==before,route.." observers")
          assert(ok~=throws and (ok or tostring(err):find("resize body",1,true)),err)
          api.nvim_del_autocmd(listener)
          assert(count==(route~="empty" and notify and 2 or 0),route.." notifications")
          local wanted = route=="late" and 5 or 4
          assert(api.nvim_get_current_win()==c and vim.fn.tabpagenr("#")==previous,route.." focus")
          local float=require("devon").win.new("float",{height=23,width=15,border="none",enter=false})
          local height = api.nvim_win_get_height(assert(float:open()))
          float:destroy()
          assert(live==wanted and api.nvim_win_get_height(c)==23-wanted and height==23-wanted,
            route.." foreground "..live.." float "..height)
          api.nvim_set_current_win(a)
          assert(vim.o.cmdheight==6,route.." outer "..vim.o.cmdheight)
          api.nvim_set_current_win(b)
          assert(vim.o.cmdheight==(wrote and 1 or 4),route.." inner "..vim.o.cmdheight)
          vim.cmd.tabonly()
        ]],
          notify,
          route
        )
      end
    end
  end, { width = 80, height = 24 })
end

function cases.native_command_borrow()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  local function run(route, body)
    attached.run(function(ui)
      local command = ui.exec(
        [[
        local api, route, body = vim.api, ...
        local original = route=="equal" and 4 or 6
        vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 2, 0, original
        local a = api.nvim_get_current_win()
        vim.cmd.tabnew()
        vim.o.cmdheight = 4
        vim.cmd.tabnew()
        local c = api.nvim_get_current_win()
        vim.o.cmdheight = 4
        local wanted = route=="listener" and 5 or 4
        local hook = function() end
        debug.sethook(hook,"l",37)
        function run_borrowed()
          local popup = require("devon").win.new("float", {
            enter=false, width=24, height=23, border="none",
          })
          local id = popup:open()
          measured = id and api.nvim_win_get_height(id)
          popup:destroy()
          if route=="listener" then
            api.nvim_create_autocmd("VimResized",{callback=function()
              if vim.o.lines==24 then
                api.nvim_set_current_win(c)
                vim.o.cmdheight=5
                api.nvim_set_current_win(a)
                return true
              end
            end})
          end
          require("devon.testing").with_size(40,3,function()
            if route=="equal" then vim.o.cmdheight=1 end
          end,{notify=route=="listener"})
          finished=true
        end
        function check_return()
          local f,mask,n=debug.gethook()
          debug.sethook()
          assert(f==hook and mask=="l" and n==37,"host hook")
          assert(api.nvim_get_current_win()==c and vim.fn.tabpagenr("#")==(route=="listener" and 3 or 2))
          assert(api.nvim_win_get_height(c)==23-wanted and vim.o.cmdheight==wanted, "foreground height")
          if route=="ordinary" then assert(measured==19,"ordinary :lua command")
          else assert(not measured or measured==23-original, "borrowed height "..tostring(measured)) end
          api.nvim_set_current_win(a)
          assert(vim.o.cmdheight==(route=="equal" and 1 or original))
        end
        return route=="ordinary" and body
          or ('call win_execute(%d, "%s")'):format(a,body)
      ]],
        route,
        body
      )
      if route == "input" then
        ui.input(":" .. command .. "<CR>")
        ui.eventually("typed win_execute", "return {finished==true}")
      elseif route == "eval" then
        ui.exec("vim.api.nvim_eval(...)", command:sub(6))
      elseif route == "script" or (route == "equal" and body:match("^call")) then
        ui.rpc("nvim_exec2", command .. "\nlet g:after = &cmdheight", {})
        local immediate = ui.rpc("nvim_get_var", "after")
        if route ~= "equal" or immediate ~= 1 then
          expect(4, immediate, "next Vimscript command")
        end
      else
        ui.rpc("nvim_command", command)
      end
      expect(
        route == "listener" and 5 or 4,
        ui.rpc("nvim_get_option_value", "cmdheight", {}),
        route .. " on return"
      )
      ui.exec("assert(finished); check_return()")
    end, { width = 80, height = 24 })
  end
  for _, route in ipairs({ "input", "rpc", "eval", "ordinary", "equal", "script", "listener" }) do
    run(route, "lua run_borrowed()")
  end
  for _, body in ipairs({ "call v:lua.run_borrowed()", "call luaeval('run_borrowed()')" }) do
    for _, route in ipairs({ "script", "equal", "ordinary" }) do
      run(route, body)
    end
  end
end

function cases.host_write_after_size()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, route in ipairs({
      "late",
      "throw",
      "back",
      "repeat",
      "resume",
      "wrapped",
      "control",
      "same",
    }) do
      ui.exec(
        [[
        local route=...
        local api,resize=vim.api,require("devon.testing").with_size
        vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight=2,0,4
        local host=api.nvim_get_current_win()
        vim.cmd.tabnew()
        local target=api.nvim_get_current_win()
        vim.o.cmdheight=4
        vim.cmd.tabnew()
        vim.o.cmdheight=4
        api.nvim_set_current_win(host)
        local function watchers() return #api.nvim_get_autocmds({event="OptionSet"}) end
        local before=watchers()
        local hook=function() end
        debug.sethook(hook,"l",37)
        local function execute()
          api.nvim_win_call(route=="same" and host or target,function()
            if route~="control" then
              resize(40,3,function() vim.o.cmdheight=1 end,{notify=false})
            else vim.o.cmdheight=1 end
            api.nvim_set_current_win(route=="same" and target or host)
            vim.o.cmdheight=5
            assert(vim.o.cmdheight==5)
            if route=="back" then api.nvim_set_current_win(target) end
            if route=="throw" then error("late exception",0) end
          end)
          return vim.o.cmdheight
        end
        for i=1,route=="repeat" and 2 or 1 do
          local ok,result
          if route=="resume" then ok,result=coroutine.resume(coroutine.create(execute))
          elseif route=="wrapped" then ok,result=pcall(coroutine.wrap(execute))
          else ok,result=pcall(execute) end
          local live=vim.o.cmdheight
          local fn,mask,count=debug.gethook()
          assert(fn==hook and mask=="l" and count==37 and watchers()==before)
          assert(ok==(route~="throw") and (ok or tostring(result):find("late exception",1,true)),result)
          local expected=route=="same" and 1 or 5
          assert(live==expected and (not ok or result==expected),route.." foreground "..live)
          assert(api.nvim_get_current_win()==host and api.nvim_win_get_height(host)==23-expected)
          assert(vim.fn.tabpagenr("#")==((route=="back" or route=="same") and 1 or 2))
          api.nvim_set_current_win(target)
          assert(vim.o.cmdheight==(route=="same" and 5 or 1))
          api.nvim_set_current_win(host)
          assert(vim.o.cmdheight==expected)
        end
        debug.sethook()
        vim.cmd.tabonly()
      ]],
        route
      )
    end
  end, { width = 80, height = 24 })
end

function cases.borrowed_size_restores_host_window()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, notify in ipairs({ false, true }) do
      for _, route in ipairs({
        "visit",
        "write",
        "host_write",
        "throw",
        "same",
        "split",
        "move",
        "depart",
        "depart_split",
        "listener",
        "listener_split",
        "listener_throw",
        "nested_write",
      }) do
        ui.exec(
          [[
          local notify,route=...
          local api,resize=vim.api,require("devon.testing").with_size
          vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight=2,0,4
          vim.cmd.tabnew()
          local target=api.nvim_get_current_win()
          vim.o.cmdheight=4
          vim.cmd.tabnew()
          vim.o.cmdheight=4
          api.nvim_buf_set_lines(0,0,-1,false,vim.fn["repeat"]({"line"},100))
          local host=api.nvim_get_current_win()
          local windows={host}
          if route:match("split$") then
            vim.cmd.vsplit()
            table.insert(windows,api.nvim_get_current_win())
            api.nvim_set_current_win(host)
          end
          local views={}
          for i,w in ipairs(windows) do
            api.nvim_win_call(w,function()
              vim.fn.winrestview({lnum=i*20,topline=i*20-2})
              views[w]={width=api.nvim_win_get_width(w),view=vim.fn.winsaveview()}
            end)
          end
          local count=0
          local listener=route:match("^listener") and notify
          local thrown=route=="throw" or route=="listener_throw"
          local depart=route:match("^depart")
          local previous=vim.fn.tabpagenr("#")
          local id=api.nvim_create_autocmd("VimResized",{callback=function()
            count=count+1
            if listener and vim.o.lines==3 then
              api.nvim_set_current_win(host)
              api.nvim_set_current_win(target)
            end
          end})
          local ok,err=pcall(api.nvim_win_call,depart and host or target,function()
            resize(route=="same" and 80 or 40,route=="same" and 24 or 3,function()
              if listener then
                if thrown then error("resize body",0) end
                return
              end
              if depart then
                api.nvim_set_current_win(target)
                return
              end
              if route=="nested_write" then
                api.nvim_win_call(host,function() vim.o.cmdheight=1 end)
                return
              end
              if route=="write" then vim.o.cmdheight=1 end
              api.nvim_set_current_win(host)
              if route=="host_write" then vim.o.cmdheight=1 end
              if route=="move" then api.nvim_win_set_cursor(host,{60,0}) end
              api.nvim_set_current_win(target)
              if thrown then error("resize body",0) end
            end,{notify=notify})
          end)
          assert(ok~=thrown and (ok or tostring(err):find("resize body",1,true)),err)
          api.nvim_del_autocmd(id)
          assert(count==(notify and 2 or 0))
          function check_host(stage)
            local expected=(route=="host_write" or route=="nested_write") and 1 or 4
            assert(vim.fn.tabpagenr("#")==(route=="nested_write" and previous or 3),route.." previous tab")
            assert(api.nvim_get_current_win()==host and vim.o.columns==80 and vim.o.lines==24 and vim.o.cmdheight==expected,route.." cmdheight "..vim.o.cmdheight)
            for _,w in ipairs(windows) do
              local h,width=api.nvim_win_get_height(w),api.nvim_win_get_width(w)
              assert(h==23-expected and width==views[w].width,route.." "..stage.." "..width.."x"..h)
              local view=api.nvim_win_call(w,vim.fn.winsaveview)
              if route=="move" then assert(view.lnum==60)
              else assert(view.lnum==views[w].view.lnum and view.topline==views[w].view.topline,route.." "..stage.." view") end
            end
          end
          check_host("immediate")
          vim.cmd("redraw!")
          check_host("redraw")
        ]],
          notify,
          route
        )
        ui.exec([[
          check_host("next request")
          check_host=nil
          vim.cmd("tabonly!")
          vim.cmd("only!")
          vim.cmd("enew!")
        ]])
      end
    end
  end, { width = 80, height = 24 })
end

local function split_roundtrip(background, routes, opts)
  opts = opts or {}
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  local orientations = opts.horizontal and { false } or opts.width and { true } or { false, true }
  attached.run(function(ui)
    for _, vertical in ipairs(orientations) do
      for _, notify in ipairs({ false, true }) do
        for _, route in ipairs(routes) do
          ui.exec(
            [[
            local vertical, notify, route, background, opts = ...
            local cols, width = opts.cols or 40, opts.width or 21
            local api, resize = vim.api, require("devon.testing").with_size
            vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 2, 0, 4
            vim.o.splitkeep = opts.keep or "cursor"
            local w = api.nvim_get_current_win()
            api.nvim_buf_set_lines(0,0,-1,false,vim.fn["repeat"]({"line"},100))
            if vertical then vim.cmd.vsplit(); vim.cmd("vertical resize "..width)
            else vim.cmd.split(); vim.cmd("resize 6") end
            local other = api.nvim_get_current_win()
            api.nvim_set_current_win(w)
            local function set_view(win,line,top)
              api.nvim_win_call(win,function() vim.fn.winrestview({lnum=line,topline=top}) end)
            end
            if opts.scrolloff=="local" then vim.wo[w].scrolloff,vim.wo[other].scrolloff=1,-1
            elseif opts.scrolloff=="global" then vim.go.scrolloff=1 end
            if opts.reflow=="fold" then vim.cmd("15,18fold")
            elseif opts.reflow=="wrap" then api.nvim_buf_set_lines(0,18,19,false,{string.rep("w",75)}) end
            set_view(w,20,18)
            set_view(other,40,38)
            vim.cmd("redraw!")
            local function view(win)
              local v = api.nvim_win_call(win,vim.fn.winsaveview)
              return {api.nvim_win_get_width(win),api.nvim_win_get_height(win),v.lnum,v.topline}
            end
            local expected = {view(w),view(other)}
            if opts.reflow=="fold" then assert(vim.fn.foldclosed(18)==15 and expected[1][4]==15) end
            if vertical then assert(expected[1][1]==79-width and expected[2][1]==width) end
            local host
            if background then
              vim.cmd.tabnew()
              vim.o.cmdheight=4
              host=api.nvim_get_current_win()
            end
            local adjust = route:match("resize$")~=nil
            local throws = route:match("throw$")~=nil
            local redirected = route:match("^event")~=nil
            local failure = {}
            local function move_divider()
              api.nvim_win_call(other,function()
                vim.cmd(vertical and "vertical resize 14" or "resize 5")
              end)
            end
            local events = {}
            local id = api.nvim_create_autocmd("VimResized",{callback=function()
              events[#events+1]={vim.o.columns,vim.o.lines}
              if route:match("^listener") and vim.o.columns==cols then
                api.nvim_set_current_win(w)
                if adjust then move_divider() end
                api.nvim_set_current_win(host)
              end
            end})
            local redirects=0
            if redirected then
              api.nvim_create_autocmd(notify and "VimResized" or "User",{
                pattern=not notify and "DevonSizeFocus" or nil,
                once=true,
                callback=function()
                  redirects=redirects+1
                  api.nvim_set_current_win(other)
                  api.nvim_set_current_win(w)
                  if adjust then move_divider() end
                end,
              })
            end
            local height = route:match("^height")~=nil
            local scroll = route:match("^height.*scroll$") and 15 or route=="height_repeat" and 19
            local before = route=="height_before"
            local between = route:match("^height_between")~=nil
            local follow_up = route=="height_between_third"
            local after = route=="height_between_after"
            local peer_top = vertical and 33 or 37
            local observed = before and 14 or between and (vertical and 15 or 14)
            local auto_height = route=="height_repeat_auto" and (vertical and 18 or 11)
            local direction = ({
              height_grow={cmdheight=2,top=19,ending=19},
              height_grow_auto={cmdheight=2,ending=18},
              height_shrink={cmdheight=6,top=15,ending=16},
              height_shrink_auto={cmdheight=6,ending=19},
            })[route]
            local divider_steps = ({
              height_divider_auto={5,4},
              height_divider_before={"resize",5,4},
              height_divider_between={5,"resize",4},
              height_divider_after={5,4,"resize"},
            })[route]
            local final_height = direction and direction.cmdheight or auto_height
              or (height and not follow_up and not divider_steps and 2 or 4)
            local roomy = (adjust and not (redirected and vertical)) or route=="scroll" or height
            local rows = divider_steps and 12 or roomy and 20 or vertical and 3 or 8
            local ok,err = pcall(resize,cols,rows,function()
              if background then
                if route=="stay" or (notify and route:match("^listener")) then return end
                api.nvim_set_current_win(w)
              end
              if redirected and not notify then
                api.nvim_exec_autocmds("User",{pattern="DevonSizeFocus"})
              elseif route=="focus" or route=="focus_resize" then
                api.nvim_set_current_win(other)
                api.nvim_set_current_win(w)
              end
              if throws and not height then error("split failure",0)
              elseif route=="nested" then resize(52,12,function() end,{notify=false})
              elseif divider_steps then
                assert(view(w)[2]==1 and view(other)[2]==5,route.." temporary split")
                for _,step in ipairs(divider_steps) do
                  if step=="resize" then
                    api.nvim_win_call(other,function() vim.cmd("resize 3") end)
                    assert(view(other)[2]==3,route.." explicit divider")
                  else
                    vim.o.cmdheight=step
                  end
                  vim.cmd("redraw!")
                  if route=="height_divider_auto" then
                    assert(view(w)[2]==(step==5 and 1 or 2) and view(other)[2]==4,route.." native divider")
                  end
                end
              elseif height then
                if opts.reflow=="wrap" then
                  assert(api.nvim_win_text_height(w,{start_row=18,end_row=18}).all>1)
                end
                if direction or between or auto_height or route=="height_repeat" then
                  vim.o.cmdheight=3
                  if route~="height_repeat" then vim.cmd("redraw!") end
                end
                local target = direction and direction.top or (before or between) and 15
                if target then
                  set_view(w,20,target)
                  vim.cmd("redraw!")
                  local actual=view(w)
                  assert(actual[3]==20 and actual[4]==target,route.." explicit scroll")
                end
                if route:match("^height_silent") then vim.cmd("noautocmd set cmdheight=2")
                elseif direction then vim.o.cmdheight=direction.cmdheight
                else vim.o.cmdheight=auto_height or 2 end
                if auto_height then
                  vim.cmd("redraw!")
                  local actual=view(w)
                  assert(actual[2]==1 and actual[3]==20 and actual[4]==20,route.." native clamp")
                end
                if direction or observed then
                  vim.cmd("redraw!")
                  local actual=view(w)
                  local ending=direction and direction.ending or observed
                  assert(actual[3]==20 and actual[4]==ending,route.." after height: "..vim.inspect(actual))
                end
                if follow_up then
                  vim.o.cmdheight=4
                  vim.cmd("redraw!")
                  local actual=view(w)
                  assert(actual[3]==20 and actual[4]==(vertical and 15 or 16),route.." native scroll")
                end
                if after then
                  assert(view(other)[4]~=peer_top,route.." needs a distinguishable peer scroll")
                  set_view(w,20,16)
                  set_view(other,40,peer_top)
                  assert(view(w)[4]==16 and view(other)[4]==peer_top,route.." final scroll")
                end
                if scroll then
                  set_view(w,20,scroll)
                  vim.cmd("redraw!")
                  local actual=view(w)
                  assert(actual[3]==20 and actual[4]==scroll,route.." inside callback")
                end
                if throws then error(failure,0) end
              elseif route=="move" then api.nvim_win_set_cursor(other,{60,0})
              elseif route=="scroll" then set_view(other,40,37)
              elseif adjust and not redirected then
                move_divider()
                if route=="scroll_resize" then set_view(other,40,37) end
              elseif route=="close" then api.nvim_win_close(other,true) end
              if background and route~="visit" then api.nvim_set_current_win(host) end
            end,{notify=notify})
            api.nvim_del_autocmd(id)
            if height and throws then
              assert(not ok and err==failure,err)
            else
              assert(ok~=throws and (ok or tostring(err):find("split failure",1,true)),err)
            end
            assert(redirects==(redirected and 1 or 0))
            assert(vim.o.splitkeep==(opts.keep or "cursor"))
            assert(vim.deep_equal(events,notify and {{cols,rows},{80,24}} or {}),vim.inspect(events))
            if background then
              local on_first=route=="visit" or throws
              assert(api.nvim_get_current_win()==(on_first and w or host),route.." focus")
              assert(vim.fn.tabpagenr("#")==(on_first and 2 or 1),route.." previous")
              assert(api.nvim_tabpage_get_win(api.nvim_win_get_tabpage(w))==w,route.." remembered focus")
              api.nvim_set_current_win(w)
            end
            assert(vim.o.cmdheight==final_height and api.nvim_get_current_win()==w)
            vim.cmd("redraw!")
            if route=="close" then
              assert(not api.nvim_win_is_valid(other) and #api.nvim_list_wins()==(background and 2 or 1))
            else
              local actual={view(w),view(other)}
              if opts.scrolloff then
                local inherited=opts.scrolloff=="global"
                assert(vim.wo[w][0].scrolloff==(inherited and -1 or 1))
                assert(vim.wo[w].scrolloff==1 and vim.wo[other].scrolloff==(inherited and 1 or 0))
              end
              if route=="move" then
                expected[2][3],expected[2][4]=60,actual[2][4]
              elseif height then
                if scroll or observed then expected[1][4]=after and 16 or scroll or observed end
                if after then expected[2][4]=peer_top end
                if direction then
                  if direction.top then expected[1][4]=direction.ending end
                  expected[1][2],expected[2][2]=23-final_height,23-final_height
                elseif final_height==2 then
                  if vertical then expected[1][2],expected[2][2]=21,21
                  else expected[1][2]=14 end
                elseif auto_height then
                  expected[1][2]=5
                  if vertical then expected[2][2]=5 end
                elseif divider_steps and route~="height_divider_auto" then
                  expected[1][2],expected[2][2]=15,3
                end
              elseif route=="scroll" then expected[2][4]=37
              elseif adjust then
                if vertical then expected[1][1],expected[2][1]=65,14
                else expected[1][2],expected[2][2]=13,5 end
                if route=="scroll_resize" then expected[2][4]=37 end
              end
              assert(vim.deep_equal(expected,actual),route.." "..vim.inspect(actual))
              api.nvim_win_close(other,true)
            end
            if background then
              api.nvim_set_current_win(host)
              assert(vim.o.cmdheight==4 and api.nvim_win_get_height(host)==19,route.." host")
              vim.cmd.tabclose()
            end
          ]],
            vertical,
            notify,
            route,
            background,
            opts
          )
        end
      end
    end
  end, { width = 80, height = 24 })
end

function cases.foreground_split_roundtrip()
  split_roundtrip(false, {
    "plain",
    "scroll_resize",
    "focus",
    "focus_resize",
    "throw",
    "nested",
    "move",
    "scroll",
    "resize",
    "height",
    "height_scroll",
    "height_repeat",
    "height_silent",
    "height_silent_scroll",
    "close",
  })
end

function cases.background_split_roundtrip()
  split_roundtrip(true, {
    "stay",
    "visit",
    "return",
    "listener",
    "listener_resize",
    "throw",
    "nested",
    "move",
    "scroll",
    "resize",
    "height",
    "height_scroll",
    "height_repeat",
    "height_silent",
    "height_silent_scroll",
    "close",
  })
end

function cases.height_split_roundtrip()
  local routes = {
    "height_repeat_auto",
    "height_between",
    "height_before",
    "height_between_third",
    "height_between_after",
    "height_between_throw",
  }
  split_roundtrip(false, routes)
  split_roundtrip(true, routes)
end

function cases.height_scroll_direction()
  local routes = { "height_grow_auto", "height_shrink_auto", "height_grow", "height_shrink" }
  for _, scope in ipairs({ false, "local", "global" }) do
    split_roundtrip(false, routes, { width = 21, scrolloff = scope })
    split_roundtrip(true, routes, { width = 21, scrolloff = scope })
  end
  split_roundtrip(false, { "height_repeat_auto" }, { width = 21, scrolloff = "global" })
  for _, reflow in ipairs({ "fold", "wrap" }) do
    split_roundtrip(
      false,
      { "height_shrink_auto" },
      { width = 21, scrolloff = "local", reflow = reflow }
    )
  end
end

function cases.height_divider_roundtrip()
  local routes = {
    "height_divider_auto",
    "height_divider_before",
    "height_divider_between",
    "height_divider_after",
  }
  split_roundtrip(false, routes, { horizontal = true })
  split_roundtrip(true, routes, { horizontal = true })
end

function cases.hidden_focus_split_roundtrip()
  split_roundtrip(false, { "event", "event_throw", "event_resize" })
end

function cases.clamped_focus_split_roundtrip()
  split_roundtrip(
    false,
    { "plain", "focus", "event", "event_throw", "close" },
    { width = 21, cols = 20 }
  )
  split_roundtrip(
    false,
    { "plain", "focus", "event", "event_throw", "focus_resize", "event_resize" },
    { width = 12 }
  )
end

function cases.three_split_divider()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    ui.exec([[
      local api=vim.api
      vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight=2,0,4
      local w=api.nvim_get_current_win()
      vim.cmd.vsplit()
      local middle=api.nvim_get_current_win()
      vim.cmd.vsplit()
      local left=api.nvim_get_current_win()
      vim.cmd("vertical resize 12")
      api.nvim_set_current_win(w)
      require("devon.testing").with_size(74,20,function()
        assert(api.nvim_win_get_width(w)==vim.o.winwidth)
        api.nvim_win_call(left,function() vim.cmd("vertical resize 14") end)
      end,{notify=false})
      vim.cmd("redraw!")
      assert(api.nvim_get_current_win()==w and api.nvim_win_get_width(w)==26)
      assert(api.nvim_win_get_width(middle)==38 and api.nvim_win_get_width(left)==14)
    ]])
  end, { width = 80, height = 24 })
end

function cases.splitkeep_views()
  for _, keep in ipairs({ "topline", "screen" }) do
    split_roundtrip(
      false,
      { "plain", "focus", "throw", "move", "scroll", "resize", "nested" },
      { keep = keep }
    )
    split_roundtrip(
      true,
      { "stay", "return", "throw", "move", "scroll", "resize" },
      { keep = keep }
    )
  end
end

function cases.splitkeep_single_window()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, keep in ipairs({ "topline", "screen" }) do
      for _, notify in ipairs({ false, true }) do
        for _, route in ipairs({ "plain", "move", "scroll", "edit", "throw", "background" }) do
          ui.exec(
            [[
            local keep, notify, route = ...
            local api = vim.api
            vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight,vim.o.splitkeep=2,0,4,keep
            local w=api.nvim_get_current_win()
            api.nvim_buf_set_lines(0,0,-1,false,vim.fn["repeat"]({"line"},100))
            vim.fn.winrestview({lnum=40,topline=38})
            vim.cmd("redraw!")
            if route=="background" then vim.cmd.tabnew() end
            local host=api.nvim_get_current_win()
            local ok,err=pcall(require("devon.testing").with_size,40,route=="scroll" and 20 or 3,function()
              if route=="edit" then api.nvim_buf_set_lines(0,0,-1,false,{"edited"})
              elseif route=="move" then api.nvim_win_set_cursor(w,{60,0})
              elseif route=="scroll" then vim.fn.winrestview({lnum=40,topline=37})
              elseif route=="throw" then error("single failure",0) end
            end,{notify=notify})
            assert(ok==(route~="throw") and (ok or err=="single failure"),err)
            assert(vim.o.splitkeep==keep and api.nvim_get_current_win()==host)
            if host~=w then vim.cmd.tabclose() end
            vim.cmd("redraw!")
            local view=vim.fn.winsaveview()
            local line,top=40,38
            if route=="edit" then
              assert(api.nvim_get_current_line()=="edited")
              line,top=1,1
            elseif route=="move" then line,top=60,view.topline
            elseif route=="scroll" then top=37 end
            assert(api.nvim_get_current_win()==w and view.lnum==line and view.topline==top,
              keep.." "..route.." "..vim.inspect(view))
          ]],
            keep,
            notify,
            route
          )
        end
      end
    end
  end, { width = 80, height = 24 })
end

function cases.borrowed_size_changes_page()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, route in ipairs({ "leave", "throw", "restore" }) do
      ui.exec(
        [[
        local route=...
        local api,resize=vim.api,require("devon.testing").with_size
        vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight=2,0,4
        local host=api.nvim_get_current_win()
        vim.cmd.tabnew()
        local target=api.nvim_get_current_win()
        vim.o.cmdheight=4
        vim.cmd.tabnew()
        local other=api.nvim_get_current_win()
        vim.o.cmdheight=4
        api.nvim_set_current_win(host)
        local hook=debug.gethook()
        local id=api.nvim_create_autocmd("VimResized",{callback=function()
          if route=="restore" and vim.o.lines==24 then
            api.nvim_set_current_win(host)
            vim.o.cmdheight=5
            api.nvim_set_current_win(target)
          end
        end})
        local ok,err=pcall(api.nvim_win_call,target,function()
          resize(40,3,function()
            vim.o.cmdheight=1
            if route~="restore" then
              api.nvim_set_current_win(other)
              vim.o.cmdheight=0
            end
            if route=="throw" then error("leave failed",0) end
          end)
        end)
        local height=vim.o.cmdheight
        api.nvim_del_autocmd(id)
        assert(ok==(route~="throw") and (ok or tostring(err):find("leave failed",1,true)),err)
        local expected=route=="restore" and 5 or 4
        assert(height==expected and api.nvim_win_get_height(host)==23-expected,route.." height "..height)
        assert(api.nvim_get_current_win()==host and debug.gethook()==hook)
        assert(vim.fn.tabpagenr("#")==(route=="restore" and 1 or 2))
        api.nvim_set_current_win(target)
        assert(vim.o.cmdheight==1)
        api.nvim_set_current_win(other)
        assert(vim.o.cmdheight==(route=="restore" and 4 or 0))
        api.nvim_set_current_win(host)
        assert(vim.o.cmdheight==expected)
        vim.cmd.tabonly()
      ]],
        route
      )
    end
  end, { width = 80, height = 24 })
end

function cases.previous_page_after_size()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, route in ipairs({ "control", "close", "empty", "throw", "valid", "borrow" }) do
      for _, lines in ipairs({ 14, 3, 6 }) do
        for _, notify in ipairs({ false, true }) do
          ui.exec(
            [[
            local route,lines,notify=...
            local api,resize=vim.api,require("devon.testing").with_size
            vim.o.laststatus,vim.o.showtabline,vim.o.cmdheight=2,0,4
            local a=api.nvim_get_current_win()
            vim.cmd.tabnew()
            vim.o.cmdheight=4
            local b=api.nvim_get_current_win()
            local valid=route=="valid"
            if not valid then
              vim.cmd.tabnew()
              vim.o.cmdheight=4
              if route~="close" and route~="throw" then vim.cmd.tabclose() end
            end
            if lines==6 then
              vim.o.showtabline=1
              vim.wo[b].winbar="Title"
            end
            local count=0
            local observer=api.nvim_create_autocmd("VimResized",{callback=function() count=count+1 end})
            local function body()
              if route=="close" or route=="throw" then vim.cmd.tabclose() end
              if route=="borrow" then vim.o.cmdheight=1 end
              if route=="throw" then error("body error",0) end
            end
            local function run() resize(40,lines,body,{notify=notify}) end
            if route=="borrow" then api.nvim_win_call(a,run)
            elseif route~="control" then
              local ok,err=pcall(run)
              assert(ok==(route~="throw") and (ok or err=="body error"),err)
            end
            api.nvim_del_autocmd(observer)
            assert(count==(notify and route~="control" and 2 or 0))
            assert(#api.nvim_list_tabpages()==2 and #api.nvim_list_wins()==2)
            assert(api.nvim_get_current_win()==b and vim.o.cmdheight==4)
            local previous=vim.fn.tabpagenr("#")
            local moved=pcall(vim.cmd,"tabnext #")
            assert(previous==(valid and 1 or 0) and moved==valid and
              api.nvim_get_current_win()==(valid and a or b),route.." #="..previous)
            api.nvim_set_current_win(a)
            assert(vim.o.cmdheight==(route=="borrow" and 1 or 4))
            vim.cmd.tabonly()
          ]],
            route,
            lines,
            notify
          )
        end
      end
    end
  end, { width = 80, height = 24 })
end

function cases.attached_clamped_pages()
  local attached = dofile(fn.fnamemodify(arg[0], ":p:h") .. "/helpers/attached_ui.lua")
  attached.run(function(ui)
    for _, notify in ipairs({ false, true }) do
      for _, route in ipairs({
        "stay",
        "switch",
        "throw",
        "close",
        "write",
        "nested",
        "mixed",
        "control",
      }) do
        ui.exec(
          [[
          local route, notify = ...
          local api, resize = vim.api, require("devon.testing").with_size
          vim.o.laststatus, vim.o.showtabline = 2, 0
          local first = api.nvim_get_current_tabpage()
          local mixed = route == "mixed"
          vim.o.cmdheight = mixed and 5 or 4
          vim.cmd.tabnew()
          local second = api.nvim_get_current_tabpage()
          vim.o.cmdheight = mixed and 2 or 4
          local count, focus, previous = 0
          local id = api.nvim_create_autocmd("VimResized", { callback = function() count = count + 1 end })
          local ok, err = pcall(resize, 40, mixed and 5 or (route == "control" and 20 or 3), function()
            if route == "close" then
              vim.cmd.tabclose()
            elseif route ~= "stay" then
              api.nvim_set_current_tabpage(first)
              local function write() vim.o.cmdheight = vim.o.cmdheight end
              if route == "write" then write() end
              if route == "nested" then resize(44, 3, write, { notify = false }) end
            end
            focus, previous = api.nvim_get_current_win(), vim.fn.tabpagenr("#")
            if route == "throw" then error("body error", 0) end
          end, { notify = notify })
          api.nvim_del_autocmd(id)
          assert(ok or (route == "throw" and err == "body error"), err)
          assert(ok == (route ~= "throw") and count == (notify and 2 or 0), route)
          assert(vim.o.columns == 80 and vim.o.lines == 24)
          assert(focus == api.nvim_get_current_win() and previous == vim.fn.tabpagenr("#"), route)
          api.nvim_set_current_tabpage(first)
          local expected = (route == "nested" or route == "write") and 1 or (mixed and 5 or 4)
          assert(vim.o.cmdheight == expected, route .. " first height " .. vim.o.cmdheight)
          if route ~= "close" then
            api.nvim_set_current_tabpage(second)
            assert(vim.o.cmdheight == (mixed and 2 or 4), route .. " second height " .. vim.o.cmdheight)
            vim.cmd.tabclose()
          end
        ]],
          route,
          notify
        )
      end
    end
  end, { width = 80, height = 24 })
end

function cases.size_tab_closed()
  local with_size = require("devon.testing").with_size
  local cols, rows = vim.o.columns, vim.o.lines
  vim.o.cmdheight = 2
  local kept = api.nvim_get_current_tabpage()
  vim.cmd.tabnew()
  vim.o.cmdheight = 4
  with_size(60, 12, function()
    vim.cmd.tabclose()
    assert(api.nvim_get_current_tabpage() == kept)
    vim.o.cmdheight = 3
  end, { notify = false })
  expect({ cols, rows, 3 }, { vim.o.columns, vim.o.lines, vim.o.cmdheight }, "surviving page")
end

function cases.buffer_extmarks_and_autocmd_snapshots()
  local testing = require("devon.testing")
  require("devon").setup()
  local bufnr, ns = api.nvim_create_buf(false, true), api.nvim_create_namespace("")
  local lines = { "B界c", "later row" }
  api.nvim_buf_set_lines(bufnr, 0, -1, true, lines)
  expect(lines, testing.buffer_lines(bufnr), "buffer snapshot preserves live lines")

  -- Insert late rows and columns first so IDs and positions sort differently.
  api.nvim_buf_set_extmark(bufnr, ns, 1, 1, { end_col = 5, hl_group = "DevonKey", priority = 95 })
  api.nvim_buf_set_extmark(bufnr, ns, 0, 4, {
    end_col = 5,
    hl_group = { "DevonDim", "DevonAccent" },
    priority = 4096,
  })
  api.nvim_buf_set_extmark(bufnr, ns, 0, 1, { end_col = 4, hl_group = "DevonInfo", priority = 80 })
  local marks = testing.extmarks(bufnr, ns)
  expect({
    { row = 0, start_col = 1, end_col = 4, hl_group = "DevonInfo", priority = 80 },
    { row = 0, start_col = 4, end_col = 5, hl_group = "DevonAccent", priority = 4096 },
    { row = 1, start_col = 1, end_col = 5, hl_group = "DevonKey", priority = 95 },
  }, marks, "extmarks are sorted by row and byte column and show the last stacked group")
  expect(marks, testing.extmarks(bufnr, ns), "repeated extmark snapshots agree")

  local function coincident_marks(groups)
    local tie_ns = api.nvim_create_namespace("")
    for _, group in ipairs(groups) do
      api.nvim_buf_set_extmark(
        bufnr,
        tie_ns,
        0,
        1,
        { end_col = 4, hl_group = group, priority = 80 }
      )
    end
    return testing.extmarks(bufnr, tie_ns)
  end
  local coincident = coincident_marks({ "DevonAccent", "DevonInfo" })
  expect({
    { row = 0, start_col = 1, end_col = 4, hl_group = "DevonAccent", priority = 80 },
    { row = 0, start_col = 1, end_col = 4, hl_group = "DevonInfo", priority = 80 },
  }, coincident, "coincident extmarks sort by highlight group")
  expect(
    coincident,
    coincident_marks({ "DevonInfo", "DevonAccent" }),
    "coincident extmark order is independent of insertion IDs"
  )

  local function nil_vs_zero_end_col(first_is_point)
    local edge_ns = api.nvim_create_namespace("")
    local specs = first_is_point
        and {
          { hl_group = "Comment" },
          { end_row = 1, end_col = 0, hl_group = "Comment" },
        }
      or {
        { end_row = 1, end_col = 0, hl_group = "Comment" },
        { hl_group = "Comment" },
      }
    for _, opts in ipairs(specs) do
      api.nvim_buf_set_extmark(bufnr, edge_ns, 0, 1, opts)
    end
    return testing.extmarks(bufnr, edge_ns)
  end
  local end_col_marks = nil_vs_zero_end_col(true)
  expect({
    { row = 0, start_col = 1, hl_group = "Comment", priority = 4096 },
    { row = 0, start_col = 1, end_col = 0, hl_group = "Comment", priority = 4096 },
  }, end_col_marks, "missing end_col sorts distinctly before zero end_col")
  expect(
    end_col_marks,
    nil_vs_zero_end_col(false),
    "missing vs zero end_col order is independent of insertion IDs"
  )

  local function nil_vs_zero_priority(first_is_unset)
    local prio_ns = api.nvim_create_namespace("")
    local plain = { end_col = 4 }
    -- Virtual text makes Neovim report priority and keeps hl_group nil in the snapshot.
    local decorated = { end_col = 4, priority = 0, virt_text = { { "x" } } }
    local specs = first_is_unset and { plain, decorated } or { decorated, plain }
    for _, opts in ipairs(specs) do
      api.nvim_buf_set_extmark(bufnr, prio_ns, 0, 1, opts)
    end
    return testing.extmarks(bufnr, prio_ns)
  end
  local priority_marks = nil_vs_zero_priority(true)
  expect({
    { row = 0, start_col = 1, end_col = 4 },
    { row = 0, start_col = 1, end_col = 4, priority = 0 },
  }, priority_marks, "missing priority sorts distinctly before priority zero")
  expect(
    priority_marks,
    nil_vs_zero_priority(false),
    "missing vs zero priority order is independent of insertion IDs"
  )

  local before = #api.nvim_get_autocmds({})
  local filter = { event = "BufEnter", buffer = bufnr }
  expect(before, testing.count_autocmds(), "native autocmd count")
  expect(0, testing.count_autocmds(filter), "buffer has no matching autocmds")
  local id = api.nvim_create_autocmd("BufEnter", { buffer = bufnr, callback = function() end })
  expect(before + 1, testing.count_autocmds(), "autocmd snapshot includes new autocmd")
  expect(1, testing.count_autocmds(filter), "autocmd snapshot honors the buffer and event filter")
  api.nvim_del_autocmd(id)
  expect(before, testing.count_autocmds(), "autocmd count returns to baseline")
  api.nvim_buf_delete(bufnr, { force = true })
end

-- vim.wait may create unrelated handles. Inspect the lifetime of each handle
-- acquired by this call even when the callback throws or delivery times out.
local function checked_fast_event(callback, opts)
  local uv = vim.uv
  local new_async, new_check = uv.new_async, uv.new_check
  local handles = {}
  local function track(new)
    return function(...)
      local handle = assert(new(...))
      handles[#handles + 1] = handle
      return handle
    end
  end
  uv.new_async, uv.new_check = track(new_async), track(new_check)
  local ok, err = pcall(require("devon.testing").run_fast_event, callback, opts)
  uv.new_async, uv.new_check = new_async, new_check
  assert(#handles > 0, "no fast event observed")
  for _, h in ipairs(handles) do
    assert(h:is_closing(), "fast event left an owned handle open")
  end
  if not ok then
    error(err, 0)
  end
end

function cases.fast_event_delivery_and_cleanup()
  local guard = require("devon").guard
  local deliveries = {}
  checked_fast_event(function()
    expect(true, vim.in_fast_event(), "run_fast_event enters a genuine fast event")
    guard.schedule(function()
      deliveries[#deliveries + 1] = vim.in_fast_event()
    end)
    expect({}, deliveries, "guard defers delivery until the fast event ends")
  end)
  assert(
    vim.wait(2000, function()
      return #deliveries > 0
    end, 1),
    "fast event did not reach the main loop"
  )
  expect({ false }, deliveries, "main-loop delivery runs once outside fast events")

  local ok, err = pcall(checked_fast_event, function()
    error("fast-boom")
  end)
  expect(false, ok, "run_fast_event propagates callback errors")
  contains(tostring(err), "fast-boom", "run_fast_event error")
end

function cases.fast_event_timeout_cleanup()
  local new_async = vim.uv.new_async
  local reached_late_send = false
  vim.uv.new_async = function(callback)
    local handle = assert(new_async(callback))
    return {
      send = function()
        -- The fast-only wait cannot deliver a send queued on the main loop.
        vim.schedule(function()
          reached_late_send = true
          if not handle:is_closing() then
            assert(handle:send())
          end
        end)
        return 0
      end,
      is_closing = function()
        return handle:is_closing()
      end,
      close = function()
        handle:close()
      end,
    }
  end
  local deliveries = 0
  local ok, err = pcall(checked_fast_event, function()
    deliveries = deliveries + 1
  end, { timeout_ms = 5 })
  vim.uv.new_async = new_async

  expect(false, ok, "run_fast_event propagates a timeout")
  contains(tostring(err), "timed out waiting for a fast event", "run_fast_event timeout")
  assert(
    vim.wait(2000, function()
      return reached_late_send
    end, 1),
    "timed-out call left a pending send"
  )
  vim.wait(20, function()
    return deliveries > 0
  end, 1)
  expect(0, deliveries, "timed-out callback has no late deliveries")
end

function cases.preview_widget_buffer_round_trip()
  local devon, testing = require("devon"), require("devon.testing")
  local user_win = api.nvim_get_current_win()
  local user_buf = api.nvim_create_buf(true, false)
  api.nvim_win_set_buf(user_win, user_buf)
  local opts = vim.bo[user_buf]
  opts.filetype, opts.shiftwidth, opts.tabstop = "lua", 4, 4
  local lines = {}
  for row = 1, 60 do
    lines[row] = ("-- caller source row %02d"):format(row)
  end
  opts.undolevels = -1
  api.nvim_buf_set_lines(user_buf, 0, -1, true, lines)
  opts.undolevels = 100
  vim.cmd.normal({ args = { "ggA -- user edit" }, bang = true })
  vim.wo[user_win].foldmethod = "manual"
  vim.cmd("55,58fold")
  vim.cmd.normal({ args = { "gg" }, bang = true })
  -- Only the preview can display the caller's text in the layout tab.
  -- Create the tab before simulating a resize so its window fits the native headless grid.
  vim.cmd.tabnew()

  testing.with_size(120, 40, function()
    local ns = api.nvim_create_namespace("")
    api.nvim_buf_set_extmark(user_buf, ns, 0, 0, { end_col = 2, hl_group = "Comment" })
    local function caller_state()
      assert(api.nvim_buf_is_valid(user_buf), "caller buffer remains valid")
      expect(user_buf, api.nvim_win_get_buf(user_win), "caller window retains its buffer")
      return {
        lines = api.nvim_buf_get_lines(user_buf, 0, -1, true),
        changedtick = api.nvim_buf_get_changedtick(user_buf),
        extmarks = api.nvim_buf_get_extmarks(user_buf, ns, 0, -1, { details = true }),
        filetype = opts.filetype,
        shiftwidth = opts.shiftwidth,
        tabstop = opts.tabstop,
        modifiable = opts.modifiable,
        undolevels = opts.undolevels,
        window = api.nvim_win_call(user_win, function()
          local undo = fn.undotree()
          return {
            undo_seq = undo.seq_cur,
            undo_entries = undo.entries,
            foldmethod = vim.wo.foldmethod,
            closed_fold = { fn.foldclosed(55), fn.foldclosedend(55) },
            view = fn.winsaveview(),
          }
        end),
      }
    end
    local before = caller_state()
    contains(before.lines[1], "-- user edit", "caller made a real edit before the borrow")
    assert(before.window.undo_seq > 0, "caller has undo history before the borrow")
    expect({ 55, 58 }, before.window.closed_fold, "caller has a closed manual fold")
    expect(nil, devon.buf.record(user_buf), "caller starts with no Devon attachment")

    local layout = devon.layout.new({
      mode = "float",
      border = "none",
      height = 8,
      panes = {
        { name = "primary", title = "Items" },
        { name = "detail", title = "Preview panel", role = "detail" },
      },
    })
    local pane = layout:pane("detail")
    local primary_buf, owned_buf = layout:pane("primary"):bufnr(), pane:bufnr()
    local placeholder = "Select an item to preview"
    local widget, attached = {}, {}
    local destroyed = 0
    function widget:attach(ctx)
      expect("detail", ctx.pane, "widget mounts in the detail pane")
      expect(ctx.bufnr, api.nvim_win_get_buf(ctx.winid), "widget receives the live buffer binding")
      attached[#attached + 1] = ctx.bufnr
      if ctx.bufnr == owned_buf then
        local token = devon.buf.attach(owned_buf, "owned_display", { ns = ns })
        ctx.on_dispose(function()
          devon.buf.detach(owned_buf, token)
        end)
        devon.render.apply(owned_buf, ns, doc(placeholder))
      end
    end
    function widget:detach() end
    function widget:destroy()
      destroyed = destroyed + 1
    end
    function widget:show_source()
      assert(pane:set_buf(user_buf, { attachment = "borrowed_readonly" }), "borrowed swap succeeds")
    end
    function widget:scroll(delta)
      pane:scroll(delta)
    end
    function widget:show_placeholder()
      assert(pane:set_buf(owned_buf, { attachment = "owned_display" }), "owned swap succeeds")
    end

    pane:mount(widget)
    pane:set_chrome("right", { { "Scroll preview", "DevonKey" } })
    assert(layout:open(), "preview layout opens")
    local primary_win = assert(layout:winid("primary"))
    local detail_win = assert(pane:winid())
    local function expect_owned_preview(stage)
      expect(owned_buf, pane:bufnr(), stage .. " pane reports its scratch buffer")
      expect(
        owned_buf,
        api.nvim_win_get_buf(detail_win),
        stage .. " window shows the scratch buffer"
      )
      expect(true, vim.wo[detail_win].winfixbuf, stage .. " scratch buffer is pinned")
      local screen = screen_text(testing.grid())
      contains(screen, placeholder, stage .. " placeholder cells")
      contains(screen, "Preview panel", stage .. " winbar title cells")
      contains(screen, "Scroll preview", stage .. " winbar hint cells")
      contains(vim.wo[detail_win].winhighlight, "FloatTitle:DevonTitle", stage .. " focus styling")
    end
    expect_owned_preview("initial owned preview")
    local owned_winbar, owned_focus = vim.wo[detail_win].winbar, vim.wo[detail_win].winhighlight
    expect(primary_win, api.nvim_get_current_win(), "primary has focus before borrowing")

    widget:show_source()
    expect(primary_win, api.nvim_get_current_win(), "the borrowed swap preserves primary focus")
    expect(user_buf, pane:bufnr(), "pane reports the borrowed buffer")
    expect(
      user_buf,
      api.nvim_win_get_buf(detail_win),
      "the detail window shows the borrowed buffer"
    )
    expect("borrowed_readonly", devon.buf.record(user_buf).mode, "borrowed ownership mode")
    expect(false, vim.wo[detail_win].winfixbuf, "borrowed code releases Devon's window pin")
    expect("", vim.wo[detail_win].winhighlight, "borrowed code releases Devon's focus styling")

    local autocmds_before = testing.count_autocmds()
    local ok, err = pcall(devon.render.apply, user_buf, ns, doc("Attempted overwrite"))
    expect(false, ok, "rendering into a borrowed buffer is refused")
    contains(tostring(err), "does not allow render text writes", "borrowed render error")
    expect(autocmds_before, testing.count_autocmds(), "refused render adds no autocmds")
    expect(before, caller_state(), "borrowing and refused render preserve caller state")

    local borrowed_screen = screen_text(testing.grid())
    local first = api.nvim_win_call(detail_win, fn.winsaveview).topline
    expect(1, first, "borrowed preview initially starts at the first line")
    contains(borrowed_screen, before.lines[first], "initial borrowed text cells")
    widget:scroll(20)
    expect(primary_win, api.nvim_get_current_win(), "remote scrolling preserves primary focus")
    local scrolled_screen = screen_text(testing.grid())
    local scrolled = api.nvim_win_call(detail_win, fn.winsaveview).topline
    assert(scrolled > first, "remote scroll advances the preview topline")
    contains(scrolled_screen, before.lines[scrolled], "scrolled preview text cells")
    assert(not scrolled_screen:find(before.lines[first], 1, true), "first line scrolls out of view")
    expect(before, caller_state(), "remote scroll preserves the caller's buffer and view")

    widget:show_placeholder()
    expect(nil, devon.buf.record(user_buf), "restoring the owned binding releases the borrow")
    expect(before, caller_state(), "restoring the owned binding preserves caller state")
    expect_owned_preview("restored owned preview")
    expect(owned_winbar, vim.wo[detail_win].winbar, "owned winbar is restored")
    expect(owned_focus, vim.wo[detail_win].winhighlight, "owned focus styling is restored")
    expect(primary_win, api.nvim_get_current_win(), "the owned swap preserves primary focus")
    expect(
      { owned_buf, user_buf, owned_buf },
      attached,
      "widget receives all three buffer bindings"
    )

    layout:destroy()
    expect(1, destroyed, "layout destroys the preview widget once")
    expect(false, api.nvim_buf_is_valid(primary_buf), "destroy deletes the primary scratch buffer")
    expect(false, api.nvim_buf_is_valid(owned_buf), "destroy deletes the preview scratch buffer")
    expect(nil, devon.buf.record(user_buf), "destroy leaves no caller attachment")
    expect(before, caller_state(), "destroy preserves the caller's buffer and view")
  end)
end

function cases.level_one_widget_screens()
  local ui = require("devon")
  for _, size in ipairs({
    { 40, 12 },
    { 60, 20 },
    { 80, 24 },
    { 70, 55 },
    { 120, 40 },
    { 220, 65 },
    {
      320,
      80,
    },
  }) do
    ui.testing.with_size(size[1], size[2], function()
      local layout = ui.layout.new({ mode = "float", panes = { { name = "data" } } })
      assert(layout:open())
      local pane = layout:pane("data")
      local rows = ui.table.new({ columns = { { id = "name", title = "Name" } } })
      pane:mount(rows)
      rows:render({ { id = "job", cells = { name = "Build 42" } } })
      contains(screen_text(ui.testing.grid()), "Build 42", "table cells")
      local tree = ui.tree.new()
      pane:mount(tree)
      tree:render({
        {
          id = "root",
          label = "Build targets",
          expanded = true,
          children = {
            { id = "unix", label = "Unix" },
          },
        },
      })
      local grid = screen_text(ui.testing.grid())
      contains(grid, "Build targets", "tree branch")
      contains(grid, "Unix", "tree child")
      local dialog = ui.confirm(
        { title = "Publish build?", message = "Send build 42" },
        function(confirmed)
          expect(false, confirmed, "closed confirm outcome")
        end
      )
      local modal = screen_text(ui.testing.grid())
      contains(modal, "Send build 42", "confirm message")
      contains(modal, "Cancel", "confirm choice")
      dialog:close()
      layout:destroy()
      rows:destroy()
    end)
  end
end

local helpers = fn.fnamemodify(arg[0], ":p:h") .. "/helpers/"
dofile(helpers .. "telemetry_grid.lua")(cases)
dofile(helpers .. "zoom_grid.lua")(cases)
dofile(helpers .. "follow.lua")(cases, "display")

if arg[1] then
  vim.o.runtimepath = assert(arg[2], "child runtimepath required")
  vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 0, 0, 1
  assert(cases[arg[1]], "unknown contract case " .. arg[1])()
  return
end

local script = fn.fnamemodify(arg[0], ":p")
local names = vim.tbl_keys(cases)
table.sort(names)
local failures = {}
for _, name in ipairs(names) do
  -- Start with clean highlights, windows and event-loop handles in each case.
  local result = vim
    .system({
      vim.v.progpath,
      "--headless",
      "-u",
      "NONE",
      "-i",
      "NONE",
      "-n",
      "--noplugin",
      "-l",
      script,
      name,
      vim.o.runtimepath,
    }, { text = true, timeout = 10000 })
    :wait()
  if result.code ~= 0 or result.signal ~= 0 then
    failures[#failures + 1] = ("%s (exit %d, signal %d)\n%s%s"):format(
      name,
      result.code,
      result.signal,
      result.stdout or "",
      result.stderr or ""
    )
  end
end
assert(#failures == 0, "\n" .. table.concat(failures, "\n"))
