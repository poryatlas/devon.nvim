local api = vim.api
local case = vim.json.decode(vim.env.DEVON_PTY_CASE)
local function report(name, value)
  assert(
    vim.fn.writefile(
      { vim.json.encode({ name = name, value = value }) },
      vim.env.DEVON_PTY_RESULT,
      "a"
    ) == 0
  )
end

local function checked(work)
  return function(...)
    local ok, err = xpcall(work, debug.traceback, ...)
    if not ok then
      report("failure", err)
      vim.schedule(function()
        vim.cmd("qa!")
      end)
    end
  end
end

local function pass()
  assert(vim.o.mouse == "" and vim.v.errmsg == "", vim.v.errmsg)
  report("passed")
  vim.cmd("qa!")
end

local function lifecycle(ui)
  local before = api.nvim_list_wins()
  local form
  form = ui.layout.new({
    panes = { { name = "source" }, { name = "detail" } },
    on_close = vim.schedule_wrap(checked(function()
      form:destroy()
      assert(vim.deep_equal(before, api.nvim_list_wins()))
      report("step")
      pass()
    end)),
  })
  assert(form:open() and form:focus("source") and form:winid("detail"))
  report("ready")
end

api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = vim.schedule_wrap(checked(function()
    report("boot", tostring(vim.version()))
    assert(vim.tbl_contains(
      vim.tbl_map(function(client)
        return (api.nvim_get_chan_info(client.chan).client or {}).name
      end, api.nvim_list_uis()),
      "nvim-tui"
    ))
    vim.o.mouse, vim.o.laststatus, vim.o.showtabline = "", 0, 0
    local scenario = lifecycle
    if case.action ~= "lifecycle" then
      assert(case.action:match("^%w+$"))
      scenario = dofile("tests/helpers/pty_" .. case.action .. ".lua")
    end
    scenario(require("devon"), report, checked, pass, case)
  end)),
})
