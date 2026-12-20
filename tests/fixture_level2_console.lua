-- Expected release surface is selected by the test revision, never by the
-- module's own version number or advertised keys.
local api = vim.api
local M = { PUBLIC_LEVEL = 2 }
local base = {
  "actions",
  "buf",
  "chrome",
  "confirm",
  "guard",
  "health",
  "layout",
  "log",
  "prompt",
  "render",
  "status",
  "table",
  "tree",
  "win",
}
M.additions = {
  "preview.follow",
  "confirm.preview",
  "tree.update_node",
  "tree.columns",
  "tree.on_expand",
  "kv",
  "log.pause",
  "layout.toggle_zoom",
  "layout.root",
  "status.native_progress",
}

function M.stable(level)
  local keys = vim.list_extend({}, base)
  if level == 2 then
    vim.list_extend(keys, M.additions)
  end
  local result = {}
  for _, key in ipairs(keys) do
    result[key] = true
  end
  return result
end

function M.stable_report()
  local keys = vim.tbl_keys(M.stable(M.PUBLIC_LEVEL))
  table.sort(keys)
  return ("stable (%d): %s"):format(#keys, table.concat(keys, ", "))
end

-- Load independent query closures so deleting a capability never modifies
-- the public singleton, even transiently.
function M.control(level, missing)
  local control = dofile(assert(api.nvim_get_runtime_file("lua/devon/init.lua", false)[1]))
  control.api_level = level
  control.features =
    { stable = M.stable(level), experimental = { testing = true, ["testing.grid"] = true } }
  if missing then
    control.features.stable[missing] = nil
  end
  return control
end

function M.check_queries(ui, level)
  assert(ui.api_level == level and vim.deep_equal(ui.features.stable, M.stable(level)))
  assert(vim.deep_equal(ui.features.experimental, { testing = true, ["testing.grid"] = true }))
  for _, n in ipairs({ 0, 1 }) do
    assert(ui.require({ api = n, features = base }))
  end
  for _, name in ipairs(M.additions) do
    assert(ui.has(name) == (level == 2), name)
    local ok, why = ui.require({ api = 1, features = { name } })
    if level == 2 then
      assert(ok and why == nil)
    else
      assert(not ok and why:find(name, 1, true))
    end
  end
  local ok, why = ui.require({ api = 2, features = M.additions })
  if level == 2 then
    assert(ok and why == nil)
  else
    assert(not ok and why:find("API level"))
  end
  assert(ui.require({}) and ui.require({ features = {} }))
  assert(not ui.has("unknown"))
  for _, spec in ipairs({
    { api = level + 1 },
    { features = { "unknown" } },
    { features = { "" } },
    { features = { [2] = "layout" } },
    { features = { "tree", 2 } },
    { features = false },
    { api = 1.1 },
  }) do
    assert(not ui.require(spec))
  end
end

local function negotiate(ui)
  local ok, reason = ui.require({ api = 2, features = M.additions })
  return ok, reason
end

-- The same decision guards real execution and every missing-feature probe.
local function review(client, opts, execute)
  if not client.has("confirm.preview") then
    return
  end
  local handle
  handle = client.confirm(opts, function(yes)
    if yes then
      execute(assert(handle:approved()))
    end
  end)
  return handle
end

function M.check_fallback(ui, expected)
  local ok, reason = negotiate(ui)
  assert(not ok and reason:find(expected, 1, true), tostring(reason))
  if expected == "preview.follow" or expected == "API level" then
    assert(not ui.has("preview.follow"))
    local detail = ui.layout.new({ client = "routes", panes = { { name = "detail" } } })
    local pane = detail:pane("detail")
    assert(detail:open())
    local id = pane:bufnr()
    local ns = api.nvim_create_namespace("")
    local grant = ui.buf.attach(id, "owned_display", { ns = ns })
    ui.render.apply(id, ns, { lines = { ui.text.compile({ "Route A detail" }) } })
    assert(api.nvim_buf_get_lines(id, 0, 1, true)[1] == "Route A detail")
    ui.buf.detach(id, grant)
    detail:destroy()
  end
  if expected == "confirm.preview" or expected == "API level" then
    local confirms, executions = 0, 0
    local handle = review({
      has = ui.has,
      confirm = function()
        confirms = confirms + 1
      end,
    }, { title = "Unavailable" }, function()
      executions = executions + 1
    end)
    assert(not handle and confirms == 0 and executions == 0)
  end
end

local function wait(predicate, label)
  assert(vim.wait(1500, predicate, 2), label)
end

local function line(buf)
  return api.nvim_buf_get_lines(buf, 0, 1, false)[1] or ""
end

local function view(win)
  local s = api.nvim_win_call(win, vim.fn.winsaveview)
  return { s.lnum, s.lnum - s.topline }
end

local function implementation(ui)
  assert(negotiate(ui))
  return {
    has = ui.has,
    new_tree = ui.tree.new,
    new_log = ui.log.new,
    new_layout = ui.layout.new,
    source = function(widget)
      return widget:selection_source()
    end,
    follow = ui.preview.follow,
    format = ui.kv.format,
    confirm = ui.confirm.open,
  }
end

local function open_console(api2)
  local loads = 0
  local tree = api2.new_tree({
    client = "routes",
    columns = { { id = "latency", title = "Latency", width = 6 } },
    on_expand = function(id, done)
      assert(id == "group")
      loads = loads + 1
      done({
        { id = "A", label = "Route A", columns = { latency = "42ms" } },
        { id = "B", label = "Route B", columns = { latency = "2ms" } },
      })
    end,
  })
  local group = { id = "group", label = "Group", has_children = true, load_key = "v1" }
  tree:render({ group })
  local log = api2.new_log({ client = "routes", flush_ms = 0, follow = false, max_lines = 100 })
  local form = api2.new_layout({
    mode = "float",
    client = "routes",
    title = "Routes",
    root = {
      direction = "horizontal",
      children = {
        { name = "routes", widget = tree },
        {
          direction = "vertical",
          children = { { name = "detail" }, { name = "log", widget = log } },
        },
      },
    },
  })
  assert(form:open() and form:orientation() == "horizontal")
  assert(form:focus("routes"))
  local function routes()
    return assert(form:winid("routes"))
  end
  tree:expand("group")
  wait(function()
    return tree:select_by_id("A", routes())
  end, "select route A")
  local detail = form:pane("detail")
  local requests = {}
  local controller = api2.follow(api2.source(tree), detail, function(id, ctx, done)
    if id ~= "A" then
      return { lines = { id } }
    end
    local value = ctx.item.columns.latency
    local doc = api2.format({ { label = "Latency", value = value, badge = { text = "[est]" } } })
    if requests[value] then
      return { doc = doc }
    end
    requests[value] = function()
      done({ doc = doc })
    end
  end)
  wait(function()
    return requests["42ms"]
  end, "initial detail")
  tree:update_node("A", { columns = { latency = "85ms" } })
  wait(function()
    return requests["85ms"]
  end, "updated detail")
  requests["85ms"]()
  local function current()
    return line(detail:bufnr()) == "Latency: 85ms [est]"
  end
  wait(current, "new detail missing")
  requests["42ms"]()
  local tick = false
  vim.schedule(function()
    tick = true
  end)
  wait(function()
    return tick
  end, "old reply did not drain")
  assert(current())
  local row = api.nvim_buf_get_lines(api.nvim_win_get_buf(routes()), 1, 2, true)[1]
  assert(row:match("85ms$") and not row:find("42ms"))
  local estimated = false
  for _, mark in ipairs(api.nvim_buf_get_extmarks(detail:bufnr(), -1, 0, -1, { details = true })) do
    if mark[4].hl_group == "DevonEstimated" then
      estimated = line(detail:bufnr()):sub(mark[3] + 1, mark[4].end_col) == "[est]"
    end
  end
  assert(estimated, "badge span missing")
  tree:collapse("group")
  tree:expand("group")
  assert(loads == 1 and tree:get("A").columns.latency == "85ms")
  group.load_key = "v2"
  tree:render({ group })
  assert(loads == 2)
  tree:update_node("A", { columns = { latency = "85ms" } })
  wait(function()
    local win = routes()
    local snapshot = tree:select_by_id("A", win) and api2.source(tree).snapshot(win)
    return snapshot and snapshot.id == "A" and snapshot.item.columns.latency == "85ms"
  end, "reselect A")
  return {
    form = form,
    tree = tree,
    log = log,
    controller = controller,
    requests = requests,
    routes = routes,
  }
end

local function zoom(data, resize)
  local form = data.form
  local old = view(data.routes())
  assert(form:toggle_zoom("detail"))
  resize(70, 55)
  assert(
    form:orientation() == "single"
      and form:winid("detail")
      and not form:winid("routes")
      and not form:winid("log")
  )
  assert(form:toggle_zoom("detail"))
  wait(function()
    return form:orientation() == "vertical"
      and form:winid("routes")
      and form:winid("log")
      and data.tree:current_id(data.routes()) == "A"
  end, "restore three panes in portrait")
  assert(vim.deep_equal(old, view(data.routes())))
  resize(120, 40)
  wait(function()
    return form:orientation() == "horizontal"
  end, "restore horizontal")
end

local function filter(ui, data)
  local log = data.log
  for i = 1, 50 do
    log:append("row " .. i .. "\n")
  end
  wait(function()
    return api.nvim_buf_line_count(log:bufnr()) == 50
  end, "initial log")
  local change
  local prompt = ui.prompt({
    client = "routes",
    title = "Filter",
    on_change = function(value)
      change = value
      log:append("filtered " .. value .. "\n")
    end,
  }, function(value)
    assert(value == nil)
  end)
  local draft = api.nvim_get_current_buf()
  api.nvim_buf_set_lines(draft, 0, -1, true, { "Route" })
  api.nvim_exec_autocmds("TextChangedI", { buffer = draft })
  api.nvim_exec_autocmds("SafeState", {})
  wait(function()
    return change == "Route" and api.nvim_buf_line_count(log:bufnr()) == 51
  end, "filter while streaming")
  assert(prompt:is_open() and line(draft) == "Route")
  prompt:cancel()
  local win = assert(data.form:winid("log"))
  api.nvim_win_call(win, function()
    vim.fn.winrestview({ lnum = 10, topline = 7, col = 0 })
  end)
  local old = view(win)
  local tick = api.nvim_buf_get_changedtick(log:bufnr())
  log:pause()
  log:append("a\nb\nc\n")
  return function()
    assert(api.nvim_buf_get_changedtick(log:bufnr()) == tick, "paused log changed")
    assert(vim.deep_equal(log:resume(), { unread = 3, truncated = false }))
    wait(function()
      return api.nvim_buf_line_count(log:bufnr()) == 54
    end, "log resume")
    assert(vim.deep_equal(api.nvim_buf_get_lines(log:bufnr(), 51, -1, true), { "a", "b", "c" }))
    assert(vim.deep_equal(old, view(win)), "log reader moved")
  end
end

local function approve(api2, data)
  local backend = { id = "A", name = "Route A", version = "v3" }
  local function spec(version)
    local lines = {}
    for i = 1, 40 do
      lines[i] = version .. " change " .. i
    end
    return { review = { id = "A", name = "Route A", version = version }, lines = lines }
  end
  local function keys(sequence)
    api.nvim_feedkeys(api.nvim_replace_termcodes(sequence, true, true, true), "mx", false)
  end
  local requests, executed = {}, {}
  local delay = 80
  local ui = require("devon")
  local permission = ui.guard.token()
  local handle = review(api2, {
    client = "routes",
    title = "Apply route change?",
    preview = spec("v1"),
    cancel_on = permission,
    bind = { widget = data.tree, id = "A" },
    arm_delay_ms = delay,
    on_regenerate = function(h, token)
      requests[token] = function(version)
        h:update({ preview = spec(version), enabled = true }, token)
      end
    end,
  }, function(record)
    assert(not permission:is_cancelled() and vim.deep_equal(record, backend))
    table.insert(executed, record)
  end)
  local choice = "cancel"
  handle:on("select", function(value)
    choice = value
  end)
  local first = handle:mark_stale("Change 1")
  wait(function()
    return requests[first]
  end, "first regeneration")
  local second = handle:mark_stale("Change 2")
  wait(function()
    return requests[second]
  end, "second regeneration")
  assert(first ~= second)
  requests[second]("v3")
  requests[first]("v2")
  local function current()
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      local cfg = api.nvim_win_get_config(win)
      if
        cfg.relative ~= ""
        and not cfg.hide
        and line(api.nvim_win_get_buf(win)):find("v3 change 1", 1, true)
      then
        return view(win)[1] == 1
      end
    end
    return false
  end
  wait(current, "current review was not displayed")
  assert(data.tree:select_by_id("B", data.routes()))
  keys("l")
  assert(choice == "cancel" and not handle:approved() and #executed == 0)
  local start = vim.uv.hrtime()
  wait(function()
    return vim.uv.hrtime() - start >= delay * 1e6
  end, "review delay")
  assert(current() and data.tree:current_id(data.routes()) == "B" and choice == "cancel")
  -- The scheduled timer callback may run after the elapsed-time boundary.
  -- Require an actual selection event before submitting the choice.
  wait(function()
    if choice == "cancel" then
      keys("l")
    end
    return choice == "confirm"
  end, "review did not accept an explicit selection")
  keys("<CR>")
  wait(function()
    return not handle:is_open()
  end, "approval still pending")
  assert(vim.deep_equal(executed, { backend }) and vim.deep_equal(handle:approved(), backend))
end

local function finish(ui, builds, data, first)
  local second = first == "routes" and "fixture" or "routes"
  local file = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(file, 0, -1, true, { "ordinary text" })
  local file_tick = api.nvim_buf_get_changedtick(file)
  local survivor =
    ui.layout.new({ client = second, panes = { { name = "code", role = "code", bufnr = file } } })
  assert(survivor:open())
  local draft = ui.prompt({ client = second, default = "kept" }, function(value)
    assert(value == nil)
  end)
  local buf = api.nvim_get_current_buf()
  local old = view(survivor:winid("code"))
  local failing = ui.layout.new({
    client = first,
    panes = { { name = "retry" } },
    on_close = function()
      error("retry cleanup")
    end,
  })
  assert(failing:open())
  local ok, err = pcall(ui.close_all, { client = first })
  assert(not ok and tostring(err):find("retry cleanup", 1, true), tostring(err))
  ui.close_all({ client = first })
  assert(draft:is_open() and line(buf) == "kept" and vim.bo[buf].modifiable)
  assert(vim.deep_equal(view(survivor:winid("code")), old))
  assert(api.nvim_buf_get_changedtick(file) == file_tick)
  draft:cancel()
  if second == "routes" then
    assert(data.form:is_open() and data.tree:select_by_id("A", data.routes()))
  else
    assert(
      builds.layout:is_open() and builds.table:select_by_id("42", builds.layout:winid("builds"))
    )
  end
  ui.close_all({ client = second })
  assert(not builds.layout:is_open() and not data.form:is_open())
  assert(api.nvim_buf_get_changedtick(file) == file_tick and line(file) == "ordinary text")
  api.nvim_buf_delete(file, { force = true })
  local tasks = ui.status_items()
  assert(#tasks == 2 and not tasks[1].done and not tasks[2].done)
  for i, name in ipairs({ first, second }) do
    ui.notify("done", nil, { key = name .. ":job", status = "success", clear_after_ms = 1 })
    wait(function()
      return #ui.status_items() == 2 - i
    end, "independent expiry")
    if i == 1 then
      local other = ui.status_items()[1]
      assert(other.key == second .. ":job" and not other.done)
    end
  end
end

function M.run(ui, mode, scenario, legacy, resize)
  M.check_queries(ui, M.PUBLIC_LEVEL)
  local configured, events = 0, {}
  local setup = ui.setup
  ui.setup = function(opts)
    configured = configured + 1
    return setup(opts)
  end
  api.nvim_create_autocmd("Progress", {
    callback = function(e)
      table.insert(events, e.data)
    end,
  })
  local function host()
    local native = scenario ~= "fallback"
    local opts = {
      icons = "unicode",
      highlights = function()
        return {
          DevonAccent = "Title",
          DevonInfo = { fg = 0x456789, ctermfg = 4 },
          DevonMuted = "Normal",
        }
      end,
    }
    if native then
      assert(ui.has("status.native_progress"))
      opts.progress_sink = "native"
    end
    ui.setup(opts)
  end
  assert(vim.fn.hlexists("DevonNormal") == 0)
  if mode == "host-first" then
    host()
  end
  local builds, data, api2
  if scenario == "fallback" then
    M.check_fallback(M.control(1), "API level")
    for _, missing in ipairs(M.additions) do
      M.check_fallback(M.control(2, missing), missing)
    end
    assert(negotiate(M.control(2)))
  else
    builds = legacy()
    api2 = implementation(ui)
    data = open_console(api2)
  end
  if mode == "client-first" then
    host()
  end
  api.nvim_exec_autocmds("ColorScheme", {})
  assert(vim.tbl_count(ui.testing.count_hl_groups()) == 21)
  assert(#api.nvim_get_autocmds({ event = "ColorScheme", group = "DevonTheme" }) == 1)
  local function highlight(name)
    return api.nvim_get_hl(0, { name = name, link = true })
  end
  assert(highlight("DevonMuted").link == "WarningMsg")
  if mode ~= "standalone" then
    assert(highlight("DevonAccent").link == "Title" and highlight("DevonInfo").ctermfg == 4)
  end
  if data then
    ui.notify("building", nil, { key = "fixture:job", percent = 37 })
    ui.notify("probing", nil, { key = "routes:job", percent = 37 })
    if mode == "standalone" then
      assert(#events == 0)
    else
      assert(#events == 2 and events[1].id ~= events[2].id)
    end
    zoom(data, resize)
    local resume = filter(ui, data)
    approve(api2, data)
    resume()
    finish(ui, builds, data, scenario == "routes" and "routes" or "fixture")
    if mode ~= "standalone" then
      assert(#events == 4 and events[3].status == "success" and events[4].status == "success")
    end
  end
  assert(configured == (mode == "standalone" and 0 or 1))
  ui.setup = setup
  M.check_queries(ui, M.PUBLIC_LEVEL)
end

return M
