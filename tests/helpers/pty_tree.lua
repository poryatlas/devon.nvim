return function(ui, report, checked, pass)
  local new = ui.tree.new
  local tree = new({ columns = { { id = "ms", title = "Latency", width = 6 } } })
  tree:render({
    { id = "a", label = "First" },
    { id = "b", label = "Second", columns = { ms = "42ms" } },
  })
  tree:mount(0)
  assert(vim.wait(1000, function()
    return tree:current_id() == "a"
  end, 1))
  vim.api.nvim_create_autocmd("TextYankPost", {
    buffer = vim.api.nvim_get_current_buf(),
    once = true,
    callback = checked(function()
      assert(tree:current_id() == "b")
      local copied = vim.v.event.regcontents[1]
      assert(
        copied == vim.api.nvim_get_current_line()
          and copied:find("Second")
          and copied:match("42ms$")
      )
      vim.schedule(checked(function()
        tree:destroy()
        report("step")
        pass()
      end))
    end),
  })
  report("ready")
end
