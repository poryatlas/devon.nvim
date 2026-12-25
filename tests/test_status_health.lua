local console = dofile(vim.fn.fnamemodify(arg[0], ":p:h") .. "/fixture_level2_console.lua")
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
    "ok Neovim " .. tostring(vim.version()) .. " (minimum 0.12.0)",
    "ok Runtime dependencies: native Neovim and Lua",
    "ok Devon has no plugin/ directory",
    "info Custom cell width ranges: " .. #vim.fn.getcellwidths(),
    "info api_level = " .. console.PUBLIC_LEVEL,
    "info " .. console.stable_report(),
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
  local version = vim.version()
  local expected_warn
  if version.prerelease then
    local kind = version.prerelease:match("^dev") and "Development build" or "Pre-release build"
    expected_warn = "warn " .. kind .. ", fixed sample: no"
  elseif not (version.major == 0 and (version.minor == 12 or version.minor == 13)) then
    expected_warn = "warn Outside target lines, fixed sample: no"
  end
  local warns, errors = {}, {}
  for line in report:gmatch("[^\n]+") do
    if vim.startswith(line, "warn ") then
      warns[#warns + 1] = line
    elseif vim.startswith(line, "error ") then
      errors[#errors + 1] = line
    end
  end
  assert(vim.deep_equal(warns, expected_warn and { expected_warn } or {}), report)
  assert(#errors == 0, report)
end

do
  console.check_queries(devon, console.PUBLIC_LEVEL)
  for _, name in ipairs({ "tree.has_children", "preview" }) do
    assert(not devon.has(name))
  end
  assert(not pcall(devon.layout.new, { mode = "float", root = {} }))
  for key, value in pairs({ preview = {}, arm_delay_ms = -1, on_regenerate = "invalid" }) do
    assert(not pcall(devon.confirm, { title = "Invalid", [key] = value }, function() end), key)
  end
  local real = health()
  expect_health(real, {
    "info Target lines: 0.12.x, 0.13.x\n",
    "info Qualification samples: 0.12.0, 0.12.7, 0.13.0\n",
    "delivery record",
  })
  -- Supply controlled tuples to the public check, restoring even on an assertion.
  for _, sample in ipairs({
    { "0.10.4", "error", "error Below minimum", false },
    { "0.11.0-rc1", "error", "error Below minimum", false },
    { "0.11.0", "error", "error Below minimum", false },
    { "0.11.2", "error", "error Below minimum", false },
    { "0.12.0-rc1", "error", "error Below minimum", false },
    { "0.12.0-dev", "error", "error Below minimum", false },
    { "0.12.0", "ok", "ok Within target lines", true },
    { "0.12.6", "ok", "ok Within target lines", false },
    { "0.12.7", "ok", "ok Within target lines", true },
    { "0.12.8", "ok", "ok Within target lines", false },
    { "0.12.7-rc1", "ok", "warn Pre-release", false },
    { "0.13.0-dev", "ok", "warn Development", false },
    { "0.13.0", "ok", "ok Within target lines", true },
    { "0.13.1", "ok", "ok Within target lines", false },
    { "0.14.0", "ok", "warn Outside target lines", false },
    { "1.0.0", "ok", "warn Outside target lines", false },
    { "unknown", "warn", "warn Unknown build", false },
    { "invalid", "warn", "warn Unknown build", false },
  }) do
    local name, minimum, details, in_matrix = unpack(sample)
    local version = vim.version.parse(name)
    if name == "invalid" then
      version = { major = 0, minor = 12, patch = 0, prerelease = {} }
    end
    local real_version = vim.version
    vim.version = function()
      return version
    end
    local ok, report = pcall(health)
    vim.version = real_version
    assert(ok, report)
    expect_health(
      report,
      { minimum .. " Neovim ", details, "fixed sample: " .. (in_matrix and "yes" or "no") }
    )
    if minimum == "error" then
      expect_health(report, { "upgrade to Neovim 0.12.0" })
    end
    local pin = "pin stage A at 316cf0793f2a32bcbb6b05014eefa8dcf56a957f"
    assert((report:find(pin, 1, true) ~= nil) == (name == "0.11.0" or name == "0.11.2"), report)
    assert(not report:find("transition sample", 1, true), report)
  end
end

do
  local saved = vim.o.ambiwidth
  vim.o.ambiwidth = "double"
  local function warnings()
    local lines = {}
    for line in health():gmatch("[^\n]+") do
      if line:find("warn unicode_width_fallback", 1, true) then
        lines[#lines + 1] = line
      end
    end
    table.sort(lines)
    return lines
  end
  local function reader(log)
    return api.nvim_open_win(log:bufnr(), false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 18,
      height = 3,
      border = "none",
    })
  end
  local function loading()
    local log = devon.log.new({ icons = "unicode", flush_ms = 0 })
    log:set_state("loading", "abc")
    return log
  end
  local log = loading()
  assert(#warnings() == 0, "undisplayed log")
  local id = reader(log)
  local b = log:bufnr()
  assert(vim.wait(500, function()
    return api.nvim_buf_get_lines(b, 0, 1, false)[1]:find("... abc", 1, true) ~= nil
  end))
  local direct = warnings()
  assert(#direct > 0, "direct reader missed visible ASCII fallback")
  local second = reader(log)
  local tick = api.nvim_buf_get_changedtick(b)
  assert(vim.deep_equal(direct, warnings()) and vim.deep_equal(direct, warnings()))
  assert(api.nvim_buf_get_changedtick(b) == tick)
  api.nvim_win_close(second, true)
  api.nvim_win_set_config(id, { hide = true })
  assert(#warnings() == 0, "hidden reader")
  api.nvim_win_set_config(id, { hide = false })
  vim.o.ambiwidth = "single"
  assert(#warnings() == 0)
  vim.o.ambiwidth = "double"
  assert(vim.deep_equal(direct, warnings()))
  api.nvim_win_close(id, true)
  assert(#warnings() == 0, "last direct reader closed")
  local function mixed_readers(route, mode, late, retry)
    local display
    if mode == "lent_display" then
      display = api.nvim_create_buf(false, false)
    elseif mode == "owned_display" then
      display = devon.buf.create_scratch()
    end
    local mixed =
      devon.log.new({ bufnr = display, attachment = mode, icons = "unicode", flush_ms = 0 })
    if not late then
      mixed:set_state("loading", "abcdefgh")
    end
    local narrow
    if late == "mount-first" then
      narrow = api.nvim_open_win(0, false, {
        relative = "editor",
        width = 8,
        height = 3,
        row = 5,
        col = 0,
        border = "none",
      })
      mixed:mount(narrow)
    end
    local target = mixed:bufnr()
    if not late then
      assert(vim.wait(500, function()
        return devon.buf.record(target).writer_token ~= nil
      end))
    end
    if narrow then
      assert(vim.deep_equal(direct, warnings()), "mounted reader already visible")
    else
      assert(#warnings() == 0, "standalone writer has no visible reader")
    end
    local wide = reader(mixed)
    if retry then
      narrow = api.nvim_open_win(0, false, {
        relative = "editor",
        row = 5,
        col = 0,
        width = 8,
        height = 3,
        border = "none",
      })
    else
      narrow = narrow or reader(mixed)
    end
    api.nvim_win_set_config(narrow, { relative = "editor", width = 8, row = 5, col = 0 })
    local redirected
    if retry then
      redirected = api.nvim_create_buf(false, true)
      api.nvim_create_autocmd("BufWinEnter", {
        buffer = target,
        once = true,
        callback = function()
          api.nvim_win_set_buf(narrow, redirected)
        end,
      })
      local ok, err = pcall(mixed.mount, mixed, narrow)
      assert(not ok and tostring(err):find("raw log mount lost its window", 1, true), tostring(err))
      assert(api.nvim_win_get_buf(narrow) == redirected and api.nvim_win_get_buf(wide) == target)
      assert(#warnings() == 0, "failed first mount contributes no diagnostics")
    end
    local panel
    if route == "layout" or route == "raw-first" then
      panel = devon.layout.new({
        client = "pane",
        panes = {
          { name = "p", bufnr = target, attachment = mode or "owned_display", widget = mixed },
        },
      })
      assert(panel:open())
    end
    if late ~= "mount-first" then
      mixed:mount(narrow)
    end
    if late then
      mixed:set_state("loading", "abcdefgh")
    end
    if retry then
      assert(#direct == 6 and api.nvim_buf_get_lines(target, 0, 1, true)[1] == "... abc>")
    end
    assert(vim.deep_equal(direct, warnings()), "mixed readers")
    if route == "layout" then
      panel:close()
    end
    if route ~= "replace" then
      api.nvim_win_close(narrow, true)
    else
      api.nvim_win_set_buf(narrow, api.nvim_create_buf(false, true))
    end
    if route == "raw-first" then
      panel:close()
    end
    api.nvim_exec_autocmds("SafeState", {})
    local settled = false
    vim.schedule(function()
      settled = true
    end)
    assert(vim.wait(500, function()
      return settled
    end))
    local remaining = warnings()
    assert(
      vim.deep_equal(direct, remaining),
      ("remaining direct reader after %s%s: expected %d warnings, got %d"):format(
        retry and "failed mount, retry, and " or "",
        route,
        #direct,
        #remaining
      )
    )
    if retry then
      assert(api.nvim_buf_get_lines(target, 0, 1, true)[1] == "... abcdefgh")
    end
    mixed:set_state("loading", "ABCDEFGH")
    assert(vim.deep_equal(direct, warnings()), "updated direct reader")
    if retry then
      assert(api.nvim_buf_get_lines(target, 0, 1, true)[1] == "... ABCDEFGH")
    end
    if route == "close" then
      api.nvim_win_close(wide, true)
    else
      mixed:detach()
    end
    assert(#warnings() == 0, "last reader gone or writer detached")
    mixed:destroy()
    if panel then
      panel:destroy()
    end
    assert(#warnings() == 0, "release mixed diagnostics")
    for _, winid in ipairs({ wide, narrow }) do
      if api.nvim_win_is_valid(winid) then
        api.nvim_win_close(winid, true)
      end
    end
    if display then
      api.nvim_buf_delete(display, { force = true })
    end
    if redirected then
      api.nvim_buf_delete(redirected, { force = true })
    end
  end
  mixed_readers("close", "lent_display", true, true)
  mixed_readers("close", "owned_display", true, true)
  for _, route in ipairs({ "close", "replace", "layout", "raw-first" }) do
    for _, late in ipairs({ false, true, "mount-first" }) do
      mixed_readers(route, nil, late)
      mixed_readers(route, "lent_display", late)
      mixed_readers(route, "owned_display", late)
    end
  end
  id = reader(log)
  log:mount(id)
  assert(vim.deep_equal(direct, warnings()), "same diagnostics after explicit mount")
  local other = loading()
  local other_id = reader(other)
  assert(vim.wait(500, function()
    return api.nvim_buf_get_lines(other:bufnr(), 0, 1, false)[1]:find("... abc", 1, true) ~= nil
  end))
  assert(vim.deep_equal(direct, warnings()))
  log:destroy()
  assert(vim.deep_equal(direct, warnings()), "keep the other live source")
  other:destroy()
  assert(#warnings() == 0, "destroyed logs")
  for _, kind in ipairs({ "table", "tree" }) do
    local display = devon[kind].new({
      icons = "unicode",
      columns = kind == "table" and { { id = "label", title = "Label" } } or nil,
    })
    local function mount(row)
      local win = api.nvim_open_win(0, false, {
        relative = "editor",
        row = row,
        col = 0,
        width = 18,
        height = 5,
        border = "none",
      })
      display:mount(win)
      return win
    end
    local a, b = mount(0), mount(6)
    local target = api.nvim_win_get_buf(a)
    display:set_state("loading", "abc")
    assert(vim.wait(500, function()
      return api.nvim_buf_get_lines(target, 0, 1, false)[1]:find("... abc", 1, true) ~= nil
    end))
    assert(vim.deep_equal(direct, warnings()))
    api.nvim_win_set_config(a, { hide = true })
    assert(vim.deep_equal(direct, warnings()), "second reader")
    api.nvim_win_set_config(b, { hide = true })
    api.nvim_exec_autocmds("SafeState", {})
    assert(#warnings() == 0, kind .. " hidden readers")
    api.nvim_win_set_config(b, { hide = false })
    local before = api.nvim_buf_get_changedtick(target)
    assert(vim.deep_equal(direct, warnings()) and vim.deep_equal(direct, warnings()))
    assert(api.nvim_buf_get_changedtick(target) == before)
    api.nvim_win_set_buf(b, api.nvim_get_current_buf())
    assert(#warnings() == 0, kind .. " replaced reader")
    api.nvim_win_set_config(a, { hide = false })
    local independent = loading()
    local live = reader(independent)
    assert(vim.wait(500, function()
      return api.nvim_buf_get_lines(independent:bufnr(), 0, 1, false)[1]:find("... abc", 1, true)
        ~= nil
    end))
    display:destroy()
    assert(vim.deep_equal(direct, warnings()), "independent reader")
    independent:destroy()
    assert(#warnings() == 0, kind .. " destroyed")
    for _, win in ipairs({ a, b, live }) do
      if api.nvim_win_is_valid(win) then
        api.nvim_win_close(win, true)
      end
    end
  end
  for _, winid in ipairs({ id, other_id }) do
    if api.nvim_win_is_valid(winid) then
      api.nvim_win_close(winid, true)
    end
  end
  vim.o.ambiwidth = saved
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
  "devon-preview",
  "devon-confirm-preview",
  "devon-status",
  "devon-health",
  "devon-recipes",
}) do
  assert(manual:find("*" .. tag .. "*", 1, true), tag)
end
for _, signature in ipairs({
  "ui.chrome.fit(slots, width, opts?) -> ChromeFitResult",
  "ui.actions.attach(bufnr, specs, opts?) -> DevonActionsHandle",
  "handle:open_help() -> DevonWin?",
  "ui.help(specs, opts?) -> DevonWin?",
  "ui.help.attach(bufnr, specs, opts?)",
  "ui.render.apply(bufnr, ns, doc, opts?)",
  "ui.render.clear(bufnr, ns)",
  "ui.render.allocate_columns(columns, raw_widths, avail_width, opts?)",
  "ui.guard.token() -> DevonCancelToken",
}) do
  assert(manual:find(signature, 1, true), signature .. " absent from the calling reference")
end
for _, phrase in ipairs({
  "Requires Neovim 0.12.0",
  "0.12.x and 0.13.x",
  "0.12.0, 0.12.7 and 0.13.0",
  "0.12.6",
  "316cf0793f2a32bcbb6b05014eefa8dcf56a957f",
  "delivery record",
}) do
  assert(manual:find(phrase, 1, true), phrase .. " absent from the migration notes")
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

-- Same complete key across clients, controlled publication order even in one millisecond.
do
  local received, snapshots = {}, {}
  devon.setup({
    progress_sink = function(item)
      received[#received + 1] = vim.deepcopy(item)
      item.key, item.percent, item.updated_at = "mutated", 999, -1
    end,
  })
  for _, item in ipairs(devon.status_items()) do
    publish("clear", item.key, { done = true, clear_after_ms = 0 })
  end
  local clock = vim.uv.hrtime
  local base = math.floor(clock() / 1e6)
  local now = base
  vim.uv.hrtime = function()
    return now * 1e6 + 500000
  end
  local ok, err = pcall(function()
    publish("other", "beta:build")
    for i, entry in ipairs({ {}, { percent = 0 }, { percent = 100 } }) do
      if i == 3 then
        now = now + 1
      end
      entry.status, entry.source = "running", "client-" .. i
      publish("50%\nready", "alpha:build", entry)
      local items = devon.status_items()
      assert(#items == 2 and items[2].key == "beta:build" and items[2].updated_at == base)
      local item = items[1]
      assert(item.key == "alpha:build" and item.updated_at == now and item.source == entry.source)
      assert(item.percent == entry.percent and item.done == false and item.status == "running")
      assert(vim.deep_equal(received[#received], item))
      snapshots[i] = item
    end
  end)
  vim.uv.hrtime = clock
  assert(ok, err)
  assert(snapshots[1].percent == nil and snapshots[2].percent == 0 and snapshots[3].percent == 100)
  assert(snapshots[1].updated_at == base and snapshots[2].updated_at == base)
  assert(devon.status() == "50% ready (+1)")
  _G.DevonTestStatus = function(width)
    return devon.status({ max_width = width })
  end
  for _, width in ipairs({ 8, 10, 14, 40 }) do
    local text = devon.status({ max_width = width })
    local escaped = devon.status({ max_width = width, escape_statusline = true })
    local expression = ("%%{v:lua.DevonTestStatus(%d)}"):format(width)
    for _, format in ipairs({ expression, escaped }) do
      local actual = api.nvim_eval_statusline(format, { maxwidth = width }).str
      assert(text == actual, vim.inspect({ format, actual, text }))
    end
  end
  _G.DevonTestStatus = nil
  local before = math.floor(clock() / 1e6)
  local fast
  devon.testing.run_fast_event(function()
    publish("async", "alpha:build")
    fast = devon.status_items()[1]
    assert(fast.updated_at >= before and fast.updated_at <= math.floor(clock() / 1e6))
    assert(received[#received].text ~= "async")
  end)
  assert(vim.deep_equal(fast, received[#received]))
  local started = clock()
  publish("default lifetime", "alpha:build", { status = "success" })
  assert(vim.wait(4500, function()
    return #devon.status_items() == 1
  end, 5))
  assert(clock() - started >= 3000 * 1e6 and devon.status_items()[1].key == "beta:build")
end

-- Setup callbacks can publish synchronously. As in Level 1, they must see
-- the newly selected sink, including an explicit withdrawal.
do
  local received = {}
  local function sink(name)
    return function(item)
      received[#received + 1] = name .. ":" .. item.text
    end
  end
  devon.setup({ progress_sink = sink("old") })
  for _, target in ipairs({ sink("new"), false }) do
    devon.setup({
      progress_sink = target,
      highlights = function()
        publish("during setup", "setup:test", { done = true, clear_after_ms = 0 })
        return {}
      end,
    })
  end
  devon.setup({ highlights = {} })
  assert(vim.deep_equal(received, { "new:during setup" }), vim.inspect(received))
end

-- Native progress must change only the display route. Intercept the transport
-- here, then exercise actual Progress events and screen updates in the driver.
do
  local native = dofile(vim.fn.fnamemodify(arg[0], ":p:h") .. "/helpers/native_progress.lua")
  publish("clear", "beta:build", { done = true, clear_after_ms = 0 })
  local original, calls, fault, reenter = api.nvim_echo, {}
  local depth, maximum = 0, 0
  api.nvim_echo = function(_, history, opts)
    main_loop()
    assert(not history and opts.kind == "progress")
    calls[#calls + 1] = vim.deepcopy(opts)
    depth = depth + 1
    maximum = math.max(maximum, depth)
    if reenter then
      local fn = reenter
      reenter = nil
      fn()
    end
    depth = depth - 1
    if fault == "throw" then
      error("injected")
    end
    if fault == "lost" then
      return nil
    end
    return fault or opts.id
  end
  local function last()
    return calls[#calls]
  end
  local function send(fields, level)
    publish("50% ready", "native:build", fields, level)
  end
  native.configure("native")
  local sources = { false, "", "nvim", "builder" }
  for _, src in ipairs(sources) do
    local source = src or nil
    send({ source = source })
    local id = last().id
    assert(type(id) == "string" and not id:find("native:build", 1, true))
    assert(last().source == (source == "builder" and source or "devon"))
    assert(last().status == "running" and last().percent == nil)
    local snapshot = devon.status_items()[1]
    for _, pct in ipairs({ 0, 100 }) do
      send({ source = source, percent = pct, status = "running" })
      assert(last().id == id and last().percent == pct)
      assert(not devon.status_items()[1].done)
    end
    assert(snapshot.source == source and snapshot.status == nil and snapshot.percent == nil)
    send({ status = "success", clear_after_ms = 0 })
    assert(last().id == id and last().status == "success" and #devon.status_items() == 0)
  end

  for _, failure in ipairs({ "throw", -1, "lost", "wrong", true }) do
    send({ percent = 37 })
    local id = last().id
    fault = failure
    send({ percent = 50 })
    fault = nil
    send({ percent = 51 })
    assert(last().id == id)
    fault = failure
    local count, sent = #calls, #notifications
    send({ status = "failed", clear_after_ms = 0 }, warn)
    assert(#calls == count + 1 and #notifications == sent + 1 and #devon.status_items() == 0)
    send({ percent = 17 })
    assert(#calls == count + 2 and last().id == id and last().status == "failed")
    fault = nil
    send({ percent = 20 })
    assert(calls[#calls - 1].id == id and last().id ~= id and last().percent == 20)
    assert(#notifications == sent + 1)
    id = last().id
    native.configure(false)
    assert(last().id == id and last().data.devon.reason == "disabled")
    native.configure("native")
    send()
    assert(last().id == id)
    local received
    native.configure(function(item)
      received = item
    end)
    assert(last().data.devon.reason == "replaced")
    send({ source = "nvim", done = true, clear_after_ms = 0 })
    assert(received.source == "nvim" and received.status == nil and received.done)
    native.configure("native")
  end

  -- A reentrant setup happens before the failing receipt is known. Only
  -- a later explicit setup may retry the terminal message after expiry.
  send({ percent = 37 })
  local before, prior_id, notified = #calls, last().id, #notifications
  reenter = function()
    native.configure("native")
  end
  fault = -1
  send({ status = "failed", clear_after_ms = 0 }, warn)
  assert(#calls == before + 1 and #devon.status_items() == 0)
  fault = nil
  native.configure("native")
  assert(#calls == before + 2 and last().id == prior_id and last().status == "failed")
  assert(#notifications == notified + 1 and #devon.status_items() == 0)

  -- A setup callback can reach the main loop ahead of a newer publication
  -- even though the business snapshot has already advanced in a fast event.
  for _, next_fields in ipairs({
    { done = true, clear_after_ms = 0 },
    { status = "success", clear_after_ms = 0 },
    { percent = 62 },
  }) do
    fault = -1
    send({ percent = 37 })
    local failed_id, attempts = last().id, #calls
    fault = nil
    devon.testing.run_fast_event(function()
      vim.schedule(function()
        native.configure("native")
      end)
      send(next_fields)
    end)
    assert(#calls == attempts + 1, "setup replayed an obsolete running update")
    assert(last().id == failed_id and last().percent ~= 37)
    if next_fields.percent then
      send({ done = true, clear_after_ms = 0 })
    end
  end

  fault = "lost"
  send({ percent = 23 })
  local pending_id, attempts = last().id, #calls
  fault = nil
  native.configure("native")
  assert(#calls == attempts + 1 and last().id == pending_id and last().percent == 23)
  send({ done = true, clear_after_ms = 0 })

  local received = 0
  local function replace()
    received = received + 1
  end
  for _, replacement in ipairs({ false, replace }) do
    send({ percent = 37 })
    local old_id, old_count = last().id, #calls
    fault = -1
    devon.testing.run_fast_event(function()
      vim.schedule(function()
        native.configure(replacement)
      end)
      send({ percent = 45 })
    end)
    assert(#calls == old_count + 1, "old receiver dispatch retried a later failed withdrawal")
    assert(received == 0, "replacement received earlier publications")
    assert(devon.status_items()[1].percent == 45)
    fault = nil
    native.configure("native")
    assert(#calls == old_count + 2 and last().id == old_id and last().status == "cancel")
    send({ done = true, clear_after_ms = 0 })
  end

  reenter = function()
    send({ status = "cancel" })
    send({ percent = 43 })
  end
  send({ percent = 37 })
  assert(maximum == 1 and last().percent == 43 and last().id ~= calls[#calls - 2].id)
  local id = last().id
  devon.testing.run_fast_event(function()
    send({ status = "success" })
    send({ percent = 80 })
    assert(last().percent == 43)
  end)
  assert(calls[#calls - 1].id == id and calls[#calls - 1].data.devon.reason == "restarted")
  assert(last().id ~= id and last().percent == 80)
  send({ done = true, clear_after_ms = 0 })
  assert(last().data.devon.reason == "unspecified")
  local count = #calls
  send({ done = true, status = "running", clear_after_ms = 0 })
  assert(#calls == count)

  -- Same-millisecond MRU and expiry with and without the adapter.
  for _, mode in ipairs({ false, "native" }) do
    native.configure(mode)
    local clock = vim.uv.hrtime
    local fixed = clock()
    vim.uv.hrtime = function()
      return fixed
    end
    send()
    publish("same tick", "other:build")
    vim.uv.hrtime = clock
    local items = devon.status_items()
    assert(items[1].key == "other:build" and items[2].key == "native:build")
    assert(
      items[1].updated_at == items[2].updated_at and items[1].updated_at == math.floor(fixed / 1e6)
    )
    devon.close_all()
    assert(vim.deep_equal(items, devon.status_items()))
    send({ status = "success", clear_after_ms = 20 })
    send()
    vim.wait(40, function()
      return false
    end)
    assert(#devon.status_items() == 2)
    publish("done", "other:build", { done = true, clear_after_ms = 0 })
    send({ status = "failed" })
    local started, deliveries = clock(), #calls
    assert(vim.wait(4500, function()
      return #devon.status_items() == 0
    end, 5))
    assert(clock() - started >= 2999 * 1e6 and #calls == deliveries)
  end
  native.configure(false)
  api.nvim_echo = original
end
