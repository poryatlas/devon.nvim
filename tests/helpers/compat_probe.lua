-- Compatibility probe, metric/report validation, and GHA reporting helpers for 005 scenarios.
-- Test-only helper: zero third-party dependencies, zero load-time side effects, pure Neovim APIs.

local uv = vim.uv

local M = {}

local VALID_LAYERS = {
  headless = true,
  attached_plain = true,
  attached_ui2 = true,
  pty = true,
  tmux = true,
  grid = true,
}

local VALID_TIERS = {
  ci = true,
  stress = true,
}

local VALID_SCOPES = {
  local_trial = true,
  local_delivery = true,
  ci_pr = true,
  ci_push = true,
  ci_nightly = true,
  ci_macos = true,
}

local VALID_STATUSES = {
  pass = true,
  fail = true,
  unavailable = true,
  advisory_warn = true,
}

local VALID_WORKLOADS = {
  noop_500 = true,
  single_cell_edit = true,
  highlight_only = true,
  layout_relayout = true,
  bounded_log_burst = true,
  S1_preview = true,
  S2_tree = true,
  S3_log_table = true,
  S4_tmux = true,
}

local VALID_SEVERITIES = {
  hard_failure = true,
  deprecation = true,
  behavior_note = true,
}

local VALID_DISPOSITIONS = {
  fix_required = true,
  track_for_future = true,
  env_external = true,
}

local VALID_MODES = {
  strict = true,
  nightly = true,
}

local function assert_table(value, name)
  if type(value) ~= "table" then
    error(string.format("%s must be a table, got %s", name, type(value)), 2)
  end
end

local function assert_non_empty_string(value, name)
  if type(value) ~= "string" or value == "" then
    error(string.format("%s must be a non-empty string", name), 2)
  end
  return value
end

local function assert_enum(value, allowed, name)
  if type(value) ~= "string" or not allowed[value] then
    local keys = {}
    for k in pairs(allowed) do
      keys[#keys + 1] = k
    end
    table.sort(keys)
    error(
      string.format(
        "%s must be one of [%s], got %s",
        name,
        table.concat(keys, ", "),
        tostring(value)
      ),
      2
    )
  end
  return value
end

local function assert_integer(value, name)
  if
    type(value) ~= "number"
    or value ~= value
    or value ~= math.floor(value)
    or math.abs(value) == math.huge
  then
    error(string.format("%s must be a finite integer, got %s", name, tostring(value)), 2)
  end
  return value
end

local function assert_non_neg_int(value, name)
  assert_integer(value, name)
  if value < 0 then
    error(string.format("%s must be an integer >= 0, got %s", name, tostring(value)), 2)
  end
  return value
end

local function assert_nullable_non_neg_int(value, name)
  if value == nil or value == vim.NIL then
    return vim.NIL
  end
  return assert_non_neg_int(value, name)
end

local function assert_non_neg_num(value, name)
  if type(value) ~= "number" or value ~= value or value < 0 or value == math.huge then
    error(string.format("%s must be a finite number >= 0, got %s", name, tostring(value)), 2)
  end
  return value
end

local function is_in_support_range(nvim_version)
  if type(nvim_version) ~= "string" then
    return false
  end
  local major, minor, _, rest = nvim_version:match("v?(%d+)%.(%d+)%.(%d+)([^%s]*)")
  if not major then
    return false
  end
  local maj, min = tonumber(major), tonumber(minor)
  if maj ~= 0 or (min ~= 12 and min ~= 13) then
    return false
  end
  local lower_rest = (rest or ""):lower()
  if lower_rest:find("%-dev") or lower_rest:find("nightly") then
    return false
  end
  return true
end

local function normalize_slashes(text)
  return (text:gsub("\\", "/"))
end

local function classify_deprecation(plugin, backtrace)
  local normalized = normalize_slashes(backtrace or "")
  local devon_frame = normalized:match("(lua/devon/[^:\r\n]+:%d+)")
    or normalized:match("(lua/devon/[^:\r\n]+)")
  if devon_frame then
    return true, devon_frame
  end
  if plugin == "devon" or plugin == "devon.nvim" then
    return true, plugin
  end
  if type(plugin) == "string" and plugin ~= "" and plugin ~= "Neovim" then
    return false, plugin
  end
  for line in normalized:gmatch("[^\r\n]+") do
    if
      not line:find("compat_probe.lua", 1, true)
      and not line:find("^%s*stack traceback:")
      and not line:find("%[C%]")
    then
      local frame = line:match("([^%s:]+%.lua:%d+)")
      if frame then
        return false, frame
      end
    end
  end
  if type(plugin) == "string" and plugin ~= "" then
    return false, plugin
  end
  return false, "external"
end

local function format_deprecation_message(rec)
  local parts = { string.format("%s is deprecated", tostring(rec.name or "API")) }
  if rec.alternative ~= nil and rec.alternative ~= "" then
    parts[#parts + 1] = string.format("use %s", tostring(rec.alternative))
  end
  if rec.version ~= nil and rec.version ~= "" then
    parts[#parts + 1] = string.format("version %s", tostring(rec.version))
  end
  if rec.plugin ~= nil and rec.plugin ~= "" then
    parts[#parts + 1] = string.format("plugin %s", tostring(rec.plugin))
  end
  return table.concat(parts, "; ")
end

local function is_devon_finding(finding)
  if finding.is_devon ~= nil then
    return finding.is_devon == true
  end
  local src = normalize_slashes(tostring(finding.source or ""))
  return src:find("lua/devon/", 1, true) ~= nil or src == "devon" or src == "devon.nvim"
end

local function detect_nvim_version()
  local ok, output = pcall(vim.fn.execute, "version")
  if ok and type(output) == "string" then
    local first = output:match("(NVIM[^\r\n]+)")
    if first and first ~= "" then
      return first
    end
  end
  local v = vim.version()
  local text = string.format("NVIM v%d.%d.%d", v.major, v.minor, v.patch)
  if v.prerelease and v.prerelease ~= "" then
    text = text .. "-" .. v.prerelease
  end
  if v.build and v.build ~= "" then
    text = text .. "+" .. v.build
  end
  return text
end

local function sanitize_gha(text)
  local s = tostring(text or "")
  s = s:gsub("%%", "%%25")
  s = s:gsub("\r", "%%0D")
  s = s:gsub("\n", "%%0A")
  return s
end

local function escape_md_cell(value)
  if value == nil or value == vim.NIL then
    return "null"
  end
  local s = tostring(value)
  s = s:gsub("|", "\\|")
  s = s:gsub("\r?\n", " ")
  return s
end

local function write_text_file(path, content, append)
  assert_non_empty_string(path, "path")
  local parent = vim.fs.dirname(path)
  if parent and parent ~= "" and parent ~= "." then
    vim.fn.mkdir(parent, "p")
  end
  local mode = append and "ab" or "wb"
  local file, err = io.open(path, mode)
  if not file then
    error(string.format("failed to open %s: %s", path, tostring(err)), 2)
  end
  local ok, write_err = file:write(content)
  file:close()
  if not ok then
    error(string.format("failed to write %s: %s", path, tostring(write_err)), 2)
  end
end

-- Shared vim.deprecate wrapper state so installs are idempotent and nest-safe
-- without double-calling original vim.deprecate.
local probe_state = {
  original = nil,
  wrapper = nil,
  active = {},
  order = {},
}

local function ensure_deprecate_wrapper()
  if probe_state.wrapper and vim.deprecate == probe_state.wrapper then
    return
  end
  local original = vim.deprecate
  local function wrapper(name, alternative, version, plugin, backtrace)
    local bt = debug.traceback("", 2)
    local is_devon, source = classify_deprecation(plugin, bt)
    local rec = {
      name = name,
      alternative = alternative,
      version = version,
      plugin = plugin,
      backtrace = bt,
      is_devon = is_devon,
      source = source,
    }
    for _, state in ipairs(probe_state.order) do
      if probe_state.active[state] then
        state.records[#state.records + 1] = rec
      end
    end
    local ok, ret = pcall(original, name, alternative, version, plugin, backtrace)
    if not ok then
      error(ret, 0)
    end
    return ret
  end
  probe_state.original = original
  probe_state.wrapper = wrapper
  vim.deprecate = wrapper
end

local function maybe_restore_deprecate()
  if #probe_state.order > 0 then
    return
  end
  if probe_state.wrapper and vim.deprecate == probe_state.wrapper then
    vim.deprecate = probe_state.original
  end
  probe_state.original = nil
  probe_state.wrapper = nil
end

---Collect environment metadata for ScenarioRun without spawning subprocesses.
---@param overrides? table
---@return table
function M.collect_environment(overrides)
  local ov = overrides or {}
  assert_table(ov, "overrides")
  local uname = uv.os_uname() or {}
  local env = {
    nvim_version = ov.nvim_version or detect_nvim_version(),
    runtime = ov.runtime ~= nil and ov.runtime or (vim.env.VIMRUNTIME or ""),
    sha = ov.sha or vim.env.GITHUB_SHA or "unknown",
    os = ov.os or uname.sysname or "unknown",
    arch = ov.arch or uname.machine or "unknown",
    term = ov.term ~= nil and ov.term or (vim.env.TERM or ""),
    network_isolated = ov.network_isolated == nil and true or ov.network_isolated,
    tmux_version = (ov.tmux_version == nil or ov.tmux_version == vim.NIL) and vim.NIL
      or ov.tmux_version,
  }
  return env
end

---Validate and normalize a CompatFinding record (4 constrained fields from data-model.md).
---@param fields table
---@return table
function M.compat_finding(fields)
  assert_table(fields, "CompatFinding")
  local severity = assert_enum(fields.severity, VALID_SEVERITIES, "CompatFinding.severity")
  local source = assert_non_empty_string(fields.source, "CompatFinding.source")
  local nvim_version = assert_non_empty_string(fields.nvim_version, "CompatFinding.nvim_version")
  local disposition =
    assert_enum(fields.disposition, VALID_DISPOSITIONS, "CompatFinding.disposition")

  local in_range
  if fields.in_support_range ~= nil then
    if type(fields.in_support_range) ~= "boolean" then
      error("CompatFinding.in_support_range must be a boolean", 2)
    end
    in_range = fields.in_support_range
  else
    in_range = is_in_support_range(nvim_version)
  end

  local finding = {
    severity = severity,
    source = source,
    nvim_version = nvim_version,
    in_support_range = in_range,
    disposition = disposition,
  }

  if fields.message ~= nil and fields.message ~= vim.NIL then
    if type(fields.message) ~= "string" then
      error("CompatFinding.message must be a string", 2)
    end
    finding.message = fields.message
  end

  if fields.repro_command ~= nil and fields.repro_command ~= vim.NIL then
    if type(fields.repro_command) ~= "string" then
      error("CompatFinding.repro_command must be a string", 2)
    end
    finding.repro_command = fields.repro_command
  end

  if fields.is_devon ~= nil then
    if type(fields.is_devon) ~= "boolean" then
      error("CompatFinding.is_devon must be a boolean", 2)
    end
    finding.is_devon = fields.is_devon
  end

  return finding
end

---Validate and normalize a MetricSample record (5 constrained fields from data-model.md).
---@param fields table
---@return table
function M.metric_sample(fields)
  assert_table(fields, "MetricSample")
  local workload = assert_enum(fields.workload, VALID_WORKLOADS, "MetricSample.workload")
  local buf_writes = assert_nullable_non_neg_int(fields.buf_writes, "MetricSample.buf_writes")
  local pty_bytes_active =
    assert_nullable_non_neg_int(fields.pty_bytes_active, "MetricSample.pty_bytes_active")
  local pty_bytes_idle =
    assert_nullable_non_neg_int(fields.pty_bytes_idle, "MetricSample.pty_bytes_idle")

  local elapsed_ms
  if type(fields.elapsed_ms) == "number" then
    elapsed_ms = {
      median = assert_non_neg_num(fields.elapsed_ms, "MetricSample.elapsed_ms"),
      iterations = 1,
    }
  elseif type(fields.elapsed_ms) == "table" then
    local raw = fields.elapsed_ms
    local median = assert_non_neg_num(raw.median, "MetricSample.elapsed_ms.median")
    local iterations = assert_non_neg_int(raw.iterations, "MetricSample.elapsed_ms.iterations")
    if iterations < 1 then
      error("MetricSample.elapsed_ms.iterations must be >= 1", 2)
    end
    elapsed_ms = {
      median = median,
      iterations = iterations,
    }
    if raw.min ~= nil then
      elapsed_ms.min = assert_non_neg_num(raw.min, "MetricSample.elapsed_ms.min")
    end
    if raw.max ~= nil then
      elapsed_ms.max = assert_non_neg_num(raw.max, "MetricSample.elapsed_ms.max")
    end
    if raw.samples ~= nil then
      assert_table(raw.samples, "MetricSample.elapsed_ms.samples")
      local copy = {}
      for i, sample in ipairs(raw.samples) do
        copy[i] =
          assert_non_neg_num(sample, string.format("MetricSample.elapsed_ms.samples[%d]", i))
      end
      elapsed_ms.samples = copy
    end
  else
    error("MetricSample.elapsed_ms must be a non-negative number or table", 2)
  end

  local metric = {
    workload = workload,
    buf_writes = buf_writes,
    elapsed_ms = elapsed_ms,
    pty_bytes_active = pty_bytes_active,
    pty_bytes_idle = pty_bytes_idle,
  }

  if fields.scenario ~= nil then
    metric.scenario = assert_non_empty_string(fields.scenario, "MetricSample.scenario")
  end
  if fields.notes ~= nil then
    if type(fields.notes) ~= "string" then
      error("MetricSample.notes must be a string", 2)
    end
    metric.notes = fields.notes
  end

  return metric
end

---Validate and normalize a ScenarioRun record (5 constrained fields from data-model.md).
---@param fields table
---@return table
function M.scenario_run(fields)
  assert_table(fields, "ScenarioRun")
  local scenario = assert_non_empty_string(fields.scenario, "ScenarioRun.scenario")
  local layer
  if fields.layer ~= nil then
    layer = assert_enum(fields.layer, VALID_LAYERS, "ScenarioRun.layer")
  end

  assert_table(fields.profile, "ScenarioRun.profile")
  local profile = {
    tier = assert_enum(fields.profile.tier, VALID_TIERS, "ScenarioRun.profile.tier"),
    scope = assert_enum(fields.profile.scope, VALID_SCOPES, "ScenarioRun.profile.scope"),
  }

  assert_table(fields.environment, "ScenarioRun.environment")
  local raw_env = fields.environment
  if type(raw_env.runtime) ~= "string" then
    error("ScenarioRun.environment.runtime must be a string", 2)
  end
  if type(raw_env.term) ~= "string" then
    error("ScenarioRun.environment.term must be a string", 2)
  end
  if type(raw_env.network_isolated) ~= "boolean" then
    error("ScenarioRun.environment.network_isolated must be a boolean", 2)
  end
  local tmux_version = vim.NIL
  if raw_env.tmux_version ~= nil and raw_env.tmux_version ~= vim.NIL then
    tmux_version =
      assert_non_empty_string(raw_env.tmux_version, "ScenarioRun.environment.tmux_version")
  end
  local environment = {
    nvim_version = assert_non_empty_string(
      raw_env.nvim_version,
      "ScenarioRun.environment.nvim_version"
    ),
    runtime = raw_env.runtime,
    sha = assert_non_empty_string(raw_env.sha, "ScenarioRun.environment.sha"),
    os = assert_non_empty_string(raw_env.os, "ScenarioRun.environment.os"),
    arch = assert_non_empty_string(raw_env.arch, "ScenarioRun.environment.arch"),
    term = raw_env.term,
    network_isolated = raw_env.network_isolated,
    tmux_version = tmux_version,
  }

  assert_table(fields.assertions, "ScenarioRun.assertions")
  local raw_assert = fields.assertions
  local passed = assert_non_neg_int(raw_assert.passed, "ScenarioRun.assertions.passed")
  local total = assert_non_neg_int(raw_assert.total, "ScenarioRun.assertions.total")
  if passed > total then
    error("ScenarioRun.assertions.passed must be <= total", 2)
  end
  local command = assert_non_empty_string(raw_assert.command, "ScenarioRun.assertions.command")
  local exit_code = assert_integer(raw_assert.exit_code, "ScenarioRun.assertions.exit_code")
  local failure_summary = vim.NIL
  if raw_assert.failure_summary ~= nil and raw_assert.failure_summary ~= vim.NIL then
    if type(raw_assert.failure_summary) ~= "string" then
      error("ScenarioRun.assertions.failure_summary must be a string or vim.NIL", 2)
    end
    failure_summary = raw_assert.failure_summary
  end
  local assertions = {
    passed = passed,
    total = total,
    command = command,
    exit_code = exit_code,
    failure_summary = failure_summary,
  }

  local status = assert_enum(fields.status, VALID_STATUSES, "ScenarioRun.status")
  if status == "pass" then
    if passed < total then
      error("ScenarioRun.status cannot be 'pass' when assertions.passed < assertions.total", 2)
    end
    if exit_code ~= 0 then
      error("ScenarioRun.status cannot be 'pass' when assertions.exit_code ~= 0", 2)
    end
  end

  local run = {
    scenario = scenario,
    profile = profile,
    environment = environment,
    status = status,
    assertions = assertions,
  }
  if layer ~= nil then
    run.layer = layer
  end
  return run
end

---Install an idempotent, nest-safe vim.deprecate interception probe.
---Always forwards calls to the original vim.deprecate to preserve native behavior.
---@return table handle
function M.install_deprecate_probe()
  ensure_deprecate_wrapper()
  local state = {
    records = {},
    installed = true,
  }
  probe_state.active[state] = true
  probe_state.order[#probe_state.order + 1] = state

  local handle = {}

  function handle.findings(nvim_version)
    local ver = nvim_version or detect_nvim_version()
    local out = {}
    for i, rec in ipairs(state.records) do
      out[i] = M.compat_finding({
        severity = "deprecation",
        source = rec.source,
        nvim_version = ver,
        disposition = rec.is_devon and "fix_required" or "env_external",
        message = format_deprecation_message(rec),
        is_devon = rec.is_devon,
      })
    end
    return out
  end

  function handle.devon_count()
    local count = 0
    for _, rec in ipairs(state.records) do
      if rec.is_devon then
        count = count + 1
      end
    end
    return count
  end

  function handle.all_count()
    return #state.records
  end

  function handle.records()
    local copy = {}
    for i, rec in ipairs(state.records) do
      copy[i] = {
        name = rec.name,
        alternative = rec.alternative,
        version = rec.version,
        plugin = rec.plugin,
        backtrace = rec.backtrace,
        is_devon = rec.is_devon,
        source = rec.source,
      }
    end
    return copy
  end

  function handle.reset()
    state.records = {}
  end

  function handle.uninstall()
    if not state.installed then
      return
    end
    state.installed = false
    probe_state.active[state] = nil
    for i = #probe_state.order, 1, -1 do
      if probe_state.order[i] == state then
        table.remove(probe_state.order, i)
        break
      end
    end
    maybe_restore_deprecate()
  end

  return handle
end

---Watch deterministic buffer text write events via nvim_buf_attach on_lines.
---@param bufnr integer
---@return table watcher
function M.watch_buf_writes(bufnr)
  if type(bufnr) ~= "number" or not vim.api.nvim_buf_is_valid(bufnr) then
    error(
      string.format("watch_buf_writes requires a valid buffer handle, got %s", tostring(bufnr)),
      2
    )
  end
  local writes = 0
  local changed_lines = 0
  local stopped = false

  local attached = vim.api.nvim_buf_attach(bufnr, false, {
    on_lines = function(_, _, _, firstline, lastline, new_lastline)
      if stopped then
        return true
      end
      writes = writes + 1
      local old_span = math.max(0, lastline - firstline)
      local new_span = math.max(0, new_lastline - firstline)
      changed_lines = changed_lines + math.max(old_span, new_span)
      return false
    end,
    on_detach = function()
      stopped = true
    end,
  })

  if not attached then
    error(string.format("nvim_buf_attach failed for buffer %d", bufnr), 2)
  end

  return {
    count = function()
      return writes
    end,
    lines_changed = function()
      return changed_lines
    end,
    reset = function()
      writes = 0
      changed_lines = 0
    end,
    stop = function()
      stopped = true
    end,
  }
end

---Measure elapsed wall time across iterations using vim.uv.hrtime().
---@param iterations integer
---@param fn fun(iter: integer)
---@return { median: number, iterations: integer, min: number, max: number }
function M.measure_median_ms(iterations, fn)
  assert_non_neg_int(iterations, "iterations")
  if iterations < 1 then
    error("iterations must be >= 1", 2)
  end
  if type(fn) ~= "function" then
    error(string.format("fn must be a function, got %s", type(fn)), 2)
  end
  local samples = {}
  for i = 1, iterations do
    local t0 = uv.hrtime()
    fn(i)
    samples[i] = (uv.hrtime() - t0) / 1e6
  end
  table.sort(samples)
  local median
  local mid = math.floor(#samples / 2)
  if #samples % 2 == 1 then
    median = samples[mid + 1]
  else
    median = (samples[mid] + samples[mid + 1]) / 2
  end
  return {
    median = median,
    iterations = iterations,
    min = samples[1],
    max = samples[#samples],
  }
end

---Evaluate ScenarioRuns and CompatFindings under strict or nightly policy.
---@param mode "strict"|"nightly"
---@param runs table[]
---@param findings table[]
---@return { exit_code: integer, status: string, warnings: string[] }
function M.evaluate_mode(mode, runs, findings)
  assert_enum(mode, VALID_MODES, "mode")
  assert_table(runs, "runs")
  assert_table(findings, "findings")

  for _, run in ipairs(runs) do
    if run.status == "fail" then
      return { exit_code = 1, status = "fail", warnings = {} }
    end
  end

  local devon_deprecations = {}
  for _, finding in ipairs(findings) do
    if finding.severity == "hard_failure" then
      return { exit_code = 1, status = "fail", warnings = {} }
    end
    if finding.severity == "deprecation" and is_devon_finding(finding) then
      devon_deprecations[#devon_deprecations + 1] = finding
    end
  end

  if #devon_deprecations > 0 then
    if mode == "strict" then
      return { exit_code = 1, status = "fail", warnings = {} }
    end
    local warnings = {}
    for i, finding in ipairs(devon_deprecations) do
      local msg = finding.message or finding.disposition or "deprecation detected"
      warnings[i] = string.format(
        "::warning title=Devon Neovim nightly deprecation::%s: %s",
        sanitize_gha(finding.source),
        sanitize_gha(msg)
      )
    end
    return { exit_code = 0, status = "advisory_warn", warnings = warnings }
  end

  return { exit_code = 0, status = "pass", warnings = {} }
end

---Emit GitHub Actions workflow warning annotations to stdout.
---@param warnings string[]
function M.emit_gha_warnings(warnings)
  assert_table(warnings, "warnings")
  for _, warning in ipairs(warnings) do
    io.stdout:write(tostring(warning) .. "\n")
  end
  io.stdout:flush()
end

---Render a report table as GitHub-flavored Markdown suitable for $GITHUB_STEP_SUMMARY.
---@param report table
---@return string
function M.render_markdown(report)
  assert_table(report, "report")
  local lines = {}
  local title = report.title or "Devon Compatibility Report"
  lines[#lines + 1] = "# " .. tostring(title)
  lines[#lines + 1] = ""

  local summary = report.evaluation or report
  if summary.status or summary.mode or summary.exit_code ~= nil then
    lines[#lines + 1] =
      string.format("- **Status**: `%s`", escape_md_cell(summary.status or "unknown"))
    if summary.mode then
      lines[#lines + 1] = string.format("- **Mode**: `%s`", escape_md_cell(summary.mode))
    end
    if summary.exit_code ~= nil then
      lines[#lines + 1] = string.format("- **Exit code**: `%s`", tostring(summary.exit_code))
    end
    lines[#lines + 1] = ""
  end

  if report.environment then
    local env = report.environment
    lines[#lines + 1] = "## Environment"
    lines[#lines + 1] = ""
    lines[#lines + 1] = "| Field | Value |"
    lines[#lines + 1] = "| --- | --- |"
    lines[#lines + 1] = "| `nvim_version` | " .. escape_md_cell(env.nvim_version) .. " |"
    lines[#lines + 1] = "| `runtime` | " .. escape_md_cell(env.runtime) .. " |"
    lines[#lines + 1] = "| `sha` | " .. escape_md_cell(env.sha) .. " |"
    lines[#lines + 1] = "| `os` / `arch` | "
      .. escape_md_cell(tostring(env.os or "") .. " / " .. tostring(env.arch or ""))
      .. " |"
    lines[#lines + 1] = "| `term` | " .. escape_md_cell(env.term) .. " |"
    lines[#lines + 1] = "| `network_isolated` | " .. escape_md_cell(env.network_isolated) .. " |"
    lines[#lines + 1] = "| `tmux_version` | " .. escape_md_cell(env.tmux_version) .. " |"
    lines[#lines + 1] = ""
  end

  local runs = report.runs or report.scenario_runs or {}
  lines[#lines + 1] = "## ScenarioRuns"
  lines[#lines + 1] = ""
  if #runs == 0 then
    lines[#lines + 1] = "_None._"
  else
    lines[#lines + 1] =
      "| Scenario | Layer | Tier | Scope | Neovim | Status | Assertions | Exit | Summary |"
    lines[#lines + 1] = "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"
    for _, run in ipairs(runs) do
      local assertions = run.assertions or {}
      local profile = run.profile or {}
      local env = run.environment or {}
      local passed = assertions.passed ~= nil and tostring(assertions.passed) or "-"
      local total = assertions.total ~= nil and tostring(assertions.total) or "-"
      lines[#lines + 1] = string.format(
        "| %s | %s | %s | %s | %s | `%s` | %s/%s | %s | %s |",
        escape_md_cell(run.scenario),
        escape_md_cell(run.layer or vim.NIL),
        escape_md_cell(profile.tier),
        escape_md_cell(profile.scope),
        escape_md_cell(env.nvim_version),
        escape_md_cell(run.status),
        passed,
        total,
        escape_md_cell(assertions.exit_code),
        escape_md_cell(assertions.failure_summary)
      )
    end
  end
  lines[#lines + 1] = ""

  local metrics = report.metrics or report.metric_samples or {}
  lines[#lines + 1] = "## MetricSamples"
  lines[#lines + 1] = ""
  if #metrics == 0 then
    lines[#lines + 1] = "_None._"
  else
    lines[#lines + 1] =
      "| Workload | buf_writes | elapsed_ms (median / n) | pty_bytes_active | pty_bytes_idle |"
    lines[#lines + 1] = "| --- | --- | --- | --- | --- |"
    for _, metric in ipairs(metrics) do
      local elapsed = metric.elapsed_ms
      local elapsed_text
      if type(elapsed) == "table" then
        elapsed_text = string.format("%.3f ms (%d)", elapsed.median or 0, elapsed.iterations or 1)
      else
        elapsed_text = escape_md_cell(elapsed)
      end
      lines[#lines + 1] = string.format(
        "| `%s` | %s | %s | %s | %s |",
        escape_md_cell(metric.workload),
        escape_md_cell(metric.buf_writes),
        escape_md_cell(elapsed_text),
        escape_md_cell(metric.pty_bytes_active),
        escape_md_cell(metric.pty_bytes_idle)
      )
    end
  end
  lines[#lines + 1] = ""

  local findings = report.findings or report.compat_findings or {}
  lines[#lines + 1] = "## CompatFindings"
  lines[#lines + 1] = ""
  if #findings == 0 then
    lines[#lines + 1] = "_None._"
  else
    lines[#lines + 1] = "| Severity | Source | Neovim | In Range | Disposition | Message |"
    lines[#lines + 1] = "| --- | --- | --- | --- | --- | --- |"
    for _, finding in ipairs(findings) do
      lines[#lines + 1] = string.format(
        "| `%s` | %s | %s | %s | `%s` | %s |",
        escape_md_cell(finding.severity),
        escape_md_cell(finding.source),
        escape_md_cell(finding.nvim_version),
        escape_md_cell(finding.in_support_range),
        escape_md_cell(finding.disposition),
        escape_md_cell(finding.message)
      )
    end
  end
  lines[#lines + 1] = ""

  local warnings = (report.evaluation and report.evaluation.warnings) or report.warnings or {}
  if #warnings > 0 then
    lines[#lines + 1] = "## Warnings"
    lines[#lines + 1] = ""
    for _, warning in ipairs(warnings) do
      lines[#lines + 1] = "- `" .. tostring(warning):gsub("`", "\\`") .. "`"
    end
  elseif lines[#lines] == "" then
    lines[#lines] = nil
  end

  return table.concat(lines, "\n") .. "\n"
end

---Write JSON and/or Markdown reports (overwriting json_path/md_path, appending summary_path).
---@param report table
---@param opts? { json_path?: string, md_path?: string, summary_path?: string }
function M.write_report(report, opts)
  assert_table(report, "report")
  local options = opts or {}
  assert_table(options, "opts")

  if options.json_path ~= nil then
    local encoded = vim.json.encode(report) .. "\n"
    write_text_file(options.json_path, encoded, false)
  end

  if options.md_path ~= nil or options.summary_path ~= nil then
    local markdown = M.render_markdown(report)
    if options.md_path ~= nil then
      write_text_file(options.md_path, markdown, false)
    end
    if options.summary_path ~= nil then
      write_text_file(options.summary_path, markdown, true)
    end
  end
end

return M
