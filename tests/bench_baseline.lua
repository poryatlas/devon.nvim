-- Offline 5-workload performance baseline benchmark for devon.nvim.
-- Zero third-party dependencies, zero network/subprocess I/O, public Devon APIs only.

local api, fn = vim.api, vim.fn

local script_path = debug.getinfo(1, "S").source:sub(2)
local repo_root = fn.fnamemodify(script_path, ":p:h:h")
vim.opt.rtp:prepend(repo_root)

local gen = dofile(repo_root .. "/tests/helpers/scenario_gen.lua")
local compat = dofile(repo_root .. "/tests/helpers/compat_probe.lua")

local VALID_SCOPES = {
  local_trial = true,
  local_delivery = true,
  ci_pr = true,
  ci_push = true,
  ci_nightly = true,
  ci_macos = true,
}

local function non_empty_env(name)
  local val = vim.env[name]
  if type(val) == "string" and val ~= "" then
    return val
  end
  return nil
end

local function resolve_scope()
  local env_scope = non_empty_env("DEVON_SCOPE")
  if env_scope and VALID_SCOPES[env_scope] then
    return env_scope
  end
  if vim.env.GITHUB_ACTIONS == "true" then
    return "ci_pr"
  end
  return "local_trial"
end

local function checkpoint(label)
  local reached = false
  vim.schedule(function()
    reached = true
  end)
  assert(
    vim.wait(2000, function()
      return reached
    end, 1),
    label or "scheduled checkpoint did not run"
  )
end

local function drain_event_turn()
  checkpoint("drain scheduled pass")
  local done = false
  local idle = assert(vim.uv.new_idle())
  idle:start(function()
    idle:stop()
    idle:close()
    done = true
  end)
  assert(
    vim.wait(2000, function()
      return done
    end, 1),
    "idle turn did not run"
  )
  checkpoint("drain post-idle scheduled pass")
end

local function drain_scheduled()
  drain_event_turn()
end

local function wait_for_line_match(bufnr, row_1based, pattern, label)
  assert(
    vim.wait(2000, function()
      if not api.nvim_buf_is_valid(bufnr) then
        return false
      end
      local line = api.nvim_buf_get_lines(bufnr, row_1based - 1, row_1based, true)[1] or ""
      return line:find(pattern, 1, true) ~= nil
    end, 1),
    label or string.format("buffer %d line %d did not match %q", bufnr, row_1based, pattern)
  )
end

local function buf_lines(bufnr)
  return api.nvim_buf_get_lines(bufnr, 0, -1, true)
end

local function wait_for_buf_lines(bufnr, expected_count, label)
  assert(
    vim.wait(2000, function()
      return api.nvim_buf_is_valid(bufnr) and api.nvim_buf_line_count(bufnr) == expected_count
    end, 1),
    label
      or string.format(
        "buffer %d did not reach %d lines (actual=%d)",
        bufnr,
        expected_count,
        api.nvim_buf_is_valid(bufnr) and api.nvim_buf_line_count(bufnr) or -1
      )
  )
  drain_scheduled()
end

local function build_table_rows(count)
  local rows = {}
  for i = 1, count do
    local id = string.format("r%03d", i)
    local label = (i % 5 == 0) and string.format("条目 %03d", i) or string.format("item %03d", i)
    rows[i] = {
      id = id,
      cells = {
        label = label,
        status = "ok",
        detail = string.format("payload-%03d", i),
      },
    }
  end
  return rows
end

local function open_scratch_window(bufnr, width, height)
  return api.nvim_open_win(bufnr, false, {
    relative = "editor",
    row = 0,
    col = 0,
    width = width,
    height = height,
    border = "none",
  })
end

local function save_view(winid)
  return api.nvim_win_call(winid, function()
    return fn.winsaveview()
  end)
end

local function bench_noop_500(devon, iterations, add_assertion)
  local winid = api.nvim_get_current_win()
  local rows_a = build_table_rows(500)
  local rows_b = vim.deepcopy(rows_a)
  local tbl = devon.table.new({
    columns = {
      { id = "label", title = "Label", width = 14 },
      { id = "status", title = "Status", width = 16 },
      { id = "detail", title = "Detail", flex = 1 },
    },
  })

  local ok, err = pcall(function()
    tbl:render(rows_a)
    tbl:mount(winid)
    local bufnr = api.nvim_get_current_buf()
    wait_for_buf_lines(bufnr, 501, "noop_500 table did not render 501 lines")
    add_assertion(api.nvim_buf_line_count(bufnr) == 501, "noop_500 rendered 500 rows + header")

    local before_tick = api.nvim_buf_get_changedtick(bufnr)
    local watcher = compat.watch_buf_writes(bufnr)
    local timing = compat.measure_median_ms(iterations, function(iter)
      local payload = (iter % 2 == 1) and rows_b or rows_a
      tbl:render(payload)
      drain_scheduled()
    end)
    watcher.stop()

    local writes = watcher.count()
    add_assertion(writes == 0, string.format("noop_500 expected buf_writes == 0, got %d", writes))
    add_assertion(
      api.nvim_buf_get_changedtick(bufnr) == before_tick,
      "noop_500 must keep changedtick unchanged"
    )

    return compat.metric_sample({
      workload = "noop_500",
      scenario = "bench_baseline",
      buf_writes = writes,
      elapsed_ms = timing,
      pty_bytes_active = vim.NIL,
      pty_bytes_idle = vim.NIL,
      notes = "500-row identical tbl:render() alternating deep copies",
    })
  end)

  pcall(function()
    tbl:destroy()
  end)
  if not ok then
    error(err, 0)
  end
  return err
end

local function bench_single_cell_edit(devon, iterations, add_assertion)
  local winid = api.nvim_get_current_win()
  local rows = build_table_rows(500)
  local tbl = devon.table.new({
    columns = {
      { id = "label", title = "Label", width = 14 },
      { id = "status", title = "Status", width = 16 },
      { id = "detail", title = "Detail", flex = 1 },
    },
  })

  local ok, err = pcall(function()
    tbl:render(rows)
    tbl:mount(winid)
    local bufnr = api.nvim_get_current_buf()
    wait_for_buf_lines(bufnr, 501, "single_cell_edit table did not render 501 lines")

    local before = buf_lines(bufnr)
    -- Buffer line 1 is header, line 100 is data row 99, line 251 is data row 250 ("r250").
    api.nvim_buf_set_mark(bufnr, "a", 100, 1, {})
    local watcher = compat.watch_buf_writes(bufnr)

    local timing = compat.measure_median_ms(iterations, function(iter)
      local next_status = (iter % 2 == 1) and "ready alpha" or "ready bravo"
      tbl:update_cell("r250", "status", next_status)
      wait_for_line_match(
        bufnr,
        251,
        next_status,
        string.format("single_cell_edit iter %d did not paint %q", iter, next_status)
      )
    end)
    drain_scheduled()
    watcher.stop()

    local writes = watcher.count()
    local lines_changed = watcher.lines_changed()
    add_assertion(
      writes == iterations,
      string.format("single_cell_edit expected %d writes (1/edit), got %d", iterations, writes)
    )
    add_assertion(
      lines_changed == iterations,
      string.format(
        "single_cell_edit expected %d changed lines (1/edit), got %d",
        iterations,
        lines_changed
      )
    )

    local after = buf_lines(bufnr)
    add_assertion(after[251] ~= before[251], "single_cell_edit must update target row 250")
    add_assertion(after[100] == before[100], "single_cell_edit must keep row 100 text intact")
    local mark_a = api.nvim_buf_get_mark(bufnr, "a")
    add_assertion(
      mark_a[1] == 100 and mark_a[2] == 1,
      string.format(
        "single_cell_edit must preserve mark 'a at {100, 1}, got {%d, %d}",
        mark_a[1],
        mark_a[2]
      )
    )
    local unrelated_changed = 0
    for i = 1, #before do
      if i ~= 251 and after[i] ~= before[i] then
        unrelated_changed = unrelated_changed + 1
      end
    end
    add_assertion(
      unrelated_changed == 0,
      string.format("single_cell_edit changed %d unrelated rows (expected 0)", unrelated_changed)
    )

    return compat.metric_sample({
      workload = "single_cell_edit",
      scenario = "bench_baseline",
      buf_writes = writes,
      elapsed_ms = timing,
      pty_bytes_active = vim.NIL,
      pty_bytes_idle = vim.NIL,
      notes = string.format(
        "500-row tbl:update_cell('r250','status'); writes_per_edit=%d lines_changed=%d",
        math.floor(writes / iterations),
        lines_changed
      ),
    })
  end)

  pcall(function()
    tbl:destroy()
  end)
  if not ok then
    error(err, 0)
  end
  return err
end

local function build_highlight_doc(hl_token)
  local lines = {}
  for i = 1, 500 do
    local text = string.format("row-%03d | status: ready | payload: sample_%03d", i, i)
    lines[i] = {
      id = string.format("h%03d", i),
      text = text,
      spans = { { 0, #text, hl = hl_token } },
    }
  end
  return { lines = lines }
end

local function bench_highlight_only(devon, iterations, add_assertion)
  local bufnr = api.nvim_create_buf(false, true)
  local ns = api.nvim_create_namespace("devon_bench_highlight_only")
  vim.bo[bufnr].modifiable = true

  local doc_info = build_highlight_doc("DevonInfo")
  local doc_warn = build_highlight_doc("DevonWarn")

  local ok, err = pcall(function()
    devon.render.apply(bufnr, ns, doc_info)
    add_assertion(
      api.nvim_buf_line_count(bufnr) == 500,
      "highlight_only initial doc must have 500 lines"
    )
    local before_tick = api.nvim_buf_get_changedtick(bufnr)
    local watcher = compat.watch_buf_writes(bufnr)

    local last_token = "DevonInfo"
    local timing = compat.measure_median_ms(iterations, function(iter)
      local use_warn = (iter % 2 == 1) or (iter == iterations)
      local target_doc = use_warn and doc_warn or doc_info
      last_token = use_warn and "DevonWarn" or "DevonInfo"
      local result = devon.render.apply(bufnr, ns, target_doc)
      add_assertion(
        result.writes == 0,
        string.format("highlight_only render.apply reported writes=%d", result.writes)
      )
    end)
    watcher.stop()

    local writes = watcher.count()
    add_assertion(
      writes == 0,
      string.format("highlight_only expected buf_writes == 0, got %d", writes)
    )
    add_assertion(
      api.nvim_buf_get_changedtick(bufnr) == before_tick,
      "highlight_only must keep changedtick unchanged"
    )

    local extmarks = api.nvim_buf_get_extmarks(bufnr, ns, { 0, 0 }, { 0, -1 }, { details = true })
    local updated_hl = extmarks[1] and extmarks[1][4] and extmarks[1][4].hl_group
    add_assertion(
      updated_hl == "DevonWarn" and last_token == "DevonWarn",
      string.format(
        "highlight_only expected first span hl_group=DevonWarn, got %s",
        tostring(updated_hl)
      )
    )

    return compat.metric_sample({
      workload = "highlight_only",
      scenario = "bench_baseline",
      buf_writes = writes,
      elapsed_ms = timing,
      pty_bytes_active = vim.NIL,
      pty_bytes_idle = vim.NIL,
      notes = "500-row render.apply toggling DevonInfo <-> DevonWarn (final=DevonWarn)",
    })
  end)

  if api.nvim_buf_is_valid(bufnr) then
    pcall(api.nvim_buf_delete, bufnr, { force = true })
  end
  if not ok then
    error(err, 0)
  end
  return err
end

local function bench_layout_relayout(devon, iterations, add_assertion)
  local orig_cols = vim.o.columns
  local orig_lines = vim.o.lines
  vim.o.columns = 120
  vim.o.lines = 40
  api.nvim_exec_autocmds("VimResized", { modeline = false })
  drain_scheduled()

  local rows = build_table_rows(200)
  local tbl = devon.table.new({
    columns = {
      { id = "label", title = "Label", width = 14 },
      { id = "status", title = "Status", max_width = 16 },
      { id = "detail", title = "Detail", flex = 1 },
    },
  })
  local layout = devon.layout.new({
    mode = "float",
    width = 0.9,
    height = 0.85,
    panes = {
      { name = "list", role = "panel", size = { ratio = 0.45, min = 24 } },
      { name = "detail", role = "detail", size = { ratio = 0.55, min = 24 } },
    },
  })

  local detail_buf = api.nvim_create_buf(false, true)
  vim.bo[detail_buf].modifiable = true
  local ok, err = pcall(function()
    add_assertion(layout:open() == true, "layout_relayout failed to open float layout")
    local list_pane = assert(layout:pane("list"), "missing list pane")
    local detail_pane = assert(layout:pane("detail"), "missing detail pane")

    tbl:render(rows)
    list_pane:mount(tbl)
    local detail_ns = api.nvim_create_namespace("devon_bench_layout_detail")
    local detail_lines = {}
    for i = 1, 20 do
      detail_lines[i] = {
        text = string.format("Detail line %02d for selected item r120", i),
        spans = {},
      }
    end
    devon.render.apply(detail_buf, detail_ns, { lines = detail_lines })
    add_assertion(
      detail_pane:set_buf(detail_buf, { attachment = "borrowed_readonly" }) == true,
      "layout_relayout failed to attach detail buffer"
    )
    drain_scheduled()

    local list_win = assert(layout:winid("list"), "missing list winid")
    wait_for_buf_lines(list_pane:bufnr(), 201, "layout_relayout list did not render 201 lines")

    local selected_target = "r120"
    add_assertion(
      tbl:select_by_id(selected_target, list_win) == true,
      "layout_relayout failed to select target id " .. selected_target
    )
    drain_scheduled()
    local selected_before = tbl:current_id(list_win)
    local view_before = save_view(list_win)
    add_assertion(
      selected_before == selected_target,
      string.format(
        "layout_relayout expected selected %s, got %s",
        selected_target,
        tostring(selected_before)
      )
    )

    local watcher = compat.watch_buf_writes(list_pane:bufnr())
    local sequence = {
      { cols = 120, lines = 40 },
      { cols = 70, lines = 55 },
      { cols = 60, lines = 20 },
      { cols = 120, lines = 40 },
    }

    local timing = compat.measure_median_ms(iterations, function()
      for _, step in ipairs(sequence) do
        vim.o.columns = step.cols
        vim.o.lines = step.lines
        api.nvim_exec_autocmds("VimResized", { modeline = false })
        drain_scheduled()
      end
    end)
    watcher.stop()

    add_assertion(layout:is_open() == true, "layout_relayout layout must remain open")
    local final_win = assert(layout:winid("list"), "layout_relayout lost list winid")
    local selected_after = tbl:current_id(final_win)
    local view_after = save_view(final_win)
    local win_height = api.nvim_win_get_height(final_win)

    add_assertion(
      selected_after == selected_before,
      string.format(
        "layout_relayout lost selected id: before=%s after=%s",
        tostring(selected_before),
        tostring(selected_after)
      )
    )
    add_assertion(
      view_after.lnum == view_before.lnum,
      string.format(
        "layout_relayout cursor row drifted: before=%d after=%d",
        view_before.lnum,
        view_after.lnum
      )
    )
    add_assertion(
      view_after.lnum >= view_after.topline and view_after.lnum < view_after.topline + win_height,
      string.format(
        "layout_relayout cursor row %d outside viewport [%d, %d)",
        view_after.lnum,
        view_after.topline,
        view_after.topline + win_height
      )
    )
    add_assertion(
      view_after.topline == view_before.topline,
      string.format(
        "layout_relayout topline drifted: before=%d after=%d",
        view_before.topline,
        view_after.topline
      )
    )

    return compat.metric_sample({
      workload = "layout_relayout",
      scenario = "bench_baseline",
      buf_writes = watcher.count(),
      elapsed_ms = timing,
      pty_bytes_active = vim.NIL,
      pty_bytes_idle = vim.NIL,
      notes = string.format(
        "120x40->70x55->60x20->120x40; id=%s topline=%d->%d lnum=%d->%d",
        tostring(selected_after),
        view_before.topline,
        view_after.topline,
        view_before.lnum,
        view_after.lnum
      ),
    })
  end)

  pcall(function()
    layout:destroy()
  end)
  pcall(function()
    tbl:destroy()
  end)
  if api.nvim_buf_is_valid(detail_buf) then
    pcall(api.nvim_buf_delete, detail_buf, { force = true })
  end
  vim.o.columns = orig_cols
  vim.o.lines = orig_lines
  api.nvim_exec_autocmds("VimResized", { modeline = false })
  drain_scheduled()

  if not ok then
    error(err, 0)
  end
  return err
end

local function bench_bounded_log_burst(devon, profile_name, iterations, add_assertion)
  local line_count = (profile_name == "stress") and 10000 or 2000
  local chunks = gen.log_chunks(line_count)
  local tail_marker = string.format("[line-%05d]", line_count)
  local max_lines = 400
  local max_queue_bytes = 32768
  local max_partial_bytes = 2048

  local log = devon.log.new({
    max_lines = max_lines,
    max_queue_bytes = max_queue_bytes,
    max_partial_bytes = max_partial_bytes,
    flush_ms = 5,
    follow = true,
  })
  local bufnr = log:bufnr()
  local winid = open_scratch_window(bufnr, 100, 20)

  local function flush_burst()
    log:append(chunks)
    assert(
      vim.wait(4000, function()
        if not api.nvim_buf_is_valid(bufnr) then
          return false
        end
        local count = api.nvim_buf_line_count(bufnr)
        if count == 0 then
          return false
        end
        local last = api.nvim_buf_get_lines(bufnr, count - 1, count, true)[1] or ""
        return last:find(tail_marker, 1, true) ~= nil
      end, 5),
      string.format("bounded_log_burst did not flush sentinel %s", tail_marker)
    )
    drain_scheduled()
  end

  local ok, err = pcall(function()
    log:mount(winid)
    drain_scheduled()

    local watcher = compat.watch_buf_writes(bufnr)
    local timing = compat.measure_median_ms(iterations, function()
      log:clear()
      drain_scheduled()
      flush_burst()
    end)
    watcher.stop()

    local final_lines = buf_lines(bufnr)
    add_assertion(
      #final_lines >= 1 and #final_lines <= max_lines,
      string.format("bounded_log_burst expected 1..%d lines, got %d", max_lines, #final_lines)
    )
    add_assertion(
      vim.bo[bufnr].undolevels == -1,
      string.format("bounded_log_burst expected undolevels == -1, got %d", vim.bo[bufnr].undolevels)
    )

    local ansi_found = false
    local cr_found = false
    local oversized_found = false
    for _, line in ipairs(final_lines) do
      if line:find("\27", 1, true) then
        ansi_found = true
      end
      if line:find("\r", 1, true) then
        cr_found = true
      end
      if #line > max_partial_bytes then
        oversized_found = true
      end
    end
    add_assertion(not ansi_found, "bounded_log_burst must strip ANSI escape bytes")
    add_assertion(not cr_found, "bounded_log_burst must not leave raw CR bytes")
    add_assertion(
      not oversized_found,
      string.format("bounded_log_burst line exceeded %d bytes", max_partial_bytes)
    )
    local tail = final_lines[#final_lines] or ""
    add_assertion(
      tail:find(tail_marker, 1, true) ~= nil,
      string.format("bounded_log_burst missing tail marker %s in %q", tail_marker, tail)
    )

    return compat.metric_sample({
      workload = "bounded_log_burst",
      scenario = "bench_baseline",
      buf_writes = watcher.count(),
      elapsed_ms = timing,
      pty_bytes_active = vim.NIL,
      pty_bytes_idle = vim.NIL,
      notes = string.format(
        "burst_lines=%d chunks=%d final_lines=%d max_lines=%d undolevels=%d",
        line_count,
        #chunks,
        #final_lines,
        max_lines,
        vim.bo[bufnr].undolevels
      ),
    })
  end)

  if api.nvim_win_is_valid(winid) then
    pcall(api.nvim_win_close, winid, true)
  end
  pcall(function()
    log:destroy()
  end)
  if not ok then
    error(err, 0)
  end
  return err
end

local function main()
  local profile_name, _ = gen.resolve_profile()
  local mode = non_empty_env("DEVON_COMPAT_MODE") or "strict"
  local scope = resolve_scope()
  local iterations = (profile_name == "stress") and 15 or 7

  local probe = compat.install_deprecate_probe()
  local devon = require("devon")
  local env = compat.collect_environment()

  local assertions_total = 0
  local assertions_passed = 0
  local failures = {}

  local function add_assertion(cond, message)
    assertions_total = assertions_total + 1
    if cond then
      assertions_passed = assertions_passed + 1
    else
      failures[#failures + 1] = message
    end
  end

  local metrics = {}
  local workloads = {
    {
      name = "noop_500",
      fn = function()
        return bench_noop_500(devon, iterations, add_assertion)
      end,
    },
    {
      name = "single_cell_edit",
      fn = function()
        return bench_single_cell_edit(devon, iterations, add_assertion)
      end,
    },
    {
      name = "highlight_only",
      fn = function()
        return bench_highlight_only(devon, iterations, add_assertion)
      end,
    },
    {
      name = "layout_relayout",
      fn = function()
        return bench_layout_relayout(devon, iterations, add_assertion)
      end,
    },
    {
      name = "bounded_log_burst",
      fn = function()
        return bench_bounded_log_burst(devon, profile_name, iterations, add_assertion)
      end,
    },
  }

  for _, wl in ipairs(workloads) do
    local ok, res = xpcall(wl.fn, debug.traceback)
    if ok then
      metrics[#metrics + 1] = res
    else
      assertions_total = assertions_total + 1
      failures[#failures + 1] = string.format("%s crashed: %s", wl.name, tostring(res))
    end
  end

  pcall(function()
    devon.close_all()
  end)

  local findings = probe.findings(env.nvim_version)
  probe.uninstall()

  local run_failed = (#failures > 0)
  local run_exit = run_failed and 1 or 0
  local run_status = run_failed and "fail" or "pass"
  local failure_summary = run_failed and table.concat(failures, "; ") or vim.NIL

  local cmd = string.format(
    "DEVON_PROFILE=%s DEVON_COMPAT_MODE=%s nvim --headless -u NONE -i NONE --noplugin -l tests/bench_baseline.lua",
    profile_name,
    mode
  )

  local runs = {
    compat.scenario_run({
      scenario = "bench_baseline",
      layer = "headless",
      profile = {
        tier = profile_name,
        scope = scope,
      },
      environment = env,
      status = run_status,
      assertions = {
        passed = assertions_passed,
        total = assertions_total,
        command = cmd,
        exit_code = run_exit,
        failure_summary = failure_summary,
      },
    }),
  }

  local evaluation = compat.evaluate_mode(mode, runs, findings)
  local report = {
    title = "Devon Performance Baseline Report",
    environment = env,
    evaluation = {
      status = evaluation.status,
      mode = mode,
      exit_code = evaluation.exit_code,
      warnings = evaluation.warnings,
    },
    runs = runs,
    metrics = metrics,
    findings = findings,
  }

  local json_path = non_empty_env("DEVON_REPORT_JSON")
  local md_path = non_empty_env("DEVON_REPORT_MD")
  local summary_path = non_empty_env("DEVON_STEP_SUMMARY")
  if json_path or md_path or summary_path then
    compat.write_report(report, {
      json_path = json_path,
      md_path = md_path,
      summary_path = summary_path,
    })
  end

  if #evaluation.warnings > 0 then
    compat.emit_gha_warnings(evaluation.warnings)
  end

  io.stdout:write(
    string.format(
      "devon bench_baseline | profile=%s | mode=%s | iter=%d | %s\n",
      profile_name,
      mode,
      iterations,
      env.nvim_version
    )
  )
  io.stdout:write(
    string.format(
      "%-20s %12s %12s %12s %12s\n",
      "workload",
      "buf_writes",
      "median_ms",
      "min_ms",
      "max_ms"
    )
  )
  io.stdout:write(string.rep("-", 72) .. "\n")
  for _, sample in ipairs(metrics) do
    local em = sample.elapsed_ms
    io.stdout:write(
      string.format(
        "%-20s %12s %12.3f %12.3f %12.3f\n",
        sample.workload,
        tostring(sample.buf_writes),
        em.median or 0,
        em.min or 0,
        em.max or 0
      )
    )
  end
  io.stdout:write(string.rep("-", 72) .. "\n")
  io.stdout:write(
    string.format(
      "assertions=%d/%d status=%s findings=%d exit_code=%d\n",
      assertions_passed,
      assertions_total,
      evaluation.status,
      #findings,
      evaluation.exit_code
    )
  )
  if run_failed then
    for _, msg in ipairs(failures) do
      io.stderr:write("FAIL: " .. msg .. "\n")
    end
  end
  io.stdout:flush()
  io.stderr:flush()

  if evaluation.exit_code ~= 0 then
    os.exit(evaluation.exit_code)
  end
end

main()
