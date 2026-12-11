local api = vim.api
local devon = require("devon")
local info, warn = vim.log.levels.INFO, vim.log.levels.WARN
local notifications, redraw_times, events, progress = {}, {}, 0, {}
local before = api.nvim_get_autocmds({})
local function handles()
  local n = 0
  vim.uv.walk(function()
    n = n + 1
  end)
  return n
end
local live = handles()
assert(devon.status() == "" and #devon.status_items() == 0)
assert(handles() == live and vim.deep_equal(before, api.nvim_get_autocmds({})))
assert(vim.fn.hlexists("DevonNormal") == 0)

local health_options = { "winborder", "mouse", "clipboard", "termguicolors", "ambiwidth" }
local function health()
  local lines, old, options = {}, {}, {}
  for _, name in ipairs({ "start", "ok", "info", "warn", "error" }) do
    old[name] = vim.health[name]
    vim.health[name] = function(msg)
      lines[#lines + 1] = name .. " " .. msg
    end
  end
  for _, name in ipairs(health_options) do
    options[name] = vim.o[name]
  end
  local cell_widths = vim.fn.getcellwidths()
  local highlights = api.nvim_get_hl(0, { link = true })
  local autocmds = api.nvim_get_autocmds({})
  local ok, err = pcall(function()
    devon.health.check()
  end)
  for name, f in pairs(old) do
    vim.health[name] = f
  end
  assert(ok, err)
  assert(
    vim.deep_equal(highlights, api.nvim_get_hl(0, { link = true })),
    "health changed highlights"
  )
  assert(vim.deep_equal(autocmds, api.nvim_get_autocmds({})), "health changed autocmds")
  assert(vim.deep_equal(cell_widths, vim.fn.getcellwidths()), "health changed cell widths")
  for name, value in pairs(options) do
    assert(vim.o[name] == value, "health changed " .. name)
  end
  return table.concat(lines, "\n")
end

local function expect_health(report, expected)
  for _, line in ipairs(expected) do
    assert(report:find(line, 1, true), line .. " absent from health report\n" .. report)
  end
end

do
  local cwd, runtimepath = vim.fn.getcwd(), vim.o.runtimepath
  local health_file = assert(api.nvim_get_runtime_file("lua/devon/health.lua", false)[1])
  local root = vim.fn.fnamemodify(health_file, ":p:h:h:h")
  local unrelated = vim.fn.tempname()
  assert(vim.fn.mkdir(unrelated .. "/plugin", "p") == 1)
  local ok, report = pcall(function()
    vim.cmd.cd({ args = { root } })
    vim.o.runtimepath = ".," .. runtimepath
    local source = debug.getinfo(devon.health.check, "S").source
    assert(source == "@./lua/devon/health.lua", source)
    vim.cmd.cd({ args = { unrelated } })
    return health()
  end)
  vim.cmd.cd({ args = { cwd } })
  vim.o.runtimepath = runtimepath
  vim.fn.delete(unrelated, "rf")
  assert(ok, report)
  expect_health(report, {
    "start Devon UI kernel",
    "ok Neovim " .. tostring(vim.version()) .. " (minimum 0.11.0)",
    "ok Runtime dependencies: native Neovim and Lua",
    "ok Devon has no plugin/ directory",
    "info Custom cell width ranges: " .. #vim.fn.getcellwidths(),
    "info api_level = 1",
    "info stable (14): ",
    "info experimental (2): testing, testing.grid",
    "info Host setup called: false",
    "info border=nil help_key=nil icons=nil",
    "info notify_sink: default",
    "info progress_sink: default",
    "info on_status_change: default",
  })
  for _, name in ipairs(health_options) do
    expect_health(report, { "info " .. name .. " = " .. vim.inspect(vim.o[name]) })
  end
  assert(not report:find("\nwarn ", 1, true) and not report:find("\nerror ", 1, true), report)
end

local function main_loop()
  assert(not vim.in_fast_event())
  api.nvim_get_current_win()
end
local native_notify = vim.notify
vim.notify = function(value)
  assert(value == "dynamic sink")
end
devon.notify("dynamic sink")
vim.notify = native_notify
local function sink(text, level)
  main_loop()
  notifications[#notifications + 1] = { text, level }
end
devon.setup({
  notify_sink = sink,
  progress_sink = function(item)
    main_loop()
    progress[#progress + 1] = item.text
    if item.text == "reenter" then
      devon.notify("replacement", info, { key = item.key })
    end
    item.text = "mutated copy"
  end,
  on_status_change = function()
    redraw_times[#redraw_times + 1] = vim.uv.hrtime()
    main_loop()
  end,
})
api.nvim_create_autocmd("User", {
  pattern = "DevonStatus",
  callback = function()
    main_loop()
    events = events + 1
  end,
})
local function publish(text, k, fields, level)
  devon.notify(text, level or info, vim.tbl_extend("force", { key = k }, fields or {}))
end
devon.notify("hello")
assert(vim.deep_equal(notifications, { { "hello", info } }))
assert(events == 0 and #redraw_times == 0 and #devon.status_items() == 0)
publish("other", "a")
publish(
  "进度%\r\n二",
  "b",
  { percent = 7, title = "Build", source = "fixture", status = "running" }
)
local active_handles, prior_events, prior_callbacks = handles(), events, #redraw_times
local items = devon.status_items()
assert(#items == 2 and items[1].key == "b" and items[1].percent == 7 and items[1].level == info)
assert(items[1].title == "Build" and items[1].source == "fixture" and not items[1].done)
items[1].text = "edited"
assert(devon.status({ escape_statusline = true }) == "进度%% 二 (+1)")
for width = -1, 10 do
  local s = devon.status({ max_width = width })
  assert(vim.fn.strdisplaywidth(s) <= math.max(0, width))
  if width > 5 then
    assert(s:sub(-5) == " (+1)")
  end
end
assert(handles() == active_handles and events == prior_events and #redraw_times == prior_callbacks)
for _, bad in ipairs({
  { key = "" },
  { key = "b", percent = 101 },
  { key = "b", status = "oops" },
  { key = "b", done = true, clear_after_ms = -1 },
}) do
  assert(not pcall(devon.notify, "bad", info, bad))
end
local calls = #progress
publish("warn", "b", { status = "failed", clear_after_ms = 0 }, warn)
assert(#devon.status_items() == 1 and #progress == calls + 1 and notifications[2][1] == "warn")
publish("reenter", "a", { done = true, clear_after_ms = 0 })
assert(devon.status() == "replacement")
publish("old", "a", { done = true, clear_after_ms = 5 })
publish("new", "a")
local fast_read
devon.testing.run_fast_event(function()
  local before_events, before_notify, before_progress = events, #notifications, #progress
  devon.notify("keyless fast", info)
  devon.notify("stale", info, { key = "new-key", done = true, clear_after_ms = 0 })
  devon.notify("current", warn, { key = "new-key", done = true, clear_after_ms = 15 })
  fast_read = devon.status_items()[1].text
  assert(
    events == before_events and #notifications == before_notify and #progress == before_progress
  )
end, { drain = false })
assert(vim.wait(1000, function()
  return fast_read and #devon.status_items() == 1 and #redraw_times >= 2
end))
assert(notifications[4][1] == "current" and notifications[4][2] == warn)
assert(fast_read == "current" and notifications[3][1] == "keyless fast" and devon.status() == "new")
assert(not vim.tbl_contains(progress, "stale") and progress[#progress] == "current")
assert(events >= 7 and #redraw_times < events)

local retention = 70
local published_at, removed_at
local expiry_watch = api.nvim_create_autocmd("User", {
  pattern = "DevonStatus",
  callback = function()
    if published_at and not removed_at then
      for _, item in ipairs(devon.status_items()) do
        if item.key == "deadline" then
          return
        end
      end
      removed_at = vim.uv.hrtime()
    end
  end,
})
vim.wait(150, function()
  return false
end)
-- Block the main loop without advancing the clock used to start libuv timers.
vim.uv.update_time()
local loop_time = vim.uv.now()
vim.uv.sleep(150)
assert(vim.uv.now() == loop_time)
local leading = #redraw_times + 1
publish("leading redraw", "a")
assert(#redraw_times == leading)
published_at = vim.uv.hrtime()
publish("retained terminal", "deadline", { done = true, clear_after_ms = retention })
assert(#redraw_times == leading and devon.status_items()[1].key == "deadline")
assert(vim.wait(1000, function()
  return removed_at ~= nil and #redraw_times > leading
end))
api.nvim_del_autocmd(expiry_watch)
local redraw_spacing = (redraw_times[leading + 1] - redraw_times[leading]) / 1e6
local terminal_lifetime = (removed_at - published_at) / 1e6
assert(
  redraw_spacing >= 100 and terminal_lifetime >= retention,
  ("redraw spacing %.3f ms (minimum 100 ms), terminal lifetime %.3f ms (minimum %d ms)"):format(
    redraw_spacing,
    terminal_lifetime,
    retention
  )
)

do
  local ambiwidth, cell_widths = vim.o.ambiwidth, vim.fn.getcellwidths()
  vim.o.ambiwidth = "single"
  vim.fn.setcellwidths({})
  devon.setup({
    border = "single",
    help_key = false,
    icons = "nerd",
    highlights = {
      DevonAccent = { fg = 0x123456, bg = 0x654321 },
      DevonKey = false,
      DevonMisspelled = "Normal",
    },
  })
  local report = health()
  expect_health(report, {
    "info Host setup called: true",
    'info border="single" help_key=false icons="nerd"',
    "info notify_sink: configured",
    "info progress_sink: configured",
    "info on_status_change: configured",
    "warn missing_cterm: DevonAccent has RGB attributes without ctermfg and ctermbg",
    "warn invalid_highlight: DevonKey must specify a link or highlight attributes",
    "warn unknown_token: Unknown Devon highlight token DevonMisspelled",
  })
  assert(not report:find("nerd_width_advisory", 1, true), report)
  vim.o.ambiwidth = "double"
  expect_health(health(), {
    'info ambiwidth = "double"',
    "warn nerd_width_advisory: Use vim.fn.setcellwidths()",
  })
  vim.fn.setcellwidths({ { 0xf0d7, 0xf0d7, 1 } })
  report = health()
  expect_health(report, { "info Custom cell width ranges: 1" })
  assert(not report:find("nerd_width_advisory", 1, true), report)

  devon.setup({
    icons = "unicode",
    highlights = function()
      error("failed callback")
    end,
  })
  expect_health(health(), {
    "warn unicode_width_fallback: Using ASCII for ",
    "warn highlight_callback: Highlight callback failed with ",
    "failed callback",
  })
  vim.o.ambiwidth = "single"
  report = health()
  assert(not report:find("unicode_width_fallback", 1, true), report)
  vim.fn.setcellwidths(cell_widths)
  vim.o.ambiwidth = ambiwidth
end

local path = assert(api.nvim_get_runtime_file("doc/devon.txt", false)[1])
local manual = table.concat(vim.fn.readfile(path), "\n")
for _, tag in ipairs({
  "devon.txt",
  "devon",
  "devon-setup",
  "devon-style",
  "devon-highlights",
  "devon-icons",
  "devon-layout",
  "devon-widgets",
  "devon-status",
  "devon-health",
  "devon-recipes",
}) do
  assert(manual:find("*" .. tag .. "*", 1, true), tag)
end
for _, signature in ipairs({
  "ui.chrome.fit(slots, width, opts?) -> ChromeFitResult",
  "ui.actions.attach(bufnr, specs, opts?) -> DevonActionsHandle",
  "ui.help(specs, opts?) -> DevonWin?",
  "ui.help.attach(bufnr, specs, opts?)",
  "ui.render.apply(bufnr, ns, doc, opts?)",
  "ui.render.clear(bufnr, ns)",
  "ui.render.allocate_columns(columns, raw_widths, avail_width, opts?)",
  "ui.guard.token() -> DevonCancelToken",
}) do
  assert(manual:find(signature, 1, true), signature .. " absent from the calling reference")
end
for _, recipe in ipairs({
  "vim.g.have_nerd_font",
  "format_node",
  "function blend",
  "vim.cmd.tabnew",
  "cancel_on",
  "mark_stale",
}) do
  assert(manual:find(recipe, 1, true), recipe)
end

-- A failing host redraw cannot keep a zero-retention terminal generation alive.
vim.wait(120, function()
  return false
end)
local host_error = {}
devon.setup({
  on_status_change = function()
    error(host_error, 0)
  end,
})
local delivered, err =
  pcall(devon.notify, "finished", info, { key = "failed-hook", done = true, clear_after_ms = 0 })
assert(not delivered and rawequal(err, host_error))
for _, item in ipairs(devon.status_items()) do
  assert(item.key ~= "failed-hook")
end
devon.setup({ on_status_change = function() end })
