-- Preserved client fixture. The harness controls host setup and screen size.
return function()
  local devon = require("devon")
  local ns = vim.api.nvim_create_namespace("")
  local detail = { sentinel = "detail: build 42" }

  function detail:attach(ctx)
    local token = devon.buf.attach(ctx.bufnr, "owned_display", { ns = ns })
    ctx.on_dispose(function()
      devon.buf.detach(ctx.bufnr, token)
    end)
    devon.render.apply(ctx.bufnr, ns, {
      lines = { { text = self.sentinel, spans = {} } },
    })
  end

  function detail:detach() end
  function detail:destroy() end

  local builds = devon.table.new({
    columns = {
      { id = "name", title = "Build", min_width = 25, flex = 1 },
      { id = "target", title = "Target", min_width = 20, priority = 2 },
      { id = "owner", title = "Owner", min_width = 19, priority = 1 },
    },
  })
  local tree = devon.tree.new()
  local log = devon.log.new({ client = "fixture", flush_ms = 0 })
  local layout = devon.layout.new({
    mode = "float",
    client = "fixture",
    width = { ratio = 1, max = 180 },
    title = "Build console",
    panes = {
      { name = "builds", widget = builds },
      { name = "detail", role = "detail", widget = detail },
    },
  })
  builds:render({
    {
      id = "42",
      cells = {
        name = "Build 42",
        target = { text = "[ok] linux", hl = "DevonOk" },
        owner = "builder",
      },
    },
  })
  tree:render({
    { id = "root", label = "Targets", children = { { id = "linux", label = "Linux" } } },
  })
  assert(layout:open())
  local function exercise()
    local primary = layout:pane("builds")
    primary:mount(tree)
    tree:expand("root")
    assert(
      vim.wait(1000, function()
        return tree:selection_source().id_at(2) == "linux"
      end),
      "tree expansion did not paint"
    )
    primary:mount(log)
    log:append("build ready\n")
    assert(
      vim.wait(1000, function()
        return vim.api.nvim_buf_get_lines(log:bufnr(), 0, 1, false)[1] == "build ready"
      end),
      "fixture log did not flush"
    )
    primary:mount(builds)
    assert(
      vim.wait(1000, function()
        return builds:selection_source().id_at(2) == "42"
      end),
      "table did not repaint after remount"
    )
    local cancelled, confirmed = 0, 0
    devon
      .prompt({ title = "Filter", client = "fixture", pane = primary }, function(value)
        assert(value == nil)
        cancelled = cancelled + 1
      end)
      :cancel()
    devon
      .confirm({ title = "Publish build?", client = "fixture" }, function(value)
        assert(value == false)
        confirmed = confirmed + 1
      end)
      :close()
    assert(cancelled == 1 and confirmed == 1)
    devon.notify("Build ready", vim.log.levels.INFO, { key = "fixture" })
    assert(devon.status_items()[1].key == "fixture" and devon.status():find("Build ready", 1, true))
    devon.yank(builds:get("42").cells.name)
    assert(vim.fn.getreg('"') == "Build 42")
  end
  return {
    layout = layout,
    detail = detail,
    table = builds,
    exercise = exercise,
    destroy = function()
      layout:destroy()
      tree:destroy()
      log:destroy()
    end,
  }
end
