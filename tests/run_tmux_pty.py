#!/usr/bin/env python3
"""Run S4 (isolated tmux resize/byte accounting) and S6 (native :terminal coexistence) tests.

Uses only the Python 3 standard library. Never reads ~/.tmux.conf or touches host tmux sessions.
"""

import argparse
from collections import deque
import errno
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time


ROOT = Path(__file__).resolve().parents[1]
TEXTLOCK = b"E565"

VALID_LAYERS = {"headless", "attached_plain", "attached_ui2", "pty", "tmux", "grid"}
VALID_TIERS = {"ci", "stress"}
VALID_SCOPES = {
    "local_trial",
    "local_delivery",
    "ci_pr",
    "ci_push",
    "ci_nightly",
    "ci_macos",
}
VALID_STATUSES = {"pass", "fail", "unavailable", "advisory_warn"}
VALID_WORKLOADS = {
    "noop_500",
    "single_cell_edit",
    "highlight_only",
    "layout_relayout",
    "bounded_log_burst",
    "S1_preview",
    "S2_tree",
    "S3_log_table",
    "S4_tmux",
}
VALID_SEVERITIES = {"hard_failure", "deprecation", "behavior_note"}
VALID_DISPOSITIONS = {"fix_required", "track_for_future", "env_external"}
VALID_MODES = {"strict", "nightly"}


def set_size(fd, cols, rows):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


def get_git_sha():
    env_sha = os.environ.get("GITHUB_SHA")
    if env_sha:
        return env_sha
    try:
        proc = subprocess.run(
            ["git", "rev-parse", "HEAD"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            return proc.stdout.strip()
    except OSError:
        pass
    return "unknown"


def is_in_support_range(nvim_version):
    if not isinstance(nvim_version, str):
        return False
    match = re.search(r"v?(\d+)\.(\d+)\.(\d+)([^\s]*)", nvim_version)
    if not match:
        return False
    major, minor, _, rest = match.groups()
    if int(major) != 0 or int(minor) not in (12, 13):
        return False
    lower_rest = (rest or "").lower()
    if "-dev" in lower_rest or "nightly" in lower_rest:
        return False
    return True


def is_devon_finding(finding):
    if finding.get("is_devon") is not None:
        return finding["is_devon"] is True
    src = str(finding.get("source") or "").replace("\\", "/")
    return "lua/devon/" in src or src in ("devon", "devon.nvim")


def sanitize_gha(value):
    return str(value or "").replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def escape_md_cell(value):
    if value is None:
        return "null"
    return str(value).replace("|", "\\|").replace("\r\n", " ").replace("\n", " ")


def build_environment(nvim_version=None, runtime="", term="", tmux_version=None):
    uname = os.uname()
    return {
        "nvim_version": nvim_version or "unknown",
        "runtime": runtime or "",
        "sha": get_git_sha(),
        "os": uname.sysname,
        "arch": uname.machine,
        "term": term,
        "network_isolated": True,
        "tmux_version": tmux_version,
    }


def validate_scenario_run(run):
    assert isinstance(run.get("scenario"), str) and run["scenario"]
    if run.get("layer") is not None:
        assert run["layer"] in VALID_LAYERS, f"invalid layer: {run['layer']!r}"
    profile = run["profile"]
    assert profile["tier"] in VALID_TIERS
    assert profile["scope"] in VALID_SCOPES
    env = run["environment"]
    for key in ("nvim_version", "sha", "os", "arch"):
        assert isinstance(env.get(key), str) and env[key]
    assert isinstance(env.get("runtime"), str)
    assert isinstance(env.get("term"), str)
    assert isinstance(env.get("network_isolated"), bool)
    assert env.get("tmux_version") is None or (
        isinstance(env["tmux_version"], str) and env["tmux_version"]
    )
    status = run["status"]
    assert status in VALID_STATUSES
    assertions = run["assertions"]
    assert isinstance(assertions["passed"], int) and assertions["passed"] >= 0
    assert isinstance(assertions["total"], int) and assertions["total"] >= assertions["passed"]
    assert isinstance(assertions["command"], str) and assertions["command"]
    assert isinstance(assertions["exit_code"], int)
    if status == "pass":
        assert assertions["passed"] == assertions["total"]
        assert assertions["exit_code"] == 0
    return run


def validate_metric_sample(metric):
    assert metric["workload"] in VALID_WORKLOADS
    for key in ("buf_writes", "pty_bytes_active", "pty_bytes_idle"):
        val = metric.get(key)
        assert val is None or (isinstance(val, int) and val >= 0)
    elapsed = metric["elapsed_ms"]
    assert isinstance(elapsed, dict)
    assert isinstance(elapsed["median"], (int, float)) and elapsed["median"] >= 0
    assert isinstance(elapsed["iterations"], int) and elapsed["iterations"] >= 1
    return metric


def validate_compat_finding(finding):
    assert finding["severity"] in VALID_SEVERITIES
    assert isinstance(finding.get("source"), str) and finding["source"]
    assert isinstance(finding.get("nvim_version"), str) and finding["nvim_version"]
    assert finding["disposition"] in VALID_DISPOSITIONS
    assert isinstance(finding.get("in_support_range"), bool)
    return finding


def evaluate_mode(mode, runs, findings):
    assert mode in VALID_MODES
    for run in runs:
        if run["status"] in ("fail", "unavailable"):
            return {"exit_code": 1, "status": "fail", "warnings": []}
    devon_deprecations = []
    for finding in findings:
        if finding["severity"] == "hard_failure":
            return {"exit_code": 1, "status": "fail", "warnings": []}
        if finding["severity"] == "deprecation" and is_devon_finding(finding):
            devon_deprecations.append(finding)
    if devon_deprecations:
        if mode == "strict":
            return {"exit_code": 1, "status": "fail", "warnings": []}
        warnings = []
        for finding in devon_deprecations:
            msg = finding.get("message") or finding.get("disposition") or "deprecation detected"
            warnings.append(
                f"::warning title=Devon Neovim nightly deprecation::"
                f"{sanitize_gha(finding['source'])}: {sanitize_gha(msg)}"
            )
        return {"exit_code": 0, "status": "advisory_warn", "warnings": warnings}
    return {"exit_code": 0, "status": "pass", "warnings": []}


def render_markdown(report):
    lines = [f"# {report.get('title', 'Devon S4/S6 Compatibility Report')}", ""]
    ev = report.get("evaluation", {})
    lines.append(f"- **Status**: `{escape_md_cell(ev.get('status', 'unknown'))}`")
    lines.append(f"- **Mode**: `{escape_md_cell(ev.get('mode', 'unknown'))}`")
    lines.append(f"- **Exit code**: `{ev.get('exit_code', '')}`")
    lines.append("")

    env = report.get("environment")
    if env:
        lines += [
            "## Environment",
            "",
            "| Field | Value |",
            "| --- | --- |",
            f"| `nvim_version` | {escape_md_cell(env.get('nvim_version'))} |",
            f"| `runtime` | {escape_md_cell(env.get('runtime'))} |",
            f"| `sha` | {escape_md_cell(env.get('sha'))} |",
            f"| `os` / `arch` | {escape_md_cell(str(env.get('os', '')) + ' / ' + str(env.get('arch', '')))} |",
            f"| `term` | {escape_md_cell(env.get('term'))} |",
            f"| `network_isolated` | {escape_md_cell(env.get('network_isolated'))} |",
            f"| `tmux_version` | {escape_md_cell(env.get('tmux_version'))} |",
            "",
        ]

    lines += ["## ScenarioRuns", ""]
    runs = report.get("runs", [])
    if not runs:
        lines.append("_None._")
    else:
        lines += [
            "| Scenario | Layer | Tier | Scope | Neovim | Status | Assertions | Exit | Summary |",
            "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
        ]
        for run in runs:
            a = run["assertions"]
            p = run["profile"]
            e = run["environment"]
            lines.append(
                f"| {escape_md_cell(run['scenario'])} | {escape_md_cell(run.get('layer'))} | "
                f"{escape_md_cell(p['tier'])} | {escape_md_cell(p['scope'])} | "
                f"{escape_md_cell(e['nvim_version'])} | `{escape_md_cell(run['status'])}` | "
                f"{a['passed']}/{a['total']} | {a['exit_code']} | "
                f"{escape_md_cell(a.get('failure_summary'))} |"
            )
    lines.append("")

    lines += ["## MetricSamples", ""]
    metrics = report.get("metrics", [])
    if not metrics:
        lines.append("_None._")
    else:
        lines += [
            "| Workload | buf_writes | elapsed_ms (median / n) | pty_bytes_active | pty_bytes_idle | Notes |",
            "| --- | --- | --- | --- | --- | --- |",
        ]
        for m in metrics:
            el = m["elapsed_ms"]
            el_text = f"{el['median']:.3f} ms ({el['iterations']})"
            lines.append(
                f"| `{escape_md_cell(m['workload'])}` | {escape_md_cell(m.get('buf_writes'))} | "
                f"{escape_md_cell(el_text)} | {escape_md_cell(m.get('pty_bytes_active'))} | "
                f"{escape_md_cell(m.get('pty_bytes_idle'))} | {escape_md_cell(m.get('notes'))} |"
            )
    lines.append("")

    lines += ["## CompatFindings", ""]
    findings = report.get("findings", [])
    if not findings:
        lines.append("_None._")
    else:
        lines += [
            "| Severity | Source | Neovim | In Range | Disposition | Message |",
            "| --- | --- | --- | --- | --- | --- |",
        ]
        for f in findings:
            lines.append(
                f"| `{escape_md_cell(f['severity'])}` | {escape_md_cell(f['source'])} | "
                f"{escape_md_cell(f['nvim_version'])} | {escape_md_cell(f['in_support_range'])} | "
                f"`{escape_md_cell(f['disposition'])}` | {escape_md_cell(f.get('message'))} |"
            )
    lines.append("")

    warnings = ev.get("warnings") or []
    if warnings:
        lines += ["## Warnings", ""]
        for w in warnings:
            lines.append(f"- `{w.replace('`', '\\`')}`")
    return "\n".join(lines).rstrip() + "\n"


def write_reports(report, json_path=None, md_path=None, summary_path=None):
    if json_path:
        path = Path(json_path)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(report, indent=2, sort_keys=False) + "\n", encoding="utf-8")
    if md_path or summary_path:
        md = render_markdown(report)
        if md_path:
            path = Path(md_path)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(md, encoding="utf-8")
        if summary_path:
            path = Path(summary_path)
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("a", encoding="utf-8") as handle:
                handle.write(md)


class PtyClient:
    """Non-blocking PTY client following tests/run_pty.py event/teardown patterns."""

    def __init__(self, argv, env, result_path, deadline, cols=120, rows=40, cwd=ROOT, truncate_result=True):
        self.deadline = deadline
        self.status = None
        self.eof = False
        self.events = deque()
        self.last_event = None
        self.partial = b""
        self.tail = b""
        self.output_bytes = 0
        self.textlock = False
        self.version = None
        self.version_line = None
        self.runtime = ""
        self.result = Path(result_path).open("w+b" if truncate_result else "r+b")
        try:
            self.pid, self.fd = pty.fork()
        except BaseException:
            self.result.close()
            raise
        if self.pid == 0:
            try:
                os.chdir(cwd)
                set_size(0, cols, rows)
                os.execve(argv[0], argv, env)
            except BaseException as exc:
                os.write(2, f"failed to exec {argv[0]}: {exc}\n".encode())
            finally:
                os._exit(127)
        try:
            os.set_blocking(self.fd, False)
        except BaseException:
            self.close()
            raise

    def poll(self):
        if self.status is None:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                self.status = os.waitstatus_to_exitcode(status)

    def _read_events(self):
        records = (self.partial + self.result.read()).split(b"\n")
        self.partial = records.pop()
        for record in records:
            if not record:
                continue
            event = json.loads(record)
            name = event.get("name")
            if name == "boot":
                val = event.get("value")
                if isinstance(val, dict):
                    self.version = val.get("version")
                    self.version_line = val.get("version_line")
                    self.runtime = val.get("runtime", "")
                else:
                    self.version = val
            elif name == "failure":
                raise RuntimeError(f"{event.get('value')}\nNeovim {self.version or 'unknown'}")
            else:
                self.last_event = event
                self.events.append(event)

    def drain(self, delay, capture=None):
        if self.eof or not select.select([self.fd], [], [], max(0.0, delay))[0]:
            if self.eof and delay > 0:
                time.sleep(delay)
            return 0
        total = 0
        for _ in range(16):
            try:
                chunk = os.read(self.fd, 65536)
            except BlockingIOError:
                break
            except OSError as exc:
                if exc.errno != errno.EIO:
                    raise
                chunk = b""
            if not chunk:
                self.eof = True
                break
            total += len(chunk)
            self.output_bytes += len(chunk)
            sample = self.tail + chunk
            self.textlock |= TEXTLOCK in sample
            self.tail = sample[-2048:]
            if capture is not None:
                capture.extend(chunk)
        return total

    def fail(self, message):
        raise RuntimeError(
            f"{message}\nNeovim {self.version or 'unknown'}, exit {self.status}, "
            f"{self.output_bytes} PTY bytes, last event {self.last_event!r}\n"
            f"PTY tail: {self.tail[-600:]!r}"
        )

    def await_event(self, expected, timeout=None):
        step_deadline = self.deadline if timeout is None else min(self.deadline, time.monotonic() + timeout)
        while True:
            self._read_events()
            self.poll()
            if self.textlock:
                self.fail("Neovim reported textlock error E565")
            if self.events:
                event = self.events.popleft()
                if event["name"] != expected:
                    self.fail(f"expected event {expected!r}, received {event!r}")
                return event
            if self.eof and self.status is not None:
                if expected is None and self.status == 0:
                    return None
                self.fail(f"child exited while waiting for {expected or 'clean shutdown'}")
            remaining = step_deadline - time.monotonic()
            if remaining <= 0:
                self.fail(f"timed out waiting for {expected or 'clean shutdown'}")
            self.drain(min(0.03, remaining))

    def wait_quiet(self, settle_ms=250, observe_ms=600):
        # First quiesce: drain any pending redraw bytes until settle_ms elapses.
        settle_end = time.monotonic() + settle_ms / 1000.0
        while time.monotonic() < settle_end:
            self.drain(min(0.02, settle_end - time.monotonic()))
        # Clean idle observation window: measure strictly emitted bytes.
        captured = bytearray()
        idle_end = time.monotonic() + observe_ms / 1000.0
        while True:
            remaining = idle_end - time.monotonic()
            if remaining <= 0:
                break
            self.drain(min(0.02, remaining), capture=captured)
        self._read_events()
        if self.textlock:
            self.fail("Neovim reported textlock error E565 during idle window")
        return len(captured), bytes(captured[:256])

    def send(self, data):
        if os.write(self.fd, data) != len(data):
            self.fail(f"short PTY write for {data!r}")

    def wait_for_shutdown(self, duration):
        stop = time.monotonic() + duration
        while True:
            self.poll()
            if self.status is not None and self.eof:
                return True
            remaining = stop - time.monotonic()
            if remaining <= 0:
                return False
            self.drain(min(0.02, remaining))

    def close(self):
        def signal_child(sig):
            try:
                os.killpg(self.pid, sig)
            except ProcessLookupError:
                if self.status is None:
                    try:
                        os.kill(self.pid, sig)
                    except ProcessLookupError:
                        pass

        try:
            if not self.wait_for_shutdown(0.1):
                signal_child(signal.SIGTERM)
                if not self.wait_for_shutdown(0.5):
                    signal_child(signal.SIGKILL)
                    if self.status is None:
                        _, status = os.waitpid(self.pid, 0)
                        self.status = os.waitstatus_to_exitcode(status)
        finally:
            os.close(self.fd)
            self.result.close()


def tmux_cmd(tmux_bin, socket, *args, check=False):
    return subprocess.run(
        [tmux_bin, "-L", socket, "-f", "/dev/null", *args],
        capture_output=True,
        text=True,
        timeout=5,
        check=check,
    )


def tmux_kill_server(tmux_bin, socket):
    try:
        subprocess.run(
            [tmux_bin, "-L", socket, "-f", "/dev/null", "kill-server"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        pass


S4_LUA_FIXTURE = r"""
local api = vim.api
local cfg = vim.json.decode(vim.env.DEVON_TMUX_CFG)
local result_path = vim.env.DEVON_TMUX_RESULT

local function report(name, value)
  assert(
    vim.fn.writefile(
      { vim.json.encode({ name = name, value = value }) },
      result_path,
      "a"
    ) == 0
  )
end

local probe = dofile("tests/helpers/compat_probe.lua")
local deprecate_handle = probe.install_deprecate_probe()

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

local function detect_version_line()
  local ok, output = pcall(vim.fn.execute, "version")
  if ok and type(output) == "string" then
    local first = output:match("(NVIM[^\r\n]+)")
    if first and first ~= "" then
      return first
    end
  end
  return "NVIM v" .. tostring(vim.version())
end

local function emit_findings()
  report("findings", deprecate_handle.records())
  deprecate_handle.uninstall()
end

api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = vim.schedule_wrap(checked(function()
    report("boot", {
      version = tostring(vim.version()),
      version_line = detect_version_line(),
      runtime = vim.env.VIMRUNTIME or "",
    })
    assert(vim.tbl_contains(
      vim.tbl_map(function(client)
        return (api.nvim_get_chan_info(client.chan).client or {}).name
      end, api.nvim_list_uis()),
      "nvim-tui"
    ), "expected nvim-tui UI")

    vim.o.mouse = ""
    vim.o.laststatus = 0
    vim.o.showtabline = 0
    vim.o.showcmd = false
    vim.o.ruler = false
    vim.o.termguicolors = cfg.termguicolors
    vim.o.ambiwidth = cfg.ambiwidth
    vim.o.updatetime = 60000

    local devon = require("devon")
    assert(devon.has("preview.follow"))
    assert(devon.has("layout.toggle_zoom"))
    assert(devon.has("status.native_progress"))

    -- Publish a running status item (no expiry timer so idle window stays strictly silent).
    devon.notify("S4 sync active", vim.log.levels.INFO, {
      key = "s4.sync",
      status = "running",
      title = "S4",
    })
    local status_text = devon.status({ max_width = 40 })
    assert(status_text:find("S4 sync active", 1, true), "status text missing: " .. tostring(status_text))

    local rows = {}
    for i = 1, 16 do
      rows[i] = {
        id = string.format("row-%02d", i),
        cells = {
          name = string.format("item-%02d %s", i, cfg.ambiwidth == "double" and "◆" or "alpha"),
          state = (i % 2 == 0) and "OK" or "WAIT",
          latency = string.format("%dms", i * 7),
        },
      }
    end

    local tbl = devon.table.new({
      columns = {
        { id = "name", title = "Name", flex = 1 },
        { id = "state", title = "State", width = 6 },
        { id = "latency", title = "Lat", width = 6, align = "right" },
      },
    })
    tbl:render(rows)

    local before_wins = api.nvim_list_wins()
    local closed_cleanly = false
    local layout
    layout = devon.layout.new({
      mode = cfg.mode,
      orientation = "auto",
      close_keys = false,
      panes = {
        { name = "list", title = "Items", widget = tbl },
        { name = "detail", title = "Detail" },
      },
      on_close = vim.schedule_wrap(checked(function()
        if not closed_cleanly then
          closed_cleanly = true
        end
      end)),
    })

    assert(layout:open(), "layout failed to open")
    assert(layout:focus("list"), "failed to focus list pane")
    assert(layout:orientation() == "horizontal", "expected horizontal, got " .. tostring(layout:orientation()))
    local list_buf = layout:pane("list"):bufnr()
    assert(vim.wait(1500, function()
      return api.nvim_buf_line_count(list_buf) >= #rows + 1
    end), "table rows did not flush to list buffer")
    assert(tbl:select_by_id("row-01"), "failed to select row-01")

    local detail_pane = layout:pane("detail")
    local controller = devon.preview.follow(tbl:selection_source(), detail_pane, function(id)
      return {
        lines = {
          "Detail for " .. tostring(id),
          "termguicolors=" .. tostring(vim.o.termguicolors),
          "ambiwidth=" .. tostring(vim.o.ambiwidth),
          "cols=" .. tostring(vim.o.columns) .. " lines=" .. tostring(vim.o.lines),
          "status=" .. devon.status({ max_width = 40 }),
        },
      }
    end)

    assert(vim.wait(1500, function()
      local first = api.nvim_buf_get_lines(detail_pane:bufnr(), 0, 1, true)[1]
      return first == "Detail for row-01"
    end), "initial preview did not render row-01")

    local nav_events = 0
    local function report_nav()
      nav_events = nav_events + 1
      local cur = tbl:current_id()
      assert(vim.wait(1500, function()
        local first = api.nvim_buf_get_lines(detail_pane:bufnr(), 0, 1, true)[1]
        return first == ("Detail for " .. tostring(cur))
      end), "preview did not follow " .. tostring(cur))
      report("nav", { step = nav_events, id = cur, orient = layout:orientation() })
    end

    -- Pure-keyboard test hooks on list pane buffer.
    vim.keymap.set("n", "J", checked(function()
      vim.cmd("normal! j")
      vim.schedule(checked(report_nav))
    end), { buffer = list_buf, silent = true })
    vim.keymap.set("n", "K", checked(function()
      vim.cmd("normal! k")
      vim.schedule(checked(report_nav))
    end), { buffer = list_buf, silent = true })

    -- Track resize completion cleanly without leaving any active timer during idle.
    local resize_target = nil
    local function check_resize()
      if not resize_target then
        return
      end
      if vim.o.columns == resize_target.cols and vim.o.lines == resize_target.rows then
        local orient = layout:orientation()
        if not resize_target.orient or orient == resize_target.orient then
          local done = resize_target
          resize_target = nil
          -- Validate no invalid/out-of-bounds float configs.
          for _, wid in ipairs(api.nvim_tabpage_list_wins(0)) do
            local wc = api.nvim_win_get_config(wid)
            if wc.relative ~= "" and not wc.hide then
              assert(wc.width >= 1 and wc.height >= 1, "degenerate float size")
            end
          end
          assert(vim.v.errmsg == "", "errmsg after resize: " .. vim.v.errmsg)
          report("resized", {
            cols = vim.o.columns,
            lines = vim.o.lines,
            orient = orient,
            expected_orient = done.orient,
          })
        end
      end
    end

    local resize_group = api.nvim_create_augroup("DevonS4Resize", { clear = true })
    api.nvim_create_autocmd({ "VimResized", "SafeState" }, {
      group = resize_group,
      callback = vim.schedule_wrap(checked(check_resize)),
    })

    -- Trigger resize checks via small control map letters '1'..'8'.
    for idx, spec in ipairs(cfg.resizes or {}) do
      vim.keymap.set("n", tostring(idx), checked(function()
        resize_target = spec
        check_resize()
      end), { buffer = list_buf, silent = true })
    end

    local zoom_count = 0
    vim.keymap.set("n", "Z", checked(function()
      assert(layout:toggle_zoom(), "toggle_zoom failed")
      zoom_count = zoom_count + 1
      report("zoom", { count = zoom_count, orient = layout:orientation() })
    end), { buffer = list_buf, silent = true })

    vim.keymap.set("n", "q", checked(function()
      pcall(api.nvim_del_augroup_by_id, resize_group)
      controller:destroy()
      layout:destroy()
      assert(vim.deep_equal(before_wins, api.nvim_list_wins()), "windows leaked after S4 close")
      assert(vim.o.mouse == "", "mouse option mutated")
      assert(vim.v.errmsg == "", "errmsg on exit: " .. vim.v.errmsg)
      emit_findings()
      report("passed", {
        nav_events = nav_events,
        zoom_count = zoom_count,
        termguicolors = vim.o.termguicolors,
        ambiwidth = vim.o.ambiwidth,
      })
      vim.cmd("qa!")
    end), { buffer = list_buf, silent = true })

    report("ready", {
      cols = vim.o.columns,
      lines = vim.o.lines,
      orient = layout:orientation(),
      status = status_text,
    })
  end)),
})
"""


def run_s4_pass(nvim, tmux_bin, pass_cfg, directory, deadline):
    socket = f"devon-s4-{os.getpid()}-{int(time.time() * 1000)}-{pass_cfg['id']}"
    fixture_path = directory / f"fixture_s4_{pass_cfg['id']}.lua"
    fixture_path.write_text(S4_LUA_FIXTURE, encoding="utf-8")
    result_path = directory / f"result_s4_{pass_cfg['id']}.jsonl"
    log_path = directory / f"nvim_s4_{pass_cfg['id']}.log"

    session = "devon"
    cfg_json = json.dumps(pass_cfg)
    client = None
    assertions_passed = 0
    assertions_total = 0

    def check(cond, msg):
        nonlocal assertions_passed, assertions_total
        assertions_total += 1
        if not cond:
            raise RuntimeError(f"S4 {pass_cfg['name']}: {msg}")
        assertions_passed += 1

    try:
        # Pre-create result file before launching tmux so early boot events are never truncated.
        result_path.write_bytes(b"")
        # Start isolated tmux server with -f /dev/null and zero status-bar/clock noise.
        proc = tmux_cmd(
            tmux_bin,
            socket,
            "new-session",
            "-d",
            "-s",
            session,
            "-x",
            "120",
            "-y",
            "40",
            "-c",
            str(ROOT),
            "env",
            "TERM=tmux-256color",
            f"NVIM_LOG_FILE={log_path}",
            f"DEVON_TMUX_CFG={cfg_json}",
            f"DEVON_TMUX_RESULT={result_path}",
            nvim,
            "-u",
            "NONE",
            "-i",
            "NONE",
            "--noplugin",
            "-n",
            "--cmd",
            "set rtp^=.",
            "-c",
            f"luafile {fixture_path}",
        )
        if proc.returncode != 0:
            raise RuntimeError(f"tmux new-session failed: {proc.stderr.strip() or proc.stdout.strip()}")

        # Disable tmux polling/status/rename/activity noise strictly on our isolated server.
        for opt_args in (
            ("set-option", "-g", "status", "off"),
            ("set-option", "-s", "escape-time", "10"),
            ("set-option", "-g", "default-terminal", "tmux-256color"),
            ("set-option", "-g", "mouse", "off"),
            ("set-option", "-g", "set-titles", "off"),
            ("set-option", "-g", "allow-rename", "off"),
            ("set-option", "-g", "automatic-rename", "off"),
            ("set-option", "-g", "visual-activity", "off"),
            ("set-option", "-g", "monitor-activity", "off"),
            ("set-option", "-g", "display-time", "0"),
        ):
            tmux_cmd(tmux_bin, socket, *opt_args)

        attach_env = dict(os.environ, TERM="xterm-256color")
        attach_argv = [tmux_bin, "-L", socket, "-f", "/dev/null", "attach-session", "-t", session]
        client = PtyClient(
            attach_argv,
            attach_env,
            result_path,
            deadline,
            cols=120,
            rows=40,
            truncate_result=False,
        )

        t0 = time.monotonic()
        ready = client.await_event("ready")
        check(ready["value"]["orient"] == "horizontal", f"initial orient {ready['value']!r}")

        # Keyboard navigation: move down and back up.
        client.send(b"J")
        ev_down = client.await_event("nav")
        check(ev_down["value"]["id"] == "row-02", f"expected row-02 after J, got {ev_down['value']!r}")
        client.send(b"K")
        ev_up = client.await_event("nav")
        check(ev_up["value"]["id"] == "row-01", f"expected row-01 after K, got {ev_up['value']!r}")

        if pass_cfg.get("do_zoom"):
            client.send(b"Z")
            client.await_event("zoom")
            client.send(b"Z")
            ev_unzoom = client.await_event("zoom")
            check(ev_unzoom["value"]["count"] == 2, f"unexpected zoom state {ev_unzoom['value']!r}")

        # Execute real PTY + tmux resize sequence.
        for idx, spec in enumerate(pass_cfg.get("resizes", []), start=1):
            cols, rows, expected_orient = spec["cols"], spec["rows"], spec["orient"]
            # Arm expected resize state before firing TIOCSWINSZ / tmux resize-window.
            client.send(str(idx).encode("ascii"))
            set_size(client.fd, cols, rows)
            tmux_cmd(tmux_bin, socket, "resize-window", "-t", session, "-x", str(cols), "-y", str(rows))
            ev = client.await_event("resized", timeout=6.0)
            val = ev["value"]
            check(
                val["cols"] == cols and val["lines"] == rows,
                f"resize mismatch expected {cols}x{rows}, got {val['cols']}x{val['lines']}",
            )
            if expected_orient:
                check(
                    val["orient"] == expected_orient,
                    f"orient mismatch at {cols}x{rows}: expected {expected_orient}, got {val['orient']}",
                )

        active_bytes = client.output_bytes
        idle_bytes, idle_sample = client.wait_quiet(settle_ms=250, observe_ms=600)
        check(
            idle_bytes == 0,
            f"pty_bytes_idle must be 0, got {idle_bytes} bytes (sample={idle_sample!r})",
        )

        client.send(b"q")
        findings_ev = client.await_event("findings")
        passed_ev = client.await_event("passed")
        client.await_event(None)
        elapsed_ms = (time.monotonic() - t0) * 1000.0
        check(passed_ev["value"]["termguicolors"] == pass_cfg["termguicolors"], "termguicolors mismatch")
        check(passed_ev["value"]["ambiwidth"] == pass_cfg["ambiwidth"], "ambiwidth mismatch")

        return {
            "pass_id": pass_cfg["id"],
            "name": pass_cfg["name"],
            "version": client.version,
            "version_line": client.version_line,
            "runtime": client.runtime,
            "assertions_passed": assertions_passed,
            "assertions_total": assertions_total,
            "active_bytes": active_bytes,
            "idle_bytes": idle_bytes,
            "elapsed_ms": elapsed_ms,
            "findings_raw": findings_ev["value"] or [],
        }
    finally:
        if client is not None:
            client.close()
        tmux_kill_server(tmux_bin, socket)


def run_s4(nvim, profile, scope, mode, cmd_str):
    tmux_bin = shutil.which("tmux")
    if tmux_bin is None:
        env = build_environment(term="tmux-256color", tmux_version=None)
        run = validate_scenario_run(
            {
                "scenario": "S4: tmux resize and byte accounting",
                "layer": "tmux",
                "profile": {"tier": profile, "scope": scope},
                "environment": env,
                "status": "unavailable",
                "assertions": {
                    "passed": 0,
                    "total": 1,
                    "command": cmd_str,
                    "exit_code": 1,
                    "failure_summary": "tmux executable unavailable (required for S4)",
                },
            }
        )
        print("FAIL S4: tmux executable unavailable", file=sys.stderr, flush=True)
        return run, [], [], env

    ver_proc = subprocess.run([tmux_bin, "-V"], capture_output=True, text=True, timeout=5, check=False)
    tmux_version = ver_proc.stdout.strip() or ver_proc.stderr.strip() or "unknown"

    cycle = [
        {"cols": 70, "rows": 55, "orient": "vertical"},
        {"cols": 40, "rows": 12, "orient": "single"},
        {"cols": 220, "rows": 65, "orient": "horizontal"},
        {"cols": 120, "rows": 40, "orient": "horizontal"},
    ]
    resizes_p1 = list(cycle) if profile == "ci" else list(cycle) + list(cycle)
    resizes_p2 = [] if profile == "ci" else list(cycle)

    passes = [
        {
            "id": "p1",
            "name": "truecolor/single",
            "termguicolors": True,
            "ambiwidth": "single",
            "mode": "float",
            "do_zoom": False,
            "resizes": resizes_p1,
        },
        {
            "id": "p2",
            "name": "16color/double",
            "termguicolors": False,
            "ambiwidth": "double",
            "mode": "split",
            "do_zoom": True,
            "resizes": resizes_p2,
        },
    ]

    passed = 0
    total = 0
    active_total = 0
    idle_total = 0
    elapsed_samples = []
    findings = []
    failures = []
    env = build_environment(term="tmux-256color", tmux_version=tmux_version)

    with tempfile.TemporaryDirectory(prefix="devon-s4-tmux-") as tmp:
        directory = Path(tmp)
        for cfg in passes:
            deadline = time.monotonic() + (35 if profile == "stress" else 25)
            try:
                res = run_s4_pass(nvim, tmux_bin, cfg, directory, deadline)
                env = build_environment(
                    nvim_version=res["version_line"],
                    runtime=res["runtime"],
                    term="tmux-256color",
                    tmux_version=tmux_version,
                )
                passed += res["assertions_passed"]
                total += res["assertions_total"]
                active_total += res["active_bytes"]
                idle_total += res["idle_bytes"]
                elapsed_samples.append(res["elapsed_ms"])
                for rec in res["findings_raw"]:
                    findings.append(
                        validate_compat_finding(
                            {
                                "severity": "deprecation",
                                "source": rec.get("source") or "external",
                                "nvim_version": res["version_line"],
                                "in_support_range": is_in_support_range(res["version_line"]),
                                "disposition": "fix_required" if rec.get("is_devon") else "env_external",
                                "message": f"{rec.get('name')} deprecated (use {rec.get('alternative')})",
                                "repro_command": cmd_str,
                                "is_devon": bool(rec.get("is_devon")),
                            }
                        )
                    )
                print(
                    f"PASS S4 [{cfg['name']}] (Neovim {res['version']}, {tmux_version}, "
                    f"active={res['active_bytes']}B, idle={res['idle_bytes']}B, "
                    f"{res['assertions_passed']}/{res['assertions_total']} assertions)",
                    flush=True,
                )
            except (RuntimeError, OSError, ValueError, subprocess.SubprocessError) as exc:
                total += 1
                msg = str(exc)
                failures.append(msg)
                print(f"FAIL S4 [{cfg['name']}]: {msg}", file=sys.stderr, flush=True)

    status = "fail" if failures else "pass"
    exit_code = 1 if failures else 0
    if not failures:
        ev = evaluate_mode(mode, [], findings)
        if ev["status"] == "fail":
            status = "fail"
            exit_code = 1
            failures.append("Devon vim.deprecate detected under strict mode")
        elif ev["status"] == "advisory_warn":
            status = "advisory_warn"

    run = validate_scenario_run(
        {
            "scenario": "S4: tmux resize and byte accounting",
            "layer": "tmux",
            "profile": {"tier": profile, "scope": scope},
            "environment": env,
            "status": status,
            "assertions": {
                "passed": passed,
                "total": max(total, 1),
                "command": cmd_str,
                "exit_code": exit_code,
                "failure_summary": "; ".join(failures) if failures else None,
            },
        }
    )

    metrics = []
    if elapsed_samples:
        ordered = sorted(elapsed_samples)
        mid = len(ordered) // 2
        median = ordered[mid] if len(ordered) % 2 == 1 else (ordered[mid - 1] + ordered[mid]) / 2.0
        metrics.append(
            validate_metric_sample(
                {
                    "workload": "S4_tmux",
                    "scenario": "S4",
                    "buf_writes": None,
                    "elapsed_ms": {
                        "median": round(median, 3),
                        "iterations": len(ordered),
                        "min": round(ordered[0], 3),
                        "max": round(ordered[-1], 3),
                        "samples": [round(x, 3) for x in ordered],
                    },
                    "pty_bytes_active": active_total,
                    "pty_bytes_idle": idle_total,
                    "notes": f"{tmux_version}, passes={len(passes)}, profile={profile}",
                }
            )
        )
    return run, metrics, findings, env


S6_LUA_FIXTURE = r"""
local api, fn = vim.api, vim.fn
local cfg = vim.json.decode(vim.env.DEVON_S6_CFG)
local result_path = vim.env.DEVON_S6_RESULT

local function report(name, value)
  assert(
    fn.writefile(
      { vim.json.encode({ name = name, value = value }) },
      result_path,
      "a"
    ) == 0
  )
end

local probe = dofile("tests/helpers/compat_probe.lua")
local deprecate_handle = probe.install_deprecate_probe()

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

local function detect_version_line()
  local ok, output = pcall(fn.execute, "version")
  if ok and type(output) == "string" then
    local first = output:match("(NVIM[^\r\n]+)")
    if first and first ~= "" then
      return first
    end
  end
  return "NVIM v" .. tostring(vim.version())
end

api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = vim.schedule_wrap(checked(function()
    report("boot", {
      version = tostring(vim.version()),
      version_line = detect_version_line(),
      runtime = vim.env.VIMRUNTIME or "",
    })
    assert(vim.tbl_contains(
      vim.tbl_map(function(client)
        return (api.nvim_get_chan_info(client.chan).client or {}).name
      end, api.nvim_list_uis()),
      "nvim-tui"
    ), "expected nvim-tui UI")

    vim.o.mouse = ""
    vim.o.laststatus = 0
    vim.o.showtabline = 0
    vim.o.updatetime = 60000

    local devon = require("devon")
    local orig_win = api.nvim_get_current_win()
    local checks = {}
    local function record_check(name, ok, detail)
      checks[#checks + 1] = { name = name, ok = ok and true or false, detail = detail }
      report("check", { name = name, ok = ok and true or false, detail = detail })
    end

    local function job_alive(job)
      return fn.jobwait({ job }, 0)[1] == -1
    end

    -- Create a minimal short-lived native :terminal split (cat echoes nothing unless written to).
    vim.cmd("vsplit")
    local term_win = api.nvim_get_current_win()
    local term_buf = api.nvim_create_buf(false, true)
    api.nvim_win_set_buf(term_win, term_buf)
    local term_job = fn.jobstart({ "/bin/sh", "-c", "exec cat" }, { term = true })
    assert(term_job > 0, "failed to start :terminal job")
    local term_pid = fn.jobpid(term_job)
    assert(vim.wait(1000, function()
      return vim.bo[term_buf].buftype == "terminal" and job_alive(term_job)
    end), "terminal buffer not ready")
    report("term_started", { pid = term_pid, winid = term_win, bufnr = term_buf, job = term_job })

    local initial_lines = api.nvim_buf_get_lines(term_buf, 0, -1, true)
    local function term_untouched()
      return api.nvim_buf_is_valid(term_buf)
        and vim.bo[term_buf].buftype == "terminal"
        and job_alive(term_job)
        and vim.deep_equal(initial_lines, api.nvim_buf_get_lines(term_buf, 0, -1, true))
    end

    -- ------------------------------------------------------------------
    -- Sub-check 6a: Adjacent :terminal in nt mode with popup/split/layout/prompt/confirm/close_all
    -- ------------------------------------------------------------------
    vim.cmd("stopinsert")
    assert(vim.wait(500, function()
      return api.nvim_get_mode().mode == "nt"
    end), "expected nt mode before 6a, got " .. api.nvim_get_mode().mode)

    local pop = devon.popup({ title = "S6 Popup", width = 30, height = 5 })
    assert(pop:open(), "S6 popup open failed")
    local ok_pop = term_untouched()
    pop:destroy()
    record_check("6a_popup", ok_pop, { win = api.nvim_get_current_win(), mode = api.nvim_get_mode().mode })

    local sp = devon.split({ title = "S6 Split", width = 30 })
    assert(sp:open(), "S6 split open failed")
    local ok_sp = term_untouched()
    sp:destroy()
    record_check("6a_split", ok_sp, { win = api.nvim_get_current_win(), mode = api.nvim_get_mode().mode })

    local lay = devon.layout.new({
      mode = "float",
      panes = { { name = "list", title = "List" }, { name = "detail", title = "Detail" } },
    })
    assert(lay:open(), "S6 layout open failed")
    assert(lay:toggle_zoom(), "S6 layout zoom failed")
    assert(lay:toggle_zoom(), "S6 layout unzoom failed")
    local ok_lay = term_untouched()
    lay:destroy()
    record_check("6a_layout_zoom", ok_lay, { win = api.nvim_get_current_win(), mode = api.nvim_get_mode().mode })

    -- Open popup + split + layout simultaneously and clear via close_all().
    local pop2 = devon.popup({ title = "S6 Pop2", width = 28, height = 4 })
    local sp2 = devon.split({ title = "S6 Sp2", width = 28 })
    local lay2 = devon.layout.new({
      mode = "float",
      panes = { { name = "a" }, { name = "b" } },
    })
    assert(pop2:open() and sp2:open() and lay2:open())
    devon.close_all()
    local ok_close_all = term_untouched() and not pop2:is_open() and not sp2:is_open() and not lay2:is_open()
    record_check("6a_close_all", ok_close_all, {
      win = api.nvim_get_current_win(),
      term_win = term_win,
      mode = api.nvim_get_mode().mode,
      alive = job_alive(term_job),
    })

    -- Also test prompt & confirm opened from nt mode.
    api.nvim_set_current_win(term_win)
    assert(vim.wait(500, function()
      return api.nvim_get_mode().mode == "nt"
    end))
    local p_nt_val = "unset"
    local p_nt = devon.prompt({ title = "S6 NT Prompt", width = 30 }, function(v)
      p_nt_val = v
    end)
    assert(p_nt:is_open())
    p_nt:cancel()
    assert(vim.wait(500, function()
      return not p_nt:is_open() and p_nt_val ~= "unset"
    end))
    record_check("6a_nt_prompt", term_untouched() and api.nvim_get_current_win() == term_win and api.nvim_get_mode().mode == "nt", {
      win = api.nvim_get_current_win(),
      term_win = term_win,
      mode = api.nvim_get_mode().mode,
      fn_mode = fn.mode(),
      fn_mode_full = fn.mode(1),
      val = p_nt_val,
    })

    local c_nt_val = "unset"
    local c_nt = devon.confirm({ title = "S6 NT Confirm", message = "Keep terminal?" }, function(v)
      c_nt_val = v
    end)
    assert(c_nt:is_open())
    c_nt:cancel()
    assert(vim.wait(500, function()
      return not c_nt:is_open() and c_nt_val ~= "unset"
    end))
    record_check("6a_nt_confirm", term_untouched() and api.nvim_get_current_win() == term_win and api.nvim_get_mode().mode == "nt", {
      win = api.nvim_get_current_win(),
      term_win = term_win,
      mode = api.nvim_get_mode().mode,
      fn_mode = fn.mode(),
      fn_mode_full = fn.mode(1),
      val = c_nt_val,
    })

    -- ------------------------------------------------------------------
    -- Sub-check 6b: Trigger prompt & confirm from REAL t (Terminal-Insert) mode
    -- ------------------------------------------------------------------
    local function finish_t_check(name, cb_val, expected_cb, extra)
      vim.schedule(checked(function()
        -- Wait briefly for stopinsert/focus restoration to fully settle on the main loop.
        vim.wait(300, function()
          local m = api.nvim_get_mode().mode
          return m ~= "i" and api.nvim_get_current_win() == term_win
        end, 10)
        local cur_win = api.nvim_get_current_win()
        local api_mode = api.nvim_get_mode().mode
        local fn_mode = fn.mode()
        local fn_mode_full = fn.mode(1)
        local alive = job_alive(term_job)
        local ok = (cur_win == term_win)
          and alive
          and (api_mode == "nt" and fn_mode_full == "nt")
          and (cb_val == expected_cb)
          and term_untouched()
        local detail = {
          returned_win = cur_win,
          term_win = term_win,
          returned_mode = api_mode,
          fn_mode = fn_mode,
          fn_mode_full = fn_mode_full,
          job_alive = alive,
          callback_value = cb_val == nil and vim.NIL or cb_val,
          expected_callback = expected_cb == nil and vim.NIL or expected_cb,
        }
        if extra then
          for k, v in pairs(extra) do
            detail[k] = v
          end
        end
        record_check(name, ok, detail)
        report("t_done", { name = name, ok = ok, mode = api_mode, fn_mode = fn_mode, fn_mode_full = fn_mode_full })
      end))
    end

    local active_t_case = nil
    vim.keymap.set("t", "<F6>", checked(function()
      local start_mode = api.nvim_get_mode().mode
      local spec = active_t_case
      local open_info = { start_mode = start_mode }
      assert(start_mode == "t", "expected mode 't' when triggering prompt, got " .. start_mode)
      devon.prompt({ title = "S6 T Prompt", width = 34 }, function(val)
        finish_t_check(spec.name, val, spec.expected, open_info)
      end)
      vim.schedule(function()
        open_info.prompt_settled_mode = api.nvim_get_mode().mode
        open_info.prompt_settled_fn_mode = fn.mode(1)
        report("t_modal_open", {
          name = spec.name,
          start_mode = start_mode,
          settled_mode = open_info.prompt_settled_mode,
          settled_fn_mode = open_info.prompt_settled_fn_mode,
        })
      end)
    end), { buffer = term_buf, silent = true })

    vim.keymap.set("t", "<F7>", checked(function()
      local start_mode = api.nvim_get_mode().mode
      local spec = active_t_case
      assert(start_mode == "t", "expected mode 't' when triggering confirm, got " .. start_mode)
      devon.confirm({ title = "S6 T Confirm", message = "Return to nt?" }, function(val)
        finish_t_check(spec.name, val, spec.expected)
      end)
      report("t_modal_open", { name = spec.name, start_mode = start_mode })
    end), { buffer = term_buf, silent = true })

    local t_cases = {
      prompt_cancel = { name = "6b_t_prompt_cancel", expected = nil },
      prompt_submit = { name = "6b_t_prompt_submit", expected = "hello" },
      confirm_cancel = { name = "6b_t_confirm_cancel", expected = false },
      confirm_approve = { name = "6b_t_confirm_approve", expected = true },
    }
    -- Normal-mode helper keys (only reachable from Python orchestrator) to enter t mode cleanly.
    local function arm_t_case(spec)
      return checked(function()
        active_t_case = spec
        api.nvim_set_current_win(term_win)
        vim.cmd.startinsert()
        vim.schedule(checked(function()
          assert(vim.wait(300, function() return api.nvim_get_mode().mode == "t" end),
            "did not enter t mode, got " .. api.nvim_get_mode().mode)
          report("t_armed", { name = active_t_case.name, mode = api.nvim_get_mode().mode })
        end))
      end)
    end
    vim.keymap.set("n", "g1", arm_t_case(t_cases.prompt_cancel), { buffer = term_buf, silent = true })
    vim.keymap.set("n", "g2", arm_t_case(t_cases.prompt_submit), { buffer = term_buf, silent = true })
    vim.keymap.set("n", "g3", arm_t_case(t_cases.confirm_cancel), { buffer = term_buf, silent = true })
    vim.keymap.set("n", "g4", arm_t_case(t_cases.confirm_approve), { buffer = term_buf, silent = true })

    -- Phase 2 trigger (after Python completes all 4 real PTY t-mode checks): 6c, 6d, stress, 6e.
    vim.keymap.set("n", "g9", checked(function()
      -- 6c: Illegal preview rejection for buftype == "terminal".
      local confirm_ok, confirm_err = pcall(function()
        devon.confirm({
          title = "Illegal",
          message = "Must reject terminal",
          preview = {
            bufnr = term_buf,
            changedtick = api.nvim_buf_get_changedtick(term_buf),
            review = { id = "s6-r1", name = "terminal", version = "1" },
          },
        }, function() end)
      end)
      record_check("6c_confirm_rejects_terminal", not confirm_ok, { err = tostring(confirm_err) })

      local src_tbl = devon.table.new({ columns = { { id = "name", title = "Name" } } })
      src_tbl:render({ { id = "t1", cells = { name = "term-preview-test" } } })
      local p_lay = devon.layout.new({
        mode = "float",
        panes = { { name = "src", widget = src_tbl }, { name = "prev" } },
      })
      assert(p_lay:open())
      local prev_pane = p_lay:pane("prev")
      local prev_home = prev_pane:bufnr()
      local ctrl = devon.preview.follow(src_tbl:selection_source(), prev_pane, function()
        return { bufnr = term_buf }
      end)
      vim.wait(100, function() return false end)
      local follow_rejected = prev_pane:bufnr() == prev_home and prev_pane:bufnr() ~= term_buf
      record_check("6c_preview_follow_rejects_terminal", follow_rejected, {
        prev_buf = prev_pane:bufnr(),
        prev_home = prev_home,
        term_buf = term_buf,
      })
      ctrl:destroy()
      p_lay:destroy()

      -- Stress extra: concurrent resize + nested modal while :terminal coexists.
      if cfg.profile == "stress" then
        local slay = devon.layout.new({
          mode = "split",
          panes = { { name = "s1", title = "S1" }, { name = "s2", title = "S2" } },
        })
        assert(slay:open())
        local sp_done = "unset"
        local sp_prompt = devon.prompt({ title = "Nested Stress", width = 26 }, function(v)
          sp_done = v
        end)
        assert(sp_prompt:is_open())
        sp_prompt:cancel()
        assert(vim.wait(500, function() return not sp_prompt:is_open() and sp_done ~= "unset" end))
        local stress_ok = term_untouched()
        slay:destroy()
        record_check("stress_nested_modal", stress_ok, { win = api.nvim_get_current_win() })
      end

      -- 6d: Sole ordinary window E444 & split fallback.
      for _, wid in ipairs(api.nvim_tabpage_list_wins(0)) do
        if wid ~= term_win and api.nvim_win_get_config(wid).relative == "" then
          pcall(api.nvim_win_close, wid, true)
        end
      end
      local ordinary = vim.tbl_filter(function(wid)
        return api.nvim_win_get_config(wid).relative == ""
      end, api.nvim_tabpage_list_wins(0))
      assert(#ordinary == 1 and ordinary[1] == term_win, "expected term_win as sole ordinary window")

      local sole_sp = devon.split({ title = "S6 Sole Split", width = 30 })
      assert(sole_sp:open(), "sole split failed to open")
      local sole_open_ok = api.nvim_win_is_valid(term_win)
        and job_alive(term_job)
        and not (vim.v.errmsg or ""):find("E444", 1, true)
      sole_sp:destroy()
      local sole_close_ok = api.nvim_win_is_valid(term_win)
        and api.nvim_get_current_win() == term_win
        and job_alive(term_job)
        and not (vim.v.errmsg or ""):find("E444", 1, true)
      record_check("6d_sole_window_e444", sole_open_ok and sole_close_ok, {
        open_ok = sole_open_ok,
        close_ok = sole_close_ok,
        cur_win = api.nvim_get_current_win(),
        term_win = term_win,
        errmsg = vim.v.errmsg,
      })

      -- 6e: Clean teardown of :terminal job and buffer.
      fn.jobstop(term_job)
      local wait_rc = fn.jobwait({ term_job }, 2000)[1]
      local stopped = wait_rc >= 0 or not job_alive(term_job)
      record_check("6e_term_job_stopped", stopped, { pid = term_pid, wait_rc = wait_rc })
      if api.nvim_buf_is_valid(term_buf) then
        pcall(api.nvim_buf_delete, term_buf, { force = true })
      end

      assert(vim.o.mouse == "", "mouse option mutated")
      report("findings", deprecate_handle.records())
      deprecate_handle.uninstall()
      report("passed", { checks = checks, orig_win = orig_win, term_pid = term_pid })
      vim.cmd("qa!")
    end), { buffer = term_buf, silent = true })

    api.nvim_set_current_win(term_win)
    assert(vim.wait(500, function() return api.nvim_get_mode().mode == "nt" end))
    report("ready", { term_win = term_win, term_buf = term_buf, term_pid = term_pid })
  end)),
})
"""


def pid_alive_non_zombie(pid):
    if pid is None or pid <= 0:
        return False
    stat_path = Path(f"/proc/{pid}/stat")
    if stat_path.exists():
        try:
            content = stat_path.read_text(encoding="utf-8", errors="ignore")
            rparen = content.rfind(")")
            if rparen != -1:
                state = content[rparen + 2 : rparen + 3]
                if state == "Z":
                    return False
        except OSError:
            return False
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def run_s6(nvim, profile, scope, mode, cmd_str):
    env = build_environment(term="xterm-256color", tmux_version=None)
    findings = []
    checks = []
    failures = []
    term_pid = None
    elapsed_ms = 0.0

    with tempfile.TemporaryDirectory(prefix="devon-s6-term-") as tmp:
        directory = Path(tmp)
        fixture_path = directory / "fixture_s6.lua"
        fixture_path.write_text(S6_LUA_FIXTURE, encoding="utf-8")
        result_path = directory / "result_s6.jsonl"
        log_path = directory / "nvim_s6.log"

        child_env = dict(
            os.environ,
            TERM="xterm-256color",
            NVIM_LOG_FILE=str(log_path),
            DEVON_S6_CFG=json.dumps({"profile": profile}),
            DEVON_S6_RESULT=str(result_path),
        )
        argv = [
            nvim,
            "-u",
            "NONE",
            "-i",
            "NONE",
            "--noplugin",
            "-n",
            "--cmd",
            "set rtp^=.",
            "-c",
            f"luafile {fixture_path}",
        ]
        deadline = time.monotonic() + (30 if profile == "stress" else 20)
        client = PtyClient(argv, child_env, result_path, deadline, cols=120, rows=40)
        t0 = time.monotonic()

        def consume_until(target_name, timeout=6.0):
            step_deadline = min(client.deadline, time.monotonic() + timeout)
            while True:
                client._read_events()
                client.poll()
                if client.textlock:
                    client.fail("Neovim reported textlock error E565")
                while client.events:
                    ev = client.events.popleft()
                    name = ev["name"]
                    if name == "check":
                        checks.append(ev["value"])
                    elif name == "term_started":
                        nonlocal term_pid
                        term_pid = ev["value"]["pid"]
                    if name == target_name:
                        return ev
                    if name not in ("check", "term_started"):
                        client.fail(f"expected event {target_name!r}, received {ev!r}")
                if client.eof and client.status is not None:
                    if target_name is None and client.status == 0:
                        return None
                    client.fail(f"child exited while waiting for {target_name or 'clean shutdown'}")
                remaining = step_deadline - time.monotonic()
                if remaining <= 0:
                    client.fail(f"timed out waiting for {target_name or 'clean shutdown'}")
                client.drain(min(0.03, remaining))

        try:
            consume_until("ready")
            env = build_environment(
                nvim_version=client.version_line,
                runtime=client.runtime,
                term="xterm-256color",
                tmux_version=None,
            )

            # Real PTY sequence for all 4 t-mode modal close checks (Q1 contract).
            t_sequences = [
                (b"g1", b"\x1b[17~", b"draft\x1b", "6b_t_prompt_cancel"),
                (b"g2", b"\x1b[17~", b"hello\r", "6b_t_prompt_submit"),
                (b"g3", b"\x1b[18~", b"\x1b", "6b_t_confirm_cancel"),
                (b"g4", b"\x1b[18~", b"l\r", "6b_t_confirm_approve"),
            ]
            for arm_key, trigger_key, modal_keys, label in t_sequences:
                client.send(arm_key)
                armed = consume_until("t_armed")
                if armed["value"]["mode"] != "t":
                    raise RuntimeError(f"{label}: failed to enter t mode: {armed['value']!r}")
                client.send(trigger_key)
                consume_until("t_modal_open")
                # Small pause lets prompt startinsert/redraw or confirm focus settle over PTY.
                client.drain(0.06)
                client.send(modal_keys)
                consume_until("t_done")

            if profile == "stress":
                set_size(client.fd, 70, 55)
                client.drain(0.08)
                set_size(client.fd, 120, 40)
                client.drain(0.08)

            client.send(b"g9")
            findings_ev = consume_until("findings")
            consume_until("passed")
            consume_until(None)
            elapsed_ms = (time.monotonic() - t0) * 1000.0

            for rec in findings_ev["value"] or []:
                findings.append(
                    validate_compat_finding(
                        {
                            "severity": "deprecation",
                            "source": rec.get("source") or "external",
                            "nvim_version": client.version_line,
                            "in_support_range": is_in_support_range(client.version_line),
                            "disposition": "fix_required" if rec.get("is_devon") else "env_external",
                            "message": f"{rec.get('name')} deprecated (use {rec.get('alternative')})",
                            "repro_command": cmd_str,
                            "is_devon": bool(rec.get("is_devon")),
                        }
                    )
                )
        except (RuntimeError, OSError, ValueError) as exc:
            failures.append(str(exc))
            print(f"FAIL S6 runtime: {exc}", file=sys.stderr, flush=True)
        finally:
            elapsed_ms = (time.monotonic() - t0) * 1000.0
            client.close()

    # Verify zero orphan child processes remain after Neovim exits.
    if term_pid is not None:
        orphan_deadline = time.monotonic() + 0.5
        while pid_alive_non_zombie(term_pid) and time.monotonic() < orphan_deadline:
            time.sleep(0.05)
        orphan_clean = not pid_alive_non_zombie(term_pid)
        checks.append(
            {
                "name": "6e_no_orphan_process",
                "ok": orphan_clean,
                "detail": {"term_pid": term_pid, "alive_after_exit": not orphan_clean},
            }
        )

    passed = sum(1 for c in checks if c["ok"])
    total = len(checks)
    failed_checks = 0
    for c in checks:
        mark = "PASS" if c["ok"] else "FAIL"
        print(f"  {mark} S6.{c['name']}: {json.dumps(c['detail'], ensure_ascii=False)}", flush=True)
        if not c["ok"]:
            failed_checks += 1
            failures.append(f"{c['name']}: {json.dumps(c['detail'], ensure_ascii=False)}")
    if len(failures) > failed_checks:
        total += len(failures) - failed_checks

    status = "fail" if failures else "pass"
    exit_code = 1 if failures else 0
    if not failures:
        ev = evaluate_mode(mode, [], findings)
        if ev["status"] == "fail":
            status = "fail"
            exit_code = 1
            failures.append("Devon vim.deprecate detected under strict mode")
        elif ev["status"] == "advisory_warn":
            status = "advisory_warn"

    summary_line = f"{'PASS' if status != 'fail' else 'FAIL'} S6 (Neovim {env['nvim_version']}, {passed}/{total} checks, {elapsed_ms:.1f}ms)"
    print(summary_line, flush=True)

    run = validate_scenario_run(
        {
            "scenario": "S6: native :terminal coexistence",
            "layer": "pty",
            "profile": {"tier": profile, "scope": scope},
            "environment": env,
            "status": status,
            "assertions": {
                "passed": passed,
                "total": max(total, 1),
                "command": cmd_str,
                "exit_code": exit_code,
                "failure_summary": "; ".join(failures) if failures else None,
            },
        }
    )
    return run, [], findings, env


def interrupt(signum, _frame):
    raise KeyboardInterrupt(signal.Signals(signum).name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nvim", default=os.environ.get("NVIM_BIN", "nvim"))
    parser.add_argument("--case", choices=("tmux", "terminal", "all"), default="all")
    parser.add_argument("--profile", choices=("ci", "stress"), default=os.environ.get("DEVON_PROFILE", "ci"))
    parser.add_argument("--mode", choices=("strict", "nightly"), default=os.environ.get("DEVON_COMPAT_MODE", "strict"))
    parser.add_argument("--report-json")
    parser.add_argument("--report-md")
    parser.add_argument("--summary")
    args = parser.parse_args()

    nvim = shutil.which(args.nvim)
    if nvim is None:
        parser.error(f"Neovim executable unavailable: {args.nvim}")
    nvim = str(Path(nvim).resolve())

    scope = os.environ.get("DEVON_SCOPE", "local_trial")
    if scope not in VALID_SCOPES:
        scope = "local_trial"

    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, interrupt)

    cmd_str = " ".join(sys.argv)
    runs = []
    metrics = []
    findings = []
    report_env = build_environment(term=os.environ.get("TERM", ""))

    if args.case in ("tmux", "all"):
        run, s4_metrics, s4_findings, s4_env = run_s4(nvim, args.profile, scope, args.mode, cmd_str)
        runs.append(run)
        metrics.extend(s4_metrics)
        findings.extend(s4_findings)
        report_env = s4_env

    if args.case in ("terminal", "all"):
        run, s6_metrics, s6_findings, s6_env = run_s6(nvim, args.profile, scope, args.mode, cmd_str)
        runs.append(run)
        metrics.extend(s6_metrics)
        findings.extend(s6_findings)
        if report_env.get("nvim_version") == "unknown":
            report_env = s6_env

    evaluation = evaluate_mode(args.mode, runs, findings)
    for warning in evaluation["warnings"]:
        print(warning, flush=True)

    report = {
        "title": "Devon S4/S6 Native Terminal & tmux Verification",
        "environment": report_env,
        "evaluation": {
            "mode": args.mode,
            "status": evaluation["status"],
            "exit_code": evaluation["exit_code"],
            "warnings": evaluation["warnings"],
        },
        "runs": runs,
        "metrics": metrics,
        "findings": findings,
        "warnings": evaluation["warnings"],
    }
    write_reports(report, args.report_json, args.report_md, args.summary)
    return evaluation["exit_code"]


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt as exc:
        print(f"tmux/terminal suite interrupted: {exc}", file=sys.stderr)
        sys.exit(130)
