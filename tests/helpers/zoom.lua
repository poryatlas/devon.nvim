local api = vim.api
local M = {}
local function constructor()
  local ui = require("devon")
  return assert(ui.layout.new)
end

function M.new(mode, opts)
  local root = {
    direction = "horizontal",
    children = {
      { name = "routes", title = "Routes" },
      {
        direction = "vertical",
        children = { { name = "detail", title = "Detail" }, { name = "log", title = "Log" } },
      },
    },
  }
  return constructor()(vim.tbl_extend("force", { mode = mode, root = root }, opts or {}))
end

function M.cases(cases, grid, resize, expect)
  function cases.zoom_invalid_root()
    local new = constructor()
    local a, b, c, d = { name = "a" }, { name = "b" }, { name = "c" }, { name = "d" }
    local function box(...)
      return { direction = "vertical", children = { ... } }
    end
    local loop, shared = box(a), box(b, c)
    loop.children[2] = loop
    local buffers = api.nvim_list_bufs()
    local windows = api.nvim_list_wins()
    for _, spec in ipairs({
      { root = false },
      { root = a },
      { root = box(a, b), panes = { a } },
      { root = box() },
      { root = box(a) },
      { root = box(a, { name = "a" }) },
      { root = loop },
      { root = box(shared, shared) },
      { root = box(a, b, c, d) },
      { panes = { a, b, c, d } },
      { root = { direction = "auto", children = { a, b } } },
      { root = box(a, { name = "b", children = { b, c }, direction = "vertical" }) },
    }) do
      assert(not pcall(new, spec))
      expect(buffers, api.nvim_list_bufs(), "invalid root allocates no buffers")
      expect(windows, api.nvim_list_wins(), "invalid root allocates no windows")
    end
    for count = 1, 3 do
      local form = new({ panes = vim.list_slice({ a, b, c }, 1, count) })
      assert(form:open() and form:toggle_zoom() and form:toggle_zoom())
      form:destroy()
    end
  end

  function cases.zoom_breakpoints()
    for _, mode in ipairs({ "float", "split" }) do
      for _, width in ipairs({ 95, 96, 99, 100 }) do
        grid(120, 40)
        local form = M.new(mode)
        assert(form:open())
        expect("horizontal", form:orientation(), "initial")
        assert(not form:toggle_zoom("missing"))
        assert(form:toggle_zoom("detail"))
        resize(width, 50)
        assert(form:toggle_zoom())
        expect(
          width >= 96 and "horizontal" or "vertical",
          form:orientation(),
          mode .. " restored " .. width
        )
        resize(70, 50)
        expect("vertical", form:orientation(), "narrow")
        resize(width, 50)
        expect(
          width >= 100 and "horizontal" or "vertical",
          form:orientation(),
          mode .. " expanded " .. width
        )
        form:destroy()
      end
    end
  end

  function cases.zoom_nested_first()
    for _, mode in ipairs({ "float", "split" }) do
      grid(120, 40)
      local form = M.new(mode, {
        root = {
          direction = "horizontal",
          children = {
            { direction = "vertical", children = { { name = "first" }, { name = "second" } } },
            { name = "third", size = 24 },
          },
        },
      })
      assert(form:open())
      local function pos(key)
        return api.nvim_win_get_position(form:winid(key))
      end
      expect(pos("first")[2], pos("second")[2], "stacked pair")
      assert(pos("first")[1] < pos("second")[1] and pos("second")[2] < pos("third")[2])
      expect(24, api.nvim_win_get_width(form:winid("third")), "last pane size")
      assert(form:toggle_zoom() and form:cycle_pane())
      expect(form:winid("second"), api.nvim_get_current_win(), "depth-first cycle")
      assert(form:toggle_zoom() and form:winid("first"))
      form:destroy()
    end
  end

  function cases.zoom_fixed()
    local root = { direction = "vertical", children = {} }
    for _, key in ipairs({ "a", "b", "c" }) do
      table.insert(root.children, { name = key, size = { min = 5 } })
    end
    for _, mode in ipairs({ "float", "split" }) do
      for _, orientation in ipairs({ "auto", "vertical" }) do
        grid(120, 13)
        local form = M.new(mode, { root = root, orientation = orientation })
        assert(form:open())
        expect(
          orientation == "auto" and "horizontal" or "vertical",
          form:orientation(),
          "fixed vertical clamps"
        )
        for _, key in ipairs({ "a", "b", "c" }) do
          local id = assert(form:winid(key))
          assert(api.nvim_win_get_height(id) > 0 and api.nvim_win_get_width(id) > 0)
        end
        form:destroy()
      end
      local host = grid(120, 12)
      local form = M.new(mode, { root = root, orientation = "vertical" })
      local style = require("devon.style")
      local editor_rect = style._editor_rect
      style._editor_rect = function(...)
        local rect = editor_rect(...)
        rect.height = 2
        return rect
      end
      local ok, opened = pcall(form.open, form)
      style._editor_rect = editor_rect
      assert(ok and not opened)
      expect({ host }, api.nvim_list_wins(), "unsafe fixed orientation")
      form:destroy()
    end
  end

  function cases.zoom_geometry()
    for _, mode in ipairs({ "float", "split" }) do
      for _, size in ipairs({
        { 40, 12 },
        { 60, 20 },
        { 80, 24 },
        { 70, 55 },
        { 120, 40 },
        {
          220,
          65,
        },
        {
          320,
          80,
        },
      }) do
        local host = grid(size[1], size[2])
        local form = M.new(mode)
        assert(form:open())
        local orientation = form:orientation()
        local names = { "routes", "detail", "log" }
        for i, name in ipairs(names) do
          assert(form:switch_pane(name))
          local id = assert(form:winid(name))
          expect(id, api.nvim_get_current_win(), "switch focuses " .. name)
          assert(api.nvim_win_get_width(id) > 0 and api.nvim_win_get_height(id) > 0)
          if orientation ~= "single" and i > 1 then
            local a, b =
              api.nvim_win_get_position(form:winid(names[i - 1])), api.nvim_win_get_position(id)
            if orientation == "horizontal" and i == 2 then
              assert(a[2] < b[2])
            else
              assert(a[1] < b[1])
            end
          end
        end
        form:destroy()
        expect({ host }, api.nvim_list_wins(), "geometry cleanup")
      end
    end
  end

  function cases.zoom_views()
    for _, mode in ipairs({ "float", "split" }) do
      local host = grid(120, 40)
      local rows = {}
      for i = 1, 120 do
        rows[i] = { id = tostring(i), cells = { value = "row " .. i } }
      end
      local widget = require("devon").table.new({
        show_header = false,
        columns = { { id = "value", title = "Value" } },
      })
      widget:render(rows)
      local form = M.new(mode)
      form:pane("routes"):mount(widget)
      assert(form:open())
      local function selected(id)
        assert(
          vim.wait(1000, function()
            return widget:current_id(form:winid("routes")) == id
          end, 1),
          "expected selection " .. id
        )
      end
      selected("1")
      vim.fn.winrestview({ lnum = 48, topline = 42 })
      assert(form:toggle_zoom("detail"))
      table.insert(rows, 1, { id = "extra", cells = { value = "extra" } })
      widget:render(rows)
      assert(form:toggle_zoom("log") and form:toggle_zoom())
      selected("48")
      expect(6, vim.fn.line(".") - vim.fn.line("w0"), "route viewport")
      assert(form:toggle_zoom() and widget:select_by_id("50"))
      assert(form:toggle_zoom("detail") and form:toggle_zoom())
      selected("50")
      api.nvim_set_current_win(host)
      assert(form:toggle_zoom("detail") and form:toggle_zoom())
      expect(host, api.nvim_get_current_win(), "focus stays outside the layout")
      form:destroy()
    end
  end

  function cases.zoom_committed_listener_error()
    for _, mode in ipairs({ "float", "split" }) do
      grid(120, 40)
      local form = M.new(mode)
      assert(form:open())
      for _, direction in ipairs({ "single", "horizontal" }) do
        local remove = form:on("orientation", function()
          error("observer failed")
        end)
        local ok, err = pcall(form.toggle_zoom, form)
        remove()
        assert(not ok and tostring(err):find("observer failed", 1, true))
        expect(direction, form:orientation(), "observer errors follow commit")
      end
      form:destroy()
    end
  end

  function cases.zoom_enlarges()
    for _, mode in ipairs({ "float", "split" }) do
      grid(120, 40)
      local form = M.new(mode)
      assert(form:open())
      for _, name in ipairs({ "routes", "detail", "log" }) do
        local id = form:winid(name)
        local width, height = api.nvim_win_get_width(id), api.nvim_win_get_height(id)
        assert(form:toggle_zoom(name))
        expect(id, form:winid(name), "zoom keeps the target window")
        assert(api.nvim_win_get_width(id) > width, mode .. " enlarges " .. name)
        assert(api.nvim_win_get_height(id) >= height, mode .. " preserves height")
        assert(form:toggle_zoom())
      end
      form:destroy()
    end
  end

  function cases.zoom_focus_redirect()
    for _, mode in ipairs({ "float", "split" }) do
      local host = grid(120, 40)
      local redirect = false
      local form = M.new(mode, {
        on_pane_rebind = function(name, id)
          if redirect and name == "routes" then
            api.nvim_set_current_win(host)
          end
        end,
      })
      assert(form:open() and form:toggle_zoom("detail"))
      redirect = true
      assert(form:toggle_zoom())
      expect(host, api.nvim_get_current_win(), "user focus redirection wins")
      assert(form:focus("routes") and form:toggle_zoom("detail"))
      expect(host, api.nvim_get_current_win(), "redirect while hiding focused pane wins")
      assert(form:toggle_zoom())
      api.nvim_win_close(form:winid("log"), true)
      assert(not form:toggle_zoom("log") and not form:is_open())
      assert(vim.wait(500, function()
        return #api.nvim_list_wins() == 1
      end))
      form:destroy()
    end
  end

  function cases.zoom_split_axis()
    local host = grid(120, 50)
    vim.cmd("aboveleft 8split")
    local other = api.nvim_get_current_win()
    local height, width = api.nvim_win_get_height(other), api.nvim_win_get_width(other)
    api.nvim_set_current_win(host)
    local host_height = api.nvim_win_get_height(host)
    local form = M.new("split")
    assert(form:open())
    for _, name in ipairs({ "routes", "detail", "log" }) do
      assert(form:toggle_zoom(name) and form:toggle_zoom())
      expect(height, api.nvim_win_get_height(other), "unrelated split height")
      expect(width, api.nvim_win_get_width(other), "unrelated split width")
      expect(host_height, api.nvim_win_get_height(host), "host cross axis")
    end
    form:destroy()
  end

  function cases.zoom_split_restores_host()
    for _, equal in ipairs({ false, true }) do
      vim.o.equalalways = equal
      local host = grid(120, 40)
      local form = M.new("split", {
        root = {
          direction = "horizontal",
          children = {
            { name = "routes", size = 24 },
            { direction = "vertical", children = { { name = "detail" }, { name = "log" } } },
          },
        },
      })
      assert(form:open())
      local width = api.nvim_win_get_width(host)
      for _, name in ipairs({ "detail", "log", "routes" }) do
        assert(form:toggle_zoom(name) and form:toggle_zoom())
        expect(width, api.nvim_win_get_width(host), "restore host width after " .. name)
        expect(24, api.nvim_win_get_width(form:winid("routes")), "restore requested width")
      end
      form:destroy()
    end
  end

  function cases.zoom_split_adjacent()
    local function geometry(id)
      return {
        api.nvim_win_get_position(id),
        api.nvim_win_get_width(id),
        api.nvim_win_get_height(id),
      }
    end
    for _, equal in ipairs({ true, false }) do
      vim.o.equalalways = equal
      for _, horizontal in ipairs({ true, false }) do
        local axis = horizontal and "width" or "height"
        local direction = horizontal and "horizontal" or "vertical"
        local host = grid(120, 40)
        local other = api.nvim_open_win(0, false, {
          win = host,
          split = horizontal and "right" or "below",
          [axis] = horizontal and 20 or 8,
        })
        local original, adjacent = geometry(host), geometry(other)
        local form = M.new("split", {
          root = {
            direction = direction,
            children = {
              { name = "routes" },
              {
                direction = horizontal and "vertical" or "horizontal",
                children = { { name = "detail" }, { name = "log" } },
              },
            },
          },
        })
        assert(form:open())
        expect(adjacent, geometry(other), "adjacent split on open")
        local reduced = geometry(host)
        for _, name in ipairs({ "routes", "detail", "log" }) do
          assert(form:toggle_zoom(name))
          expect(adjacent, geometry(other), "adjacent split during zoom " .. name)
          assert(form:toggle_zoom())
          expect(direction, form:orientation(), "original orientation")
          expect(adjacent, geometry(other), "adjacent split on restore")
          expect(reduced, geometry(host), "host allocation on restore")
        end
        assert(form:toggle_zoom("detail") and form:toggle_zoom("log"))
        expect(adjacent, geometry(other), "adjacent split after changing zoom target")
        -- The user gives two cells back to the host while zoomed.
        if api.nvim_win_resize then
          api.nvim_win_resize(
            other,
            horizontal and 18 or -1,
            horizontal and -1 or 6,
            { anchor = horizontal and "right" or "bottom" }
          )
        elseif horizontal then
          api.nvim_win_set_width(other, 18)
        else
          api.nvim_win_set_height(other, 6)
        end
        adjacent = geometry(other)
        original[horizontal and 2 or 3] = original[horizontal and 2 or 3] + 2
        assert(form:toggle_zoom())
        expect(adjacent, geometry(other), "respect user resizing during zoom")
        form:destroy()
        expect(adjacent, geometry(other), "adjacent split on destroy")
        expect(original, geometry(host), "original host allocation")
      end
    end
  end

  function cases.zoom_split_outer_dividers()
    for _, side in ipairs({ "left", "right" }) do
      vim.o.equalalways = true
      local host = grid(120, 40)
      local near = api.nvim_open_win(0, false, { win = host, split = side, width = 20 })
      local far = api.nvim_open_win(0, false, { win = near, split = side, width = 8 })
      local form = M.new("split", { position = side })
      local function edges()
        return { api.nvim_win_get_width(near), api.nvim_win_get_width(far) }
      end
      local before = edges()
      assert(form:open() and form:toggle_zoom("routes"))
      expect(before, edges(), "equalization across multiple dividers")
      assert(form:toggle_zoom("detail"))
      form:destroy()
      expect(before, edges(), "close while zoomed")
      expect(99, api.nvim_win_get_width(host), "return space to the originating window")

      for _, size in ipairs({ { 120, 40, 20 }, { 160, 55, 30 } }) do
        host = grid(size[1], size[2])
        near = api.nvim_open_win(0, false, { win = host, split = side, width = size[3] })
        far = api.nvim_open_win(0, false, { win = near, split = side, width = size[3] })
        local function dividers()
          return { edges(), api.nvim_win_get_position(near), api.nvim_win_get_position(far) }
        end
        local original = api.nvim_win_get_width(host)
        before = dividers()
        form = M.new("split", { position = side == "left" and "right" or "left" })
        assert(form:open())
        expect(before, dividers(), "open opposite two neighbors")
        assert(form:toggle_zoom("detail"))
        expect(before, dividers(), "zoom opposite two neighbors")
        assert(form:toggle_zoom())
        expect(before, dividers(), "restore opposite two neighbors")
        form:destroy()
        expect(before, dividers(), "close opposite two neighbors")
        expect(original, api.nvim_win_get_width(host), "return opposite frame")
      end
    end
  end

  function cases.zoom_split_reversed_dividers()
    -- The inner neighbor can be too small to give the outer one all its
    -- columns back after equalization. Restore the divider across both.
    vim.o.equalalways = true
    for _, position in ipairs({ "left", "right" }) do
      for _, background in ipairs({ false, true }) do
        local host = grid(120, 40)
        local outer = api.nvim_open_win(0, false, { win = host, split = "right", width = 20 })
        local inner = api.nvim_open_win(0, false, { win = outer, split = "left", width = 20 })
        local function dividers()
          return {
            api.nvim_win_get_position(inner),
            api.nvim_win_get_width(inner),
            api.nvim_win_get_position(outer),
            api.nvim_win_get_width(outer),
          }
        end
        local original, before = api.nvim_win_get_width(host), dividers()
        local form = M.new("split", { position = position })
        assert(form:open())
        expect(before, dividers(), "reversed neighbors on open")
        local foreground
        if background then
          vim.cmd.tabnew()
          foreground = api.nvim_get_current_win()
        end
        for _, target in ipairs({ "detail", false }) do
          assert(form:toggle_zoom(target or nil))
          if background then
            expect(foreground, api.nvim_get_current_win(), "preserve foreground")
            -- Neovim recomputes background screen positions on tab entry.
            api.nvim_set_current_tabpage(api.nvim_win_get_tabpage(host))
          end
          expect(before, dividers(), "reversed neighbors during zoom and restore")
          if background then
            api.nvim_set_current_win(foreground)
          end
        end
        form:destroy()
        if background then
          expect(foreground, api.nvim_get_current_win(), "destroy preserves foreground")
          vim.cmd.tabclose()
        end
        expect(before, dividers(), "reversed neighbors on destroy")
        expect(original, api.nvim_win_get_width(host), "return full original width")
      end
    end
  end

  function cases.zoom_split_rollback_axis()
    for _, nested in ipairs({ false, true }) do
      for _, target in ipairs({ "routes", "detail" }) do
        grid(120, 40)
        local form = nested and M.new("split")
          or constructor()({
            mode = "split",
            panes = { { name = "routes" }, { name = "detail" } },
          })
        assert(form:open() and form:toggle_zoom(target))
        resize(70, 55)
        local id = form:winid(target)
        local before = vim.fn.winlayout()
        local open = api.nvim_open_win
        api.nvim_open_win = function()
          error("injected rotation failure")
        end
        local ok, err = pcall(form.toggle_zoom, form)
        api.nvim_open_win = open
        assert(not ok and tostring(err):find("injected rotation failure", 1, true))
        expect(before, vim.fn.winlayout(), "failed rotation preserves split axis and IDs")
        expect(id, api.nvim_get_current_win(), "failed rotation preserves focus")
        assert(form:toggle_zoom())
        expect("vertical", form:orientation(), "retry rotates")
        expect(id, form:winid(target), "retry retains the enlarged window")
        form:destroy()
      end
    end
  end

  function cases.zoom_rollback()
    for _, mode in ipairs({ "float", "split" }) do
      local host = grid(120, 40)
      local changes = {}
      local form = M.new(mode)
      form:on("orientation", function(direction)
        table.insert(changes, direction)
      end)
      local function fail(name, method)
        local open = api.nvim_open_win
        api.nvim_open_win = function(buf, ...)
          if buf == form:pane(name):bufnr() then
            error("injected " .. name)
          end
          return open(buf, ...)
        end
        local ok, err = pcall(method, form)
        api.nvim_open_win = open
        assert(not ok and tostring(err):find("injected " .. name, 1, true), tostring(err))
      end
      fail("log", form.open)
      expect({ host }, api.nvim_list_wins(), "initial failure")
      assert(form:open() and form:toggle_zoom())
      for _, name in ipairs({ "detail", "log" }) do
        local original = form:winid("routes")
        fail(name, form.toggle_zoom)
        expect(original, form:winid("routes"), "rollback preserves original view")
        expect(original, api.nvim_get_current_win(), "rollback keeps focus")
        assert(form:is_open() and form:winid("routes"))
        expect(2, #api.nvim_list_wins(), "single view remains")
        expect({ "horizontal", "single" }, changes, "failed reflow stays unpublished")
      end
      -- The native open succeeded, then the window engine rolled it back.
      -- This differs from a host closing the window within BufWinEnter.
      local create = api.nvim_create_augroup
      api.nvim_create_augroup = function(name, opts)
        local id = tonumber(name:match("^DevonWin(%d+)$"))
        if id and api.nvim_win_get_buf(id) == form:pane("log"):bufnr() then
          error("injected watcher failure")
        end
        return create(name, opts)
      end
      local ok, err = pcall(form.toggle_zoom, form)
      api.nvim_create_augroup = create
      assert(not ok and tostring(err):find("injected watcher failure", 1, true), tostring(err))
      assert(form:is_open() and form:winid("routes"))
      expect(2, #api.nvim_list_wins(), "watcher failure preserves the original pane")
      expect({ "horizontal", "single" }, changes, "internal teardown stays unpublished")
      assert(form:toggle_zoom())
      expect(4, #api.nvim_list_wins(), "retry")
      form:destroy()
      expect({ host }, api.nvim_list_wins(), "no leaks")
    end
  end
end

return M
