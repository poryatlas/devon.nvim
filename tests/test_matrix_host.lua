local api = vim.api
local script = vim.fn.fnamemodify(arg[0], ":p")
if not arg[1] then
  for _, mode in ipairs({ "standalone", "host-first", "client-first" }) do
    local result = vim
      .system({
        vim.v.progpath,
        "--headless",
        "-u",
        "NONE",
        "-i",
        "NONE",
        "--noplugin",
        "-l",
        script,
        mode,
        vim.o.runtimepath,
      }, { text = true, timeout = 15000 })
      :wait()
    local status = ("%s (exit %d, signal %d)\n"):format(mode, result.code, result.signal)
    assert(result.code == 0 and result.signal == 0, status .. result.stdout .. result.stderr)
  end
  return
end
vim.o.runtimepath = assert(arg[2])
local initial_columns, initial_lines = vim.o.columns, vim.o.lines
vim.o.laststatus, vim.o.showtabline, vim.o.cmdheight = 0, 0, 1
local ui = require("devon")
local progress, redraws = 0, 0
local function host_setup()
  local opts = {
    border = "double",
    icons = "unicode",
    highlights = { DevonAccent = "Title" },
    progress_sink = function(item)
      assert(item.key == "fixture")
      progress = progress + 1
    end,
    on_status_change = function()
      redraws = redraws + 1
    end,
  }
  ui.setup(opts)
  assert(api.nvim_get_hl(0, { name = "DevonAccent", link = true }).link == "Title")
  ui.setup({ highlights = { DevonAccent = { fg = 0x345678, ctermfg = 4 } } })
  assert(api.nvim_get_hl(0, { name = "DevonAccent", link = false }).ctermfg == 4)
  ui.setup({
    highlights = function(ctx)
      assert(type(ctx.get("Normal")) == "table")
      return { DevonAccent = "MoreMsg", DevonMuted = "Normal" }
    end,
  })
  assert(api.nvim_get_hl(0, { name = "DevonAccent", link = true }).link == "MoreMsg")
  assert(api.nvim_get_hl(0, { name = "DevonMuted", link = true }).link == "WarningMsg")
end
api.nvim_set_hl(0, "DevonMuted", { link = "WarningMsg" })
local mode = arg[1]
if mode == "host-first" then
  host_setup()
end
local function resize(width, height)
  vim.o.columns, vim.o.lines = width, height
  api.nvim_exec_autocmds("VimResized", {})
end
resize(120, 40)
local client = dofile(vim.fn.fnamemodify(script, ":h") .. "/fixture_level1_console.lua")()
local layout, detail = client.layout, client.layout:pane("detail")
local sentinel = client.detail.sentinel
local function check_detail()
  assert(client.detail.sentinel == sentinel)
  if detail:is_visible() then
    assert(vim.api.nvim_buf_get_lines(detail:bufnr(), 0, 1, false)[1] == sentinel)
  end
end
assert(vim.wait(1000, function()
  return client.table:selection_source().id_at(2) == "42"
end))
if mode == "client-first" then
  host_setup()
end
if mode == "standalone" then
  assert(not ui._setup_called)
end
client.exercise()
if mode ~= "standalone" then
  assert(progress == 1 and vim.wait(500, function()
    return redraws > 0
  end))
end
assert(layout:orientation() == "horizontal" and detail:is_visible())
check_detail()
for _, size in ipairs({
  { 70, 55, "vertical" },
  { 40, 12, "single" },
  { 60, 20, "single" },
  { 120, 40, "horizontal" },
  { 80, 24, "vertical" },
  { 220, 65, "horizontal" },
  { 320, 80, "horizontal" },
}) do
  local width, height, orientation = unpack(size)
  resize(width, height)
  assert(
    vim.wait(1000, function()
      return layout:orientation() == orientation
    end),
    ("expected %s at %dx%d (got %s)"):format(orientation, width, height, layout:orientation())
  )
  check_detail()
  if orientation == "single" then
    layout:switch_pane("detail")
    assert(detail:is_visible() and detail:winid())
    check_detail()
    layout:switch_pane("builds")
    assert(not detail:is_visible() and detail:winid() == nil)
    check_detail()
    local config = api.nvim_win_get_config(assert(layout:winid("builds")))
    assert(config.width > 0 and config.height > 0 and type(config.border) == "table")
    if width == 60 then
      assert(
        vim.wait(1000, function()
          local footer = api.nvim_win_get_config(layout:winid("builds")).footer
          return type(footer) == "table" and vim.inspect(footer):find(" cols", 1, true)
        end),
        "dropped columns absent from footer"
      )
    end
  elseif width >= 220 then
    local popup = ui.popup({ width = { ratio = 1, max = 180 }, enter = false })
    local w = assert(popup:open())
    local cfg = api.nvim_win_get_config(w)
    assert(cfg.width == 180 and math.abs(cfg.col - (width - 182) / 2) <= 1)
    popup:destroy()
  end
end
vim.o.termguicolors = false
layout:close()
check_detail()
assert(layout:open())
check_detail()
assert(detail:is_visible())
local fit = ui.style.popup_opts({ avail_width = 1, avail_height = 1, border = "double" })
assert(fit.fits and fit.degraded_border and fit.config.border == "none")
local primary = layout:pane("builds")
local bufnr = primary:bufnr()
assert(vim.wait(1000, function()
  return #api.nvim_buf_get_extmarks(bufnr, -1, { 1, 0 }, { 1, -1 }, { type = "highlight" }) > 0
end))
local build = api.nvim_buf_get_lines(bufnr, 1, 2, false)[1]
local first, last = build:find("[ok]", 1, true)
assert(first, "16-color build row must carry its status as text")
local colored = false
for _, mark in ipairs(api.nvim_buf_get_extmarks(bufnr, -1, { 1, 0 }, { 1, -1 }, { details = true })) do
  local span = mark[4]
  if span.hl_group == "DevonOk" and mark[3] <= first - 1 and span.end_col >= last then
    colored = true
  end
end
assert(colored, "rendered status text must carry the DevonOk highlight")
local color = api.nvim_get_hl(0, { name = "DevonOk", link = false })
assert(color.ctermfg or color.ctermbg, "DevonOk must resolve to a terminal color")

-- Headless Neovim 0.11.0 keeps its startup grid when we simulate resizes.
-- Restore its dimensions before :checkhealth opens a tab and redraws.
resize(initial_columns, initial_lines)
vim.cmd("redraw!")
vim.o.ambiwidth = "double"
local function health_report()
  local diagnostics = ui.theme.diagnostics()
  local ambiwidth, cellwidths = vim.o.ambiwidth, vim.fn.getcellwidths()
  vim.cmd("silent checkhealth devon")
  local report = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  vim.cmd("bwipeout")
  assert(report:find("Devon UI kernel", 1, true), "expected a live Devon health report")
  assert(vim.deep_equal(diagnostics, ui.theme.diagnostics()), "health changed theme diagnostics")
  assert(vim.o.ambiwidth == ambiwidth and vim.deep_equal(cellwidths, vim.fn.getcellwidths()))
  return report
end
local function check_icon_warnings(unicode, nerd)
  local report = health_report()
  assert((report:find("unicode_width_fallback", 1, true) ~= nil) == unicode, report)
  local _, advisories = report:gsub("nerd_width_advisory", "")
  assert(advisories == (nerd and 1 or 0), report)
  local fallbacks = {}
  for message in report:gmatch("unicode_width_fallback: ([^\n]+)") do
    assert(not fallbacks[message], report)
    fallbacks[message] = true
  end
  return report
end
assert(#vim.fn.getcellwidths() == 0)
if mode == "standalone" then
  check_icon_warnings(false, false)
end
for _, preset in ipairs({ "unicode", "nerd" }) do
  -- Standalone clients select icons per instance. Host clients inherit setup.
  if mode ~= "standalone" then
    ui.setup({ icons = preset })
  end
  local tree = ui.tree.new({ icons = mode == "standalone" and preset or nil })
  primary:mount(tree)
  tree:render({
    {
      id = "job",
      label = "Job",
      expanded = true,
      children = { { id = "target", label = "Target" } },
    },
    { id = "file", label = "File" },
  })
  assert(vim.wait(1000, function()
    return tree:selection_source().id_at(3) == "file"
  end))
  local rows = api.nvim_buf_get_lines(bufnr, 0, 3, false)
  local branch = assert(rows[1]:match("^(.*)Job$"))
  local leaf = assert(rows[3]:match("^(.*)File$"))
  assert(
    vim.fn.strdisplaywidth(branch) == vim.fn.strdisplaywidth(leaf),
    "sibling labels must align"
  )
  if preset == "unicode" then
    assert(rows[2] == "  " .. leaf .. "Target", "wide Unicode indent guide must fall back to ASCII")
  else
    assert(
      branch:find(vim.fn.nr2char(0xf0d7), 1, true),
      "expanded branch must display the Nerd icon"
    )
  end
  check_icon_warnings(preset == "unicode", preset == "nerd")
  primary:mount(client.table)
  tree:destroy()
end
if mode == "standalone" then
  local widget = ui.table.new({ columns = { { id = "job", title = "Job" } }, icons = "unicode" })
  local log = ui.log.new({ icons = "nerd" })
  local tree = ui.tree.new({ icons = { preset = "nerd" } })
  check_icon_warnings(false, false)
  primary:mount(widget)
  detail:mount(nil)
  detail:mount(log)
  check_icon_warnings(true, true)
  vim.o.ambiwidth = "single"
  check_icon_warnings(false, false)
  vim.o.ambiwidth = "double"
  vim.fn.setcellwidths({ { 0xf0d7, 0xf0d7, 1 } })
  check_icon_warnings(true, false)
  vim.fn.setcellwidths({})
  check_icon_warnings(true, true)
  primary:mount(tree)
  check_icon_warnings(false, true)
  log:detach()
  check_icon_warnings(false, true)
  tree:destroy()
  check_icon_warnings(false, false)
  detail:mount(client.detail)
  primary:mount(client.table)
  log:destroy()
  widget:destroy()

  local origin = api.nvim_get_current_win()
  local function nerd_prompt()
    local prompt = ui.prompt({ icons = "nerd", default = "draft" }, function() end)
    local winid, buffer = api.nvim_get_current_win(), api.nvim_get_current_buf()
    local glyph = vim.fn.nr2char(0xf054)
    assert(not api.nvim_win_get_config(winid).hide)
    local marks = api.nvim_buf_get_extmarks(buffer, -1, 0, -1, { details = true })
    assert(
      vim.iter(marks):any(function(mark)
        return mark[4].virt_text and mark[4].virt_text[1][1]:find(glyph, 1, true)
      end),
      "the visible prefix must use the Nerd icon"
    )
    assert(api.nvim_buf_get_lines(buffer, 0, 1, true)[1] == "draft")
    api.nvim_set_current_win(origin)
    return prompt
  end
  local function unicode_title()
    local popup =
      ui.popup({ icons = "unicode", width = 9, height = 3, enter = false, border = "rounded" })
    local winid = assert(popup:open())
    popup:set_chrome("left", { "Long title on a narrow float" })
    local config = api.nvim_win_get_config(winid)
    local title = table.concat(vim.tbl_map(function(chunk)
      return chunk[1]
    end, config.title))
    assert(not config.hide and title:sub(-1) == ">", title)
    return popup
  end
  local first_prompt, second_prompt = nerd_prompt(), nerd_prompt()
  check_icon_warnings(false, true)
  local first_title, second_title = unicode_title(), unicode_title()
  local function check_truncation(nerd)
    local report = check_icon_warnings(true, nerd)
    assert(report:find("unicode_width_fallback: Using ASCII for truncate ", 1, true), report)
  end
  check_truncation(true)
  assert(first_prompt:is_open() and second_prompt:is_open(), "health must leave both prompts open")
  vim.o.ambiwidth = "single"
  check_icon_warnings(false, false)
  vim.o.ambiwidth = "double"
  vim.fn.setcellwidths({ { 0xf054, 0xf054, 1 } })
  check_truncation(false)
  vim.fn.setcellwidths({})
  check_truncation(true)
  first_prompt:cancel()
  first_title:close()
  check_truncation(true)
  second_prompt:cancel()
  check_truncation(false)
  local last_title = second_title:winid()
  api.nvim_win_set_config(last_title, { hide = true })
  check_icon_warnings(false, false)
  api.nvim_win_set_config(last_title, { hide = false })
  check_truncation(false)
  api.nvim_win_close(last_title, true)
  check_icon_warnings(false, false)
  first_title:destroy()
  second_title:destroy()
  assert(not ui._setup_called)
end
client.destroy()
