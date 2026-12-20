return function(cases)
  function cases.telemetry_grid()
    local ui, api = require("devon"), vim.api
    local new = ui.tree.new
    local tree = new({
      indent = 2,
      icons = { indent_guide = "| " },
      padding = 0,
      columns = {
        { id = "label", title = "Info", width = 12, priority = 0 },
        { id = "ms", title = "Latency", width = 6, priority = 2 },
      },
    })
    local roots = {}
    local list = roots
    for i = 0, 11 do
      local node = {
        id = tostring(i),
        label = "界" .. i,
        expanded = true,
        children = {},
        columns = {
          ms = "42ms",
          label = "info",
        },
      }
      list[1] = node
      list = node.children
    end
    tree:render(roots)
    local function win(row)
      return api.nvim_open_win(
        0,
        false,
        { relative = "editor", row = row, col = 0, width = 50, height = 5, border = "none" }
      )
    end
    local a, b = win(0), win(5)
    tree:mount(a)
    tree:mount(b)
    local function drain()
      assert(vim.wait(1000, function()
        return not tree.paint_pending
      end, 1))
    end
    drain()
    local buf = api.nvim_win_get_buf(a)
    local function line(i)
      return api.nvim_buf_get_lines(buf, i, i + 1, true)[1]
    end
    assert(tree:select_by_id("3", a))
    assert(tree:select_by_id("8", b))
    for _, size in ipairs({
      { 40, 12 },
      { 60, 20 },
      { 80, 24 },
      { 70, 55 },
      { 120, 40 },
      { 220, 65 },
      { 320, 80 },
    }) do
      ui.testing.with_size(size[1], size[2], function()
        local width = size[1] == 40 and 22 or size[1] - 10
        api.nvim_win_set_width(a, size[1])
        api.nvim_win_set_width(b, width)
        api.nvim_exec_autocmds("WinResized", {})
        tree:update_node("3", { label = "路" .. size[1] })
        drain()
        assert(tree.effective_width == width)
        assert(tree:current_id(a) == "3" and tree:current_id(b) == "8")
        local row = line(3)
        assert(vim.fn.strdisplaywidth(row) == width and row:match("42ms$"), row)
        assert((row:find("info", 1, true) ~= nil) == (width >= 25))
        if width == 50 then
          -- Keep the primary column wide enough to see both prefixes here.
          assert(line(10):sub(1, 20) == string.rep("| ", 10), line(10))
          assert(line(11):match("^           [^|]") and line(11):find("界11"), line(11))
        end
        local screen = table.concat(ui.testing.grid().lines, "\n")
        assert(screen:find("42ms", 1, true), screen)
        if width == 22 then
          assert(screen:find("+1 cols", 1, true), screen)
        end
      end)
    end
    tree:destroy()
  end
end
