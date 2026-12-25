-- Offline pure-native real-world scenario suite (S1, S2, S3, and offline S5).
-- Runnable via `tests/run.sh tests/test_real_scenarios.lua` or directly with:
--   <nvim> --headless -u NONE -i NONE --noplugin -l tests/test_real_scenarios.lua

local api, fn, uv = vim.api, vim.fn, vim.uv

-- Bootstrap repo root onto runtimepath when invoked directly with `-l`.
local function bootstrap_rtp()
  local script = arg and arg[0] or debug.getinfo(1, "S").source:sub(2)
  local tests_dir = fn.fnamemodify(script, ":p:h")
  local root = fn.fnamemodify(tests_dir, ":h")
  if #api.nvim_get_runtime_file("lua/devon/init.lua", false) == 0 then
    vim.opt.rtp:prepend(root)
  end
  return root
end

local repo_root = bootstrap_rtp()
local gen = dofile(repo_root .. "/tests/helpers/scenario_gen.lua")
local compat = dofile(repo_root .. "/tests/helpers/compat_probe.lua")

local profile_name, cfg = gen.resolve_profile()
local mode = vim.env.DEVON_COMPAT_MODE or "strict"
assert(
  mode == "strict" or mode == "nightly",
  string.format("invalid DEVON_COMPAT_MODE %q (expected 'strict' or 'nightly')", tostring(mode))
)
local scope = vim.env.DEVON_SCOPE or "local_trial"

-- Built-in Tree-sitter preflight (hard-fail, never silently skip).
local function assert_ts_parser(lang)
  local ok, added, err = pcall(vim.treesitter.language.add, lang)
  assert(
    ok and added == true,
    string.format(
      "required built-in tree-sitter parser %q unavailable (ok=%s added=%s err=%s)",
      lang,
      tostring(ok),
      tostring(added),
      tostring(err)
    )
  )
end

assert_ts_parser("c")
assert_ts_parser("lua")
local has_nvim_013 = fn.has("nvim-0.13") == 1
if has_nvim_013 then
  assert_ts_parser("diff")
end

-- Install deprecation probe BEFORE requiring devon or running any scenario.
local probe = compat.install_deprecate_probe()
local env = compat.collect_environment({ network_isolated = true })

local saved_globals = {
  winborder = vim.o.winborder,
  mouse = vim.o.mouse,
  clipboard = vim.o.clipboard,
  columns = vim.o.columns,
  lines = vim.o.lines,
  ambiwidth = vim.o.ambiwidth,
  syntax = vim.g.syntax_on,
}

local function restore_globals()
  vim.o.winborder = saved_globals.winborder
  vim.o.mouse = saved_globals.mouse
  vim.o.clipboard = saved_globals.clipboard
  vim.o.columns = saved_globals.columns
  vim.o.lines = saved_globals.lines
  vim.o.ambiwidth = saved_globals.ambiwidth
end

local function count_uv_handles()
  local n = 0
  uv.walk(function()
    n = n + 1
  end)
  return n
end

local function checkpoint()
  local done = false
  vim.schedule(function()
    done = true
  end)
  assert(
    vim.wait(1500, function()
      return done
    end, 1),
    "scheduled checkpoint did not run"
  )
end

local function wait_for(predicate, label, timeout_ms)
  assert(vim.wait(timeout_ms or 3000, predicate, 1), label)
end

local function drain_widget(widget)
  wait_for(function()
    return not (widget.paint_pending or widget.pending_recovery or widget.cursor_pending)
  end, "row widget work did not drain")
  checkpoint()
end

local function buf_lines(bufnr)
  return api.nvim_buf_get_lines(bufnr, 0, -1, true)
end

local function safe_delete_buf(bufnr)
  if bufnr and api.nvim_buf_is_valid(bufnr) then
    pcall(api.nvim_buf_delete, bufnr, { force = true })
  end
end

local function safe_close_win(winid)
  if winid and api.nvim_win_is_valid(winid) then
    pcall(api.nvim_win_close, winid, true)
  end
end

local function border_chars(border_name)
  local b = api.nvim_open_win(api.nvim_create_buf(false, true), false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = 10,
    height = 4,
    border = border_name,
  })
  local cfg_border = api.nvim_win_get_config(b).border
  local scratch = api.nvim_win_get_buf(b)
  safe_close_win(b)
  safe_delete_buf(scratch)
  return cfg_border
end

-- Helper to create a real normal file buffer (buftype = "") in a temp dir.
local function create_temp_file_buf(dir, filename, lines)
  local path = dir .. "/" .. filename
  local bufnr = api.nvim_create_buf(true, false)
  api.nvim_buf_set_name(bufnr, path)
  vim.bo[bufnr].buftype = ""
  vim.bo[bufnr].swapfile = false
  vim.bo[bufnr].modifiable = true
  vim.bo[bufnr].undolevels = 1000
  api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].modified = false
  return bufnr, path
end

-- Record zero side effects on require("devon") before any UI operation.
local autocmds_before_require = api.nvim_get_autocmds({})
local handles_before_require = count_uv_handles()
local devon = require("devon")
assert(devon.api_level == 2, "expected api_level 2")
assert(devon.has("preview.follow"), "missing preview.follow feature")
assert(devon.has("tree.update_node"), "missing tree.update_node feature")
assert(devon.has("tree.columns"), "missing tree.columns feature")
assert(devon.has("tree.on_expand"), "missing tree.on_expand feature")
assert(devon.has("log.pause"), "missing log.pause feature")
assert(devon.has("layout.toggle_zoom"), "missing layout.toggle_zoom feature")
assert(devon.has("health"), "missing health feature")
assert(fn.hlexists("DevonNormal") == 0, "require('devon') must not register highlights")
assert(
  vim.deep_equal(autocmds_before_require, api.nvim_get_autocmds({})),
  "require('devon') must not register autocmds"
)
assert(count_uv_handles() == handles_before_require, "require('devon') must not start timers")
assert(vim.o.winborder == saved_globals.winborder, "require('devon') mutated winborder")
assert(vim.o.mouse == saved_globals.mouse, "require('devon') mutated mouse")
assert(vim.o.clipboard == saved_globals.clipboard, "require('devon') mutated clipboard")
assert(not devon._setup_called, "standalone mode must start before devon.setup()")

local runs = {}
local metrics = {}

local function make_command_label(scenario_id, mode_label)
  return string.format(
    "DEVON_PROFILE=%s DEVON_COMPAT_MODE=%s nvim --headless -u NONE -i NONE --noplugin -l tests/test_real_scenarios.lua #%s:%s",
    profile_name,
    mode,
    scenario_id,
    mode_label
  )
end

local function execute_scenario(scenario_id, mode_label, fn_body)
  local passed = 0
  local total = 0
  local function check(cond, msg)
    total = total + 1
    if not cond then
      error(msg or "assertion failed", 2)
    end
    passed = passed + 1
  end

  local t0 = uv.hrtime()
  local ok, err = xpcall(function()
    fn_body(check)
  end, debug.traceback)
  local elapsed_ms = (uv.hrtime() - t0) / 1e6

  pcall(devon.close_all)
  restore_globals()

  local status = ok and "pass" or "fail"
  if not ok then
    total = math.max(total, passed + 1)
  end
  runs[#runs + 1] = compat.scenario_run({
    scenario = scenario_id .. ":" .. mode_label,
    layer = "headless",
    profile = { tier = profile_name, scope = scope },
    environment = env,
    status = status,
    assertions = {
      passed = passed,
      total = total,
      command = make_command_label(scenario_id, mode_label),
      exit_code = ok and 0 or 1,
      failure_summary = ok and vim.NIL or tostring(err),
    },
  })
  return ok, elapsed_ms
end

--------------------------------------------------------------------------------
-- S1 · Large Code + Built-in Tree-sitter Preview & Borrowed role="code"
--------------------------------------------------------------------------------
local function scenario_s1(mode_label, check)
  vim.o.columns = 120
  vim.o.lines = 36

  local tmp_dir = fn.tempname()
  assert(fn.mkdir(tmp_dir, "p") == 1, "failed to create temp dir for S1")

  local c_buf, lua_buf, diff_buf, reader_win, tbl, layout, controller
  local cleanup = function()
    if controller then
      pcall(controller.destroy, controller)
    end
    if layout then
      pcall(layout.destroy, layout)
    end
    if tbl then
      pcall(tbl.destroy, tbl)
    end
    safe_close_win(reader_win)
    safe_delete_buf(c_buf)
    safe_delete_buf(lua_buf)
    safe_delete_buf(diff_buf)
    fn.delete(tmp_dir, "rf")
  end

  local ok, err = xpcall(function()
    c_buf = create_temp_file_buf(tmp_dir, "sample.c", gen.c_source(cfg.c_lines))
    lua_buf = create_temp_file_buf(tmp_dir, "sample.lua", gen.lua_source(cfg.lua_lines))
    diff_buf = create_temp_file_buf(tmp_dir, "sample.diff", gen.diff_source(cfg.diff_lines))

    vim.treesitter.start(c_buf, "c")
    vim.treesitter.start(lua_buf, "lua")
    if has_nvim_013 then
      vim.treesitter.start(diff_buf, "diff")
      check(
        vim.treesitter.highlighter.active[diff_buf] ~= nil,
        "0.13+ diff buffer must have active Tree-sitter highlighter"
      )
    else
      vim.bo[diff_buf].filetype = "diff"
      vim.cmd("syntax on")
    end

    check(
      vim.treesitter.highlighter.active[c_buf] ~= nil,
      "c_buf must have active Tree-sitter highlighter"
    )
    check(
      vim.treesitter.highlighter.active[lua_buf] ~= nil,
      "lua_buf must have active Tree-sitter highlighter"
    )

    -- Create an ordinary reader window on c_buf to hold fold/view options and user state.
    reader_win = api.nvim_open_win(c_buf, false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 80,
      height = 18,
      border = "none",
    })
    api.nvim_win_call(reader_win, function()
      vim.wo.foldmethod = "expr"
      vim.wo.foldexpr = "v:lua.vim.treesitter.foldexpr()"
      vim.cmd("normal! 20Gma")
      -- Create a distinct undo entry while preserving exact fixture lines after edit.
      vim.bo[c_buf].undolevels = 1000
      api.nvim_buf_set_lines(c_buf, 0, 1, false, { "/* temp edit for undo seq */" })
      vim.cmd("silent undo")
    end)

    local user_ns = api.nvim_create_namespace("devon_s1_user_mark")
    local user_mark_id = api.nvim_buf_set_extmark(c_buf, user_ns, 10, 0, {
      end_col = 5,
      hl_group = "Comment",
    })

    local function snapshot_code_buf(bufnr, winid)
      local snap = {
        lines = buf_lines(bufnr),
        tick = api.nvim_buf_get_changedtick(bufnr),
        modifiable = vim.bo[bufnr].modifiable,
        ts_active = vim.treesitter.highlighter.active[bufnr] ~= nil,
        extmarks = api.nvim_buf_get_extmarks(bufnr, user_ns, 0, -1, { details = true }),
        mark_a = api.nvim_buf_get_mark(bufnr, "a"),
        undo = api.nvim_buf_call(bufnr, fn.undotree),
      }
      if winid then
        api.nvim_win_call(winid, function()
          snap.foldmethod = vim.wo.foldmethod
          snap.foldexpr = vim.wo.foldexpr
        end)
      end
      return snap
    end

    local c_before = snapshot_code_buf(c_buf, reader_win)
    local lua_before = snapshot_code_buf(lua_buf, nil)
    check(c_before.undo.seq_last >= 1, "c_buf must have recorded undo sequence")
    check(user_mark_id > 0, "custom extmark created on c_buf")

    tbl = devon.table.new({
      show_header = false,
      columns = { { id = "name", title = "File", flex = 1 } },
    })
    tbl:render({
      { id = "c", cells = { name = "sample.c" }, data = { bufnr = c_buf } },
      { id = "lua", cells = { name = "sample.lua" }, data = { bufnr = lua_buf } },
      { id = "diff", cells = { name = "sample.diff" }, data = { bufnr = diff_buf } },
    })

    layout = devon.layout.new({
      client = "s1_" .. mode_label,
      orientation = "horizontal",
      width = 110,
      height = 28,
      panes = {
        { name = "list", widget = tbl, size = { cells = 24 } },
        { name = "detail" },
      },
    })
    check(layout:open() == true, "S1 layout opened")
    drain_widget(tbl)

    local detail_pane = layout:pane("detail")
    local list_win = assert(layout:winid("list"))
    local requests = {}
    local rebind_events = {}
    layout.on_pane_rebind = function(pane_name, winid)
      if pane_name == "detail" and winid then
        rebind_events[#rebind_events + 1] = detail_pane:bufnr()
      end
    end

    controller = devon.preview.follow(tbl:selection_source(), detail_pane, function(id, ctx, done)
      requests[#requests + 1] = { id = id, bufnr = ctx.item.bufnr, done = done, token = ctx.token }
    end, { debounce_ms = 0 })

    local function wait_req(expected_id, min_count)
      wait_for(function()
        return #requests >= min_count and requests[#requests].id == expected_id
      end, "expected preview request for " .. expected_id)
      return requests[#requests]
    end

    -- Initial selection is "c"; switch rapidly c -> lua -> diff -> c.
    local req_c1 = wait_req("c", 1)
    check(tbl:select_by_id("lua", list_win), "select lua")
    local req_lua = wait_req("lua", 2)
    check(tbl:select_by_id("diff", list_win), "select diff")
    local req_diff = wait_req("diff", 3)
    check(tbl:select_by_id("c", list_win), "select c again")
    local req_c2 = wait_req("c", 4)
    check(req_c2.token > req_c1.token, "latest request has strictly higher token")

    -- Deliver latest first, then deliver all stale callbacks LATE.
    req_c2.done({ bufnr = c_buf })
    wait_for(function()
      return detail_pane:bufnr() == c_buf
    end, "detail pane should borrow c_buf")

    local rebinds_after_latest = #rebind_events
    req_c1.done({ bufnr = c_buf })
    req_lua.done({ bufnr = lua_buf })
    req_diff.done({ bufnr = diff_buf })
    checkpoint()

    check(#rebind_events == rebinds_after_latest, "0 stale overwrites after late callbacks")
    check(detail_pane:bufnr() == c_buf, "detail pane still displays c_buf after late callbacks")

    -- Remote scrolling while preview displays borrowed c_buf.
    local detail_win = assert(detail_pane:winid())
    local top_before = api.nvim_win_call(detail_win, fn.winsaveview).topline
    controller:scroll(5)
    local top_down = api.nvim_win_call(detail_win, fn.winsaveview).topline
    check(top_down > top_before, "remote scroll down moved topline")
    controller:scroll(-3)
    local top_up = api.nvim_win_call(detail_win, fn.winsaveview).topline
    check(top_up < top_down and top_up > top_before, "remote scroll up moved topline back")

    -- Zoom detail pane, resize, and unzoom.
    check(layout:toggle_zoom("detail") == true, "zoom detail pane")
    check(layout:winid("detail") ~= nil and layout:winid("list") == nil, "list hidden when zoomed")
    vim.o.columns = 96
    vim.o.lines = 26
    api.nvim_exec_autocmds("VimResized", {})
    checkpoint()
    check(layout:toggle_zoom() == true, "unzoom layout")
    wait_for(function()
      return layout:winid("detail") ~= nil and layout:winid("list") ~= nil
    end, "both panes restored after unzoom")

    -- Teardown controller and layout, then verify caller buffers are 100% intact.
    controller:destroy()
    controller = nil
    layout:destroy()
    layout = nil
    tbl:destroy()
    tbl = nil

    local c_after = snapshot_code_buf(c_buf, reader_win)
    local lua_after = snapshot_code_buf(lua_buf, nil)
    check(vim.deep_equal(c_before.lines, c_after.lines), "c_buf lines 100% intact")
    check(c_before.tick == c_after.tick, "c_buf changedtick intact")
    check(c_after.ts_active, "c_buf Tree-sitter highlighter still active")
    check(c_before.foldmethod == c_after.foldmethod, "c_buf foldmethod intact")
    check(c_before.foldexpr == c_after.foldexpr, "c_buf foldexpr intact")
    check(vim.deep_equal(c_before.extmarks, c_after.extmarks), "c_buf custom extmark intact")
    check(vim.deep_equal(c_before.mark_a, c_after.mark_a), "c_buf named mark 'a intact")
    check(c_before.modifiable == c_after.modifiable, "c_buf modifiable intact")
    check(vim.deep_equal(c_before.undo, c_after.undo), "c_buf undo sequence intact")

    check(vim.deep_equal(lua_before.lines, lua_after.lines), "lua_buf lines 100% intact")
    check(lua_before.tick == lua_after.tick, "lua_buf changedtick intact")
    check(lua_after.ts_active, "lua_buf Tree-sitter highlighter still active")
    check(lua_before.modifiable == lua_after.modifiable, "lua_buf modifiable intact")
  end, debug.traceback)

  cleanup()
  if not ok then
    error(err, 0)
  end
end

--------------------------------------------------------------------------------
-- S2 · Large Deep File Tree + Narrow 40% Indent Clamping
--------------------------------------------------------------------------------
local function scenario_s2(mode_label, check)
  local roots, meta = gen.file_tree({ nodes = cfg.tree_nodes, depth = cfg.tree_depth })
  local pending_loads = {}
  local tree, layout, watcher

  local cleanup = function()
    if watcher then
      watcher.stop()
    end
    if layout then
      pcall(layout.destroy, layout)
    end
    if tree then
      pcall(tree.destroy, tree)
    end
  end

  local ok, err = xpcall(function()
    tree = devon.tree.new({
      indent = 2,
      columns = {
        { id = "latency", title = "Lat", min_width = 5, align = "right" },
        { id = "size", title = "Size", min_width = 5, align = "right" },
      },
      on_expand = function(id, done)
        pending_loads[id] = { id = id, done = done }
      end,
    })
    tree:render(roots)

    local function find_line_by_id(source, bufnr, target_id)
      local count = api.nvim_buf_line_count(bufnr)
      for lnum = 1, count do
        if source.id_at(lnum) == target_id then
          return lnum, api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, true)[1]
        end
      end
      return nil, nil
    end

    -- Verify 40% indent clamping at both 60x20 and 80x24 narrow float layouts.
    -- Open with width=80, height=24 while editor is 60x20 (clamped to 60x20),
    -- then resize editor to 80x24 and trigger VimResized to verify both sizes.
    vim.o.columns = 60
    vim.o.lines = 20
    layout = devon.layout.new({
      client = "s2_" .. mode_label,
      mode = "float",
      orientation = "single",
      width = 80,
      height = 24,
      panes = { { name = "tree", widget = tree } },
    })
    check(layout:open() == true, "S2 layout opened at 60x20")

    for _, dims in ipairs({ { 60, 20 }, { 80, 24 } }) do
      local w, h = dims[1], dims[2]
      if vim.o.columns ~= w or vim.o.lines ~= h then
        vim.o.columns = w
        vim.o.lines = h
        api.nvim_exec_autocmds("VimResized", {})
        wait_for(function()
          local cur_win = layout:winid("tree")
          return cur_win ~= nil and api.nvim_win_get_width(cur_win) >= w - 2
        end, string.format("float resized to %dx%d", w, h))
        checkpoint()
      end
      drain_widget(tree)
      local winid_check = assert(layout:winid("tree"))
      local win_w = api.nvim_win_get_width(winid_check)
      check(win_w <= w, string.format("float width %d fits within editor width %d", win_w, w))
      local bufnr = layout:pane("tree"):bufnr()
      -- Ensure the repaint for this exact window width has finished before inspecting lines.
      wait_for(function()
        local first = api.nvim_buf_get_lines(bufnr, 0, 1, true)[1] or ""
        return not (tree.paint_pending or tree.pending_recovery or tree.cursor_pending)
          and fn.strdisplaywidth(first) >= win_w - 4
      end, string.format("tree repainted at width %d", win_w))
      local source = tree:selection_source()
      local deep_lnum, deep_line = find_line_by_id(source, bufnr, meta.deep_leaf_id)
      check(deep_lnum ~= nil and deep_line ~= nil, "deep leaf rendered at " .. w .. "x" .. h)
      local label_start = deep_line:find("deep_leaf_", 1, true)
      check(label_start ~= nil, "deep leaf label present at " .. w .. "x" .. h)
      local prefix = deep_line:sub(1, label_start - 1)
      local leading = deep_line:match("^( *)") or ""
      -- Expected 1-cell clamped indent without indent_guide characters (check prefix before label
      -- so telemetry column separators like '|' do not cause a false positive).
      -- Unclamped indent=2 at depth=16 would be >= 32 cells; clamped is 1*depth + padding + twistie.
      check(
        not prefix:find("│", 1, true) and not prefix:find("|", 1, true),
        string.format("deep leaf must omit indent guide at %dx%d: %q", w, h, prefix)
      )
      check(
        #leading >= cfg.tree_depth and #leading <= cfg.tree_depth + 4,
        string.format(
          "deep leaf expected clamped 1-cell indent (~%d spaces) at %dx%d, got %d: %q",
          cfg.tree_depth,
          w,
          h,
          #leading,
          prefix
        )
      )
    end

    -- Stay at 80x24 for write count, batch update, and lazy expansion checks.
    local winid = assert(layout:winid("tree"))
    local bufnr = layout:pane("tree"):bufnr()
    local source = tree:selection_source()

    local selected_id = meta.sample_ids[1]
    check(tree:select_by_id(selected_id, winid), "selected stable sample ID")
    drain_widget(tree)

    watcher = compat.watch_buf_writes(bufnr)
    tree:render(vim.deepcopy(roots))
    drain_widget(tree)
    local noop_writes = watcher.count()
    check(noop_writes == 0, "no-op tree re-render must perform 0 buffer writes")

    -- Collect 20 sample_ids to batch-update and pick an unrelated visible line for mark 'b.
    local batch_ids = {}
    local batch_set = {}
    for i = 1, math.min(20, #meta.sample_ids) do
      local id = meta.sample_ids[i]
      batch_ids[#batch_ids + 1] = id
      batch_set[id] = true
    end
    check(#batch_ids == 20, "expected 20 sample_ids for batch update")

    local unrelated_lnum
    local count = api.nvim_buf_line_count(bufnr)
    for lnum = 1, count do
      local rid = source.id_at(lnum)
      if rid and not batch_set[rid] then
        unrelated_lnum = lnum
        break
      end
    end
    check(unrelated_lnum ~= nil, "found unrelated visible line for mark 'b")
    local unrelated_before =
      api.nvim_buf_get_lines(bufnr, unrelated_lnum - 1, unrelated_lnum, true)[1]
    api.nvim_buf_set_mark(bufnr, "b", unrelated_lnum, 0, {})

    watcher.reset()
    tree:batch(function()
      for i, id in ipairs(batch_ids) do
        tree:update_node(id, {
          columns = {
            latency = { text = string.format("%dms", 900 + i), hl = "DevonOk", align = "right" },
          },
        })
      end
    end)
    drain_widget(tree)
    local batch_writes = watcher.count()

    check(tree:current_id(winid) == selected_id, "cursor stayed on selected stable ID after batch")
    local updated_text_seen = false
    for i, id in ipairs(batch_ids) do
      local node = tree:get(id)
      local want = string.format("%dms", 900 + i)
      check(node.columns.latency.text == want, "updated node telemetry stored for " .. id)
      local lnum, rendered = find_line_by_id(source, bufnr, id)
      if lnum and rendered and rendered:find(want, 1, true) then
        updated_text_seen = true
      end
    end
    check(updated_text_seen, "updated telemetry text rendered on visible tree line")
    local unrelated_after =
      api.nvim_buf_get_lines(bufnr, unrelated_lnum - 1, unrelated_lnum, true)[1]
    check(unrelated_before == unrelated_after, "unrelated line untouched during batch update")
    check(
      vim.deep_equal({ unrelated_lnum, 0 }, api.nvim_buf_get_mark(bufnr, "b")),
      "named mark 'b intact after batch update"
    )

    -- Concurrent on_expand on two lazy branches; collapse one mid-flight and reply out of order.
    local b1 = assert(meta.lazy_branch_ids[1], "missing lazy branch 1")
    local b2 = assert(meta.lazy_branch_ids[2], "missing lazy branch 2")
    tree:expand(b1)
    tree:expand(b2)
    wait_for(function()
      return pending_loads[b1] ~= nil and pending_loads[b2] ~= nil
    end, "both lazy branch requests fired")

    tree:collapse(b1)
    drain_widget(tree)

    -- Deliver collapsed branch FIRST, still-expanded branch SECOND.
    pending_loads[b1].done(gen.lazy_children(b1, 1))
    pending_loads[b2].done(gen.lazy_children(b2, 1))
    drain_widget(tree)

    check(tree:get(b1 .. "/lazy_1") == nil, "collapsed branch did not inject stale children")
    local b1_lnum = find_line_by_id(source, bufnr, b1 .. "/lazy_1")
    check(b1_lnum == nil, "collapsed branch child not visible")
    check(tree:get(b2 .. "/lazy_1") ~= nil, "expanded branch loaded its lazy children")
    local b2_lnum = find_line_by_id(source, bufnr, b2 .. "/lazy_1")
    check(b2_lnum ~= nil, "expanded branch child rendered visibly")

    metrics[#metrics + 1] = compat.metric_sample({
      workload = "S2_tree",
      scenario = "S2:" .. mode_label,
      buf_writes = noop_writes,
      elapsed_ms = 0, -- filled by caller
      pty_bytes_active = vim.NIL,
      pty_bytes_idle = vim.NIL,
      notes = string.format(
        "nodes=%d depth=%d noop_writes=%d batch_writes=%d",
        cfg.tree_nodes,
        cfg.tree_depth,
        noop_writes,
        batch_writes
      ),
    })
  end, debug.traceback)

  cleanup()
  if not ok then
    error(err, 0)
  end
end

--------------------------------------------------------------------------------
-- S3 · Large Commit Table + Diff Preview & High-Volume Streaming Log
--------------------------------------------------------------------------------
local function scenario_s3(mode_label, check)
  vim.o.columns = 120
  vim.o.lines = 36

  local tbl, layout, controller, prompt_handle, log, log_win

  local cleanup = function()
    if prompt_handle and prompt_handle:is_open() then
      pcall(prompt_handle.cancel, prompt_handle)
    end
    if controller then
      pcall(controller.destroy, controller)
    end
    if layout then
      pcall(layout.destroy, layout)
    end
    if tbl then
      pcall(tbl.destroy, tbl)
    end
    if log then
      pcall(log.destroy, log)
    end
    safe_close_win(log_win)
  end

  local ok, err = xpcall(function()
    -- (a) Commit table + diff preview + real-time prompt filter
    local rows, diffs = gen.commit_rows(cfg.commits)
    local expected_perf = math.floor(cfg.commits / 4)

    tbl = devon.table.new({
      columns = {
        { id = "hash", title = "Hash", width = 8 },
        { id = "refs", title = "Refs", max_width = 14 },
        { id = "author", title = "Author", max_width = 12 },
        { id = "date", title = "Date", width = 16 },
        { id = "subject", title = "Subject", flex = 1 },
      },
    })
    tbl:render(rows)

    layout = devon.layout.new({
      client = "s3_" .. mode_label,
      orientation = "horizontal",
      width = 116,
      height = 28,
      panes = {
        { name = "commits", widget = tbl, size = { ratio = 0.6 } },
        { name = "diff" },
      },
    })
    check(layout:open() == true, "S3 commit layout opened")
    drain_widget(tbl)

    local commits_win = assert(layout:winid("commits"))
    check(tbl:select_by_id("c000001", commits_win), "selected initial commit c000001")
    drain_widget(tbl)

    local diff_pane = layout:pane("diff")
    controller = devon.preview.follow(tbl:selection_source(), diff_pane, function(id)
      return { lines = diffs[id] or gen.commit_diff(id), filetype = "diff" }
    end, { debounce_ms = 0 })

    wait_for(function()
      local text = table.concat(buf_lines(diff_pane:bufnr()), "\n")
      return text:find("c000001", 1, true) ~= nil
    end, "initial commit diff preview rendered c000001")

    local filtered_count = #rows
    local changes_seen = {}
    local errmsg_before = vim.v.errmsg
    prompt_handle = devon.prompt({
      title = "Filter commits",
      anchor = { layout = layout, pane = "commits" },
      debounce_ms = 0,
      join_newlines = "",
      on_change = function(val)
        check(not vim.in_fast_event(), "prompt on_change runs on main loop")
        local needle = (val:gsub("\n", ""))
        changes_seen[#changes_seen + 1] = needle
        local out = {}
        for i = 1, #rows do
          local r = rows[i]
          if needle == "" or r.cells.subject:find(needle, 1, true) then
            out[#out + 1] = r
          end
        end
        filtered_count = #out
        tbl:render(out)
      end,
    }, function() end)

    local prompt_buf = api.nvim_get_current_buf()
    -- Paste "perf:" with newline to verify paste handling and no E565 textlock error.
    api.nvim_paste("pe", false, -1)
    api.nvim_paste("rf:\n", false, -1)
    api.nvim_exec_autocmds("TextChangedI", { buffer = prompt_buf })
    api.nvim_exec_autocmds("SafeState", { buffer = prompt_buf })
    wait_for(function()
      return filtered_count == expected_perf
    end, "prompt filter did not narrow rows to expected perf count")
    drain_widget(tbl)

    check(
      vim.v.errmsg == errmsg_before and not tostring(vim.v.errmsg):find("E565", 1, true),
      "prompt filter triggered no E565 error: " .. tostring(vim.v.errmsg)
    )
    check(filtered_count == expected_perf, "exact filtered perf commit count")
    local tbl_buf = api.nvim_win_get_buf(assert(layout:winid("commits")))
    check(
      api.nvim_buf_line_count(tbl_buf) == expected_perf + 1,
      "table buffer shows header + filtered rows"
    )
    wait_for(function()
      local text = table.concat(buf_lines(diff_pane:bufnr()), "\n")
      return text:find("c000001", 1, true) ~= nil
    end, "diff preview reflects top filtered perf commit")

    -- Replace filter with "fix(ui):" so top commit changes to c000002.
    api.nvim_buf_set_lines(prompt_buf, 0, -1, true, { "fix(ui):" })
    api.nvim_exec_autocmds("TextChangedI", { buffer = prompt_buf })
    api.nvim_exec_autocmds("SafeState", { buffer = prompt_buf })
    wait_for(function()
      local text = table.concat(buf_lines(diff_pane:bufnr()), "\n")
      return text:find("c000002", 1, true) ~= nil
    end, "diff preview updated to top filtered fix(ui) commit c000002")

    -- Restore full table cleanly.
    prompt_handle:cancel()
    prompt_handle = nil
    tbl:render(rows)
    drain_widget(tbl)
    check(
      api.nvim_buf_line_count(tbl_buf) == cfg.commits + 1,
      "full commit table restored after filter cancel"
    )

    controller:destroy()
    controller = nil
    layout:destroy()
    layout = nil
    tbl:destroy()
    tbl = nil

    -- (b) High-volume streaming log
    log = devon.log.new({
      max_lines = 400,
      max_queue_bytes = 32768,
      max_partial_bytes = 2048,
      flush_ms = 5,
      follow = true,
    })
    local log_buf = log:bufnr()

    log_win = api.nvim_open_win(log_buf, false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 100,
      height = 16,
      border = "none",
    })
    vim.wo[log_win].scrolloff = 0
    log:mount(log_win)

    local chunks = gen.log_chunks(cfg.log_lines)
    local batch_size = 32
    for i = 1, #chunks, batch_size do
      local batch = {}
      for j = i, math.min(i + batch_size - 1, #chunks) do
        batch[#batch + 1] = chunks[j]
      end
      log:append(batch)
    end
    wait_for(function()
      local lines = buf_lines(log_buf)
      return #lines == 400
        and lines[#lines]:find(string.format("line-%05d", cfg.log_lines), 1, true)
    end, "streaming log did not drain final batch")
    check(vim.bo[log_buf].undolevels == -1, "owned log buffer must have undolevels = -1")

    local streamed_lines = buf_lines(log_buf)
    check(#streamed_lines <= 400, "log respected max_lines = 400")
    local saw_cr_overwrite = false
    for _, line in ipairs(streamed_lines) do
      check(not line:find("\27", 1, true), "ANSI escape byte leaked into log: " .. line)
      check(not line:find("\r", 1, true), "carriage return leaked into log: " .. line)
      check(
        not line:find("progress 25%", 1, true) and not line:find("progress 70%", 1, true),
        "CR progress overwrite failed: " .. line
      )
      if line:find("同步完成", 1, true) then
        saw_cr_overwrite = true
      end
    end
    check(saw_cr_overwrite, "verified CR-overwritten final line present")

    -- Scroll reader up to a historic line and verify new chunks do not jump reader to tail.
    api.nvim_win_call(log_win, function()
      fn.winrestview({ lnum = 120, topline = 115, col = 0 })
    end)
    local historic_line = buf_lines(log_buf)[120]
    local historic_view = api.nvim_win_call(log_win, fn.winsaveview)
    log:append({
      "tail-extra-1\n",
      "tail-extra-2\n",
      "tail-extra-3\n",
      "tail-extra-4\n",
      "tail-extra-5\n",
    })
    wait_for(function()
      local lines = buf_lines(log_buf)
      return lines[#lines] == "tail-extra-5"
    end, "extra log lines did not drain")
    local after_append_view = api.nvim_win_call(log_win, fn.winsaveview)
    local anchored_line = buf_lines(log_buf)[after_append_view.lnum]
    check(
      anchored_line == historic_line and after_append_view.lnum < 400,
      string.format(
        "reader jumped while reviewing history (before=%d %q, after=%d %q)",
        historic_view.lnum,
        tostring(historic_line),
        after_append_view.lnum,
        tostring(anchored_line)
      )
    )

    -- Pause, burst overflow (> max_queue_bytes and > max_partial_bytes), resume.
    local paused_tick = api.nvim_buf_get_changedtick(log_buf)
    log:pause()
    local overflow_chunks = { string.rep("P", 4096) .. "\n" }
    for i = 1, 500 do
      overflow_chunks[#overflow_chunks + 1] =
        string.format("overflow-%04d %s\n", i, string.rep("x", 96))
    end
    overflow_chunks[#overflow_chunks + 1] = string.rep("Q", 3000)
    log:append(overflow_chunks)
    checkpoint()
    check(
      api.nvim_buf_get_changedtick(log_buf) == paused_tick,
      "paused log must not write to display buffer"
    )
    local res = log:resume()
    check(res.unread > 0, "resume reports unread > 0")
    check(res.truncated == true, "resume reports truncated == true after overflow")
    wait_for(function()
      local lines = buf_lines(log_buf)
      return #lines <= 400 and lines[#lines]:find("overflow-0500", 1, true) ~= nil
    end, "log did not drain after resume")
    local post_resume_lines = buf_lines(log_buf)
    check(#post_resume_lines <= 400, "log line bound enforced after overflow resume")
    local post_resume_view = api.nvim_win_call(log_win, fn.winsaveview)
    check(
      post_resume_view.lnum < #post_resume_lines,
      "reader position stayed away from tail after overflow resume"
    )
  end, debug.traceback)

  cleanup()
  if not ok then
    error(err, 0)
  end
end

--------------------------------------------------------------------------------
-- S5 · Offline Upgrade-Sensitive Checks
--------------------------------------------------------------------------------
local function scenario_s5_offline(mode_label, check)
  local is_host = (mode_label == "host")
  local tmp_dir = fn.tempname()
  assert(fn.mkdir(tmp_dir, "p") == 1, "failed to create temp dir for S5")
  local tmp_session = tmp_dir .. "/devon_test.vim"

  local pop_inherit, pop_override, code_buf, other_buf, ext_win1, ext_win2, code_layout, sess_buf
  local sess_layout, health_buf

  local cleanup = function()
    if pop_inherit then
      pcall(pop_inherit.destroy, pop_inherit)
    end
    if pop_override then
      pcall(pop_override.destroy, pop_override)
    end
    if code_layout then
      pcall(code_layout.destroy, code_layout)
    end
    if sess_layout then
      pcall(sess_layout.destroy, sess_layout)
    end
    safe_close_win(ext_win1)
    safe_close_win(ext_win2)
    safe_delete_buf(code_buf)
    safe_delete_buf(other_buf)
    safe_delete_buf(sess_buf)
    safe_delete_buf(health_buf)
    fn.delete(tmp_dir, "rf")
  end

  local ok, err = xpcall(function()
    -- 1. Read-only vim.o.winborder precedence & non-mutation.
    vim.o.winborder = "double"
    local expected_double = border_chars("double")
    local expected_single = border_chars("single")
    local expected_rounded = border_chars("rounded")

    pop_inherit = devon.popup({ width = 32, height = 8 })
    check(pop_inherit:open() ~= nil, "popup opened for winborder check")
    local actual_border = api.nvim_win_get_config(pop_inherit:winid()).border
    if is_host then
      check(
        vim.deep_equal(expected_single, actual_border),
        "host setup({ border = 'single' }) takes precedence over vim.o.winborder"
      )
    else
      check(
        vim.deep_equal(expected_double, actual_border),
        "standalone float inherits read-only vim.o.winborder = 'double'"
      )
    end
    check(vim.o.winborder == "double", "Devon must never mutate vim.o.winborder")

    pop_override = devon.popup({ width = 32, height = 8, border = "rounded" })
    check(pop_override:open() ~= nil, "popup opened with explicit instance border")
    check(
      vim.deep_equal(expected_rounded, api.nvim_win_get_config(pop_override:winid()).border),
      "instance border overrides setup() and vim.o.winborder"
    )
    check(vim.o.winborder == "double", "instance border did not mutate vim.o.winborder")
    pop_inherit:destroy()
    pop_inherit = nil
    pop_override:destroy()
    pop_override = nil

    -- 2. Multi-window shared borrowed role="code" buffer with diff + scrollbind + DiffUpdated.
    local lines_a, lines_b = {}, {}
    for i = 1, 30 do
      lines_a[i] = string.format("line %02d alpha", i)
      lines_b[i] = (i % 5 == 0) and string.format("line %02d beta!", i) or lines_a[i]
    end
    code_buf = create_temp_file_buf(tmp_dir, "code_a.lua", lines_a)
    other_buf = create_temp_file_buf(tmp_dir, "code_b.lua", lines_b)

    local q_calls, help_calls = 0, 0
    vim.keymap.set("n", "q", function()
      q_calls = q_calls + 1
    end, { buffer = code_buf })
    vim.keymap.set("n", "?", function()
      help_calls = help_calls + 1
    end, { buffer = code_buf })

    ext_win1 = api.nvim_open_win(code_buf, false, {
      relative = "editor",
      row = 0,
      col = 0,
      width = 45,
      height = 12,
      border = "none",
    })
    ext_win2 = api.nvim_open_win(other_buf, false, {
      relative = "editor",
      row = 0,
      col = 48,
      width = 45,
      height = 12,
      border = "none",
    })
    vim.wo[ext_win1].diff = true
    vim.wo[ext_win2].diff = true
    vim.wo[ext_win1].scrollbind = true
    vim.wo[ext_win2].scrollbind = true
    vim.wo[ext_win1].winhighlight = "Normal:Comment"

    local before_diff = {
      diff = vim.wo[ext_win1].diff,
      scrollbind = vim.wo[ext_win1].scrollbind,
      winhighlight = vim.wo[ext_win1].winhighlight,
      modifiable = vim.bo[code_buf].modifiable,
      undolevels = vim.bo[code_buf].undolevels,
    }

    code_layout = devon.layout.new({
      client = "s5_code_" .. mode_label,
      mode = "float",
      width = 60,
      height = 14,
      panes = { { name = "code", role = "code", bufnr = code_buf } },
    })
    check(code_layout:open() == true, "role='code' layout opened")
    local code_win = assert(code_layout:winid("code"))
    check(
      not vim.wo[code_win].winhighlight:find("DevonFocus", 1, true),
      "role='code' pane must not apply focus-cue winhighlight"
    )
    api.nvim_exec_autocmds("DiffUpdated", {})
    checkpoint()

    -- Verify user mappings q, ?, and macro recording still work on borrowed code_buf.
    api.nvim_set_current_win(code_win)
    api.nvim_feedkeys("q?", "mx", false)
    check(q_calls == 1, "borrowed role='code' preserved user q mapping")
    check(help_calls == 1, "borrowed role='code' preserved user ? mapping")
    api.nvim_win_set_cursor(code_win, { 1, 0 })
    -- Record a simple macro in register z moving down one line (avoid mapped q).
    fn.setreg("z", "j")
    api.nvim_feedkeys("@z", "mx", false)
    check(api.nvim_win_get_cursor(code_win)[1] == 2, "macro execution works in role='code'")

    check(vim.wo[ext_win1].diff == before_diff.diff, "diff option preserved")
    check(vim.wo[ext_win1].scrollbind == before_diff.scrollbind, "scrollbind option preserved")
    check(
      vim.wo[ext_win1].winhighlight == before_diff.winhighlight,
      "external window winhighlight preserved"
    )
    check(vim.bo[code_buf].modifiable == before_diff.modifiable, "modifiable preserved")
    check(vim.bo[code_buf].undolevels == before_diff.undolevels, "undolevels preserved")

    code_layout:destroy()
    code_layout = nil
    safe_close_win(ext_win1)
    ext_win1 = nil
    safe_close_win(ext_win2)
    ext_win2 = nil

    -- 3. :mksession hygiene.
    sess_buf = create_temp_file_buf(tmp_dir, "session_user.lua", { "return 42" })
    api.nvim_set_current_buf(sess_buf)
    sess_layout = devon.layout.new({
      client = "s5_session_" .. mode_label,
      panes = { { name = "panel" }, { name = "detail" } },
    })
    check(sess_layout:open() == true, "session hygiene layout opened")
    devon.close_all({ client = "s5_session_" .. mode_label })
    sess_layout = nil

    vim.cmd("mksession! " .. fn.fnameescape(tmp_session))
    local f = assert(io.open(tmp_session, "r"))
    local session_text = f:read("*a")
    f:close()
    check(not session_text:find("devon://", 1, true), "session file has no devon:// buffers")
    check(api.nvim_buf_is_valid(sess_buf), "user buffer survived close_all and mksession")
    check(buf_lines(sess_buf)[1] == "return 42", "user buffer content intact")

    -- 4. :checkhealth devon reports zero ERROR lines (handles async 0.13 health:// buffer).
    local wins_before = api.nvim_list_wins()
    local win_set = {}
    for _, w in ipairs(wins_before) do
      win_set[w] = true
    end
    vim.cmd("silent checkhealth devon")
    local health_lines
    wait_for(function()
      for _, b in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(b) then
          local name = api.nvim_buf_get_name(b)
          local lines = buf_lines(b)
          local text = table.concat(lines, "\n")
          if
            (name:match("^health://") or text:find("Devon UI kernel", 1, true))
            and text:find("Devon UI kernel", 1, true)
            and text:find("Devon has no plugin/ directory", 1, true)
          then
            health_buf = b
            health_lines = lines
            return true
          end
        end
      end
      return false
    end, "checkhealth devon populated Devon UI kernel report")
    check(health_lines ~= nil, "health report has Devon section")
    for _, line in ipairs(health_lines) do
      check(not line:match("^%- .*ERROR"), "checkhealth devon reported error: " .. line)
    end
    for _, w in ipairs(api.nvim_list_wins()) do
      if not win_set[w] then
        safe_close_win(w)
      end
    end
  end, debug.traceback)

  cleanup()
  if not ok then
    error(err, 0)
  end
end

--------------------------------------------------------------------------------
-- Execute all scenarios in both standalone and host-configured modes
--------------------------------------------------------------------------------
local function run_mode(mode_label)
  local ok1, t1 = execute_scenario("S1", mode_label, function(check)
    scenario_s1(mode_label, check)
  end)
  if ok1 then
    metrics[#metrics + 1] = compat.metric_sample({
      workload = "S1_preview",
      scenario = "S1:" .. mode_label,
      buf_writes = vim.NIL,
      elapsed_ms = t1,
      pty_bytes_active = vim.NIL,
      pty_bytes_idle = vim.NIL,
      notes = string.format("c=%d lua=%d diff=%d", cfg.c_lines, cfg.lua_lines, cfg.diff_lines),
    })
  end

  local metric_count_before_s2 = #metrics
  local _, t2 = execute_scenario("S2", mode_label, function(check)
    scenario_s2(mode_label, check)
  end)
  if #metrics > metric_count_before_s2 then
    metrics[#metrics].elapsed_ms = { median = t2, iterations = 1 }
  end

  local ok3, t3 = execute_scenario("S3", mode_label, function(check)
    scenario_s3(mode_label, check)
  end)
  if ok3 then
    metrics[#metrics + 1] = compat.metric_sample({
      workload = "S3_log_table",
      scenario = "S3:" .. mode_label,
      buf_writes = vim.NIL,
      elapsed_ms = t3,
      pty_bytes_active = vim.NIL,
      pty_bytes_idle = vim.NIL,
      notes = string.format("commits=%d log_lines=%d", cfg.commits, cfg.log_lines),
    })
  end

  execute_scenario("S5_offline", mode_label, function(check)
    scenario_s5_offline(mode_label, check)
  end)
end

run_mode("standalone")

devon.setup({ border = "single", icons = "ascii" })
assert(devon._setup_called == true, "host mode must invoke devon.setup() once")
run_mode("host")

-- Collect findings, evaluate strict/nightly mode, write optional reports.
local findings = probe.findings(env.nvim_version)
local devon_deprecations = probe.devon_count()
local all_deprecations = probe.all_count()
local eval = compat.evaluate_mode(mode, runs, findings)

local report = {
  title = string.format("Devon Real Scenarios (%s / %s)", profile_name, mode),
  mode = mode,
  environment = env,
  evaluation = eval,
  runs = runs,
  metrics = metrics,
  findings = findings,
}

local json_path = (vim.env.DEVON_REPORT_JSON ~= "" and vim.env.DEVON_REPORT_JSON) or nil
local md_path = (vim.env.DEVON_REPORT_MD ~= "" and vim.env.DEVON_REPORT_MD) or nil
local summary_path = (vim.env.DEVON_STEP_SUMMARY ~= "" and vim.env.DEVON_STEP_SUMMARY) or nil
if json_path or md_path or summary_path then
  compat.write_report(report, {
    json_path = json_path,
    md_path = md_path,
    summary_path = summary_path,
  })
end

if #eval.warnings > 0 then
  compat.emit_gha_warnings(eval.warnings)
end

probe.uninstall()

local passed_runs = 0
for _, run in ipairs(runs) do
  if run.status == "pass" then
    passed_runs = passed_runs + 1
  else
    io.stderr:write(
      string.format("FAIL %s: %s\n", run.scenario, tostring(run.assertions.failure_summary))
    )
  end
end

io.stdout:write(
  string.format(
    "REAL_SCENARIOS status=%s profile=%s mode=%s runs=%d/%d devon_deprecations=%d all_deprecations=%d nvim=%s\n",
    eval.status,
    profile_name,
    mode,
    passed_runs,
    #runs,
    devon_deprecations,
    all_deprecations,
    env.nvim_version
  )
)
io.stdout:flush()
io.stderr:flush()

if eval.exit_code ~= 0 then
  vim.cmd("cq " .. eval.exit_code)
end
