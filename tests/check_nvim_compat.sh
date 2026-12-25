#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -P -- "$(dirname -- "$0")/.." && pwd -P)

usage() {
  cat <<'EOF'
Usage: tests/check_nvim_compat.sh [OPTIONS]

Run Devon Neovim compatibility, real-scenario, UI2, baseline benchmark, tmux,
and native :terminal checks, writing unified report.json and report.md.

Options:
  --nvim <path>                   Neovim executable (default: ${NVIM_BIN:-nvim})
  --profile <ci|stress>           Scenario scale tier (default: ${DEVON_PROFILE:-ci})
  --mode <strict|nightly>         Deprecation gate mode (default: ${DEVON_COMPAT_MODE:-strict})
  --scope <scope>                 Run scope: local_trial|local_delivery|ci_pr|ci_push|ci_nightly|ci_macos
                                  (default: ${DEVON_SCOPE:-local_trial})
  --report-dir <dir>              Directory for unified report.json and report.md
                                  (default: created via mktemp -d)
  --summary <path>                Append unified Markdown report to <path>
  --skip-existing                 Skip legacy tests/run.sh, test_ui2_driver.lua, and run_pty.py
  --skip-tmux                     Skip S4 tmux suite (records status "unavailable")
  --skip-terminal                 Skip S6 native :terminal suite (records status "unavailable")
  --network-isolated <true|false> Record network isolation flag (default: auto-detect)
  -h, --help                      Show this help message and exit
EOF
}

nvim_bin=${NVIM_BIN:-nvim}
profile=${DEVON_PROFILE:-ci}
mode=${DEVON_COMPAT_MODE:-strict}
scope=${DEVON_SCOPE:-local_trial}
report_dir=
summary_path=
skip_existing=0
skip_tmux=0
skip_terminal=0
network_isolated=

require_arg() {
  if [ "$#" -lt 2 ]; then
    printf 'check_nvim_compat: option %s requires a value\n' "$1" >&2
    exit 2
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --nvim)
      require_arg "$@"
      nvim_bin=$2
      shift 2
      ;;
    --profile)
      require_arg "$@"
      profile=$2
      shift 2
      ;;
    --mode)
      require_arg "$@"
      mode=$2
      shift 2
      ;;
    --scope)
      require_arg "$@"
      scope=$2
      shift 2
      ;;
    --report-dir)
      require_arg "$@"
      report_dir=$2
      shift 2
      ;;
    --summary)
      require_arg "$@"
      summary_path=$2
      shift 2
      ;;
    --skip-existing)
      skip_existing=1
      shift
      ;;
    --skip-tmux)
      skip_tmux=1
      shift
      ;;
    --skip-terminal)
      skip_terminal=1
      shift
      ;;
    --network-isolated)
      require_arg "$@"
      network_isolated=$2
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'check_nvim_compat: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "$profile" in
  ci|stress) ;;
  *)
    printf 'check_nvim_compat: invalid --profile %s (expected ci|stress)\n' "$profile" >&2
    exit 2
    ;;
esac

case "$mode" in
  strict|nightly) ;;
  *)
    printf 'check_nvim_compat: invalid --mode %s (expected strict|nightly)\n' "$mode" >&2
    exit 2
    ;;
esac

case "$scope" in
  local_trial|local_delivery|ci_pr|ci_push|ci_nightly|ci_macos) ;;
  *)
    printf 'check_nvim_compat: invalid --scope %s (expected local_trial|local_delivery|ci_pr|ci_push|ci_nightly|ci_macos)\n' "$scope" >&2
    exit 2
    ;;
esac

if [ -n "$network_isolated" ]; then
  case "$network_isolated" in
    true|false) ;;
    *)
      printf 'check_nvim_compat: invalid --network-isolated %s (expected true|false)\n' "$network_isolated" >&2
      exit 2
      ;;
  esac
elif [ -n "${DEVON_NETWORK_ISOLATED:-}" ]; then
  case "$DEVON_NETWORK_ISOLATED" in
    true|false)
      network_isolated=$DEVON_NETWORK_ISOLATED
      ;;
    *)
      network_isolated=false
      ;;
  esac
else
  # Auto-detect network isolation locally without initiating any network I/O.
  network_isolated=$(python3 - <<'PY'
import os
isolated = False
if os.path.exists("/proc/net/dev"):
    try:
        ifaces = []
        with open("/proc/net/dev", "r", encoding="utf-8") as handle:
            for line in handle.readlines()[2:]:
                if ":" in line:
                    ifaces.append(line.split(":", 1)[0].strip())
        if ifaces and all(name == "lo" for name in ifaces):
            isolated = True
    except OSError:
        isolated = False
print("true" if isolated else "false")
PY
)
fi

if ! nvim_path=$(command -v -- "$nvim_bin") || [ ! -f "$nvim_path" ] || [ ! -x "$nvim_path" ]; then
  printf 'devon.nvim: Neovim executable unavailable (%s)\n' "$nvim_bin" >&2
  exit 127
fi

if ! command -v python3 >/dev/null 2>&1; then
  printf 'devon.nvim: python3 executable unavailable\n' >&2
  exit 127
fi

if [ -z "$report_dir" ]; then
  report_dir=$(mktemp -d "${TMPDIR:-/tmp}/devon-compat.XXXXXX")
  printf 'Report directory: %s\n' "$report_dir"
else
  mkdir -p "$report_dir"
fi
report_dir=$(CDPATH= cd -P -- "$report_dir" && pwd -P)

parts_dir="$report_dir/parts"
logs_dir="$report_dir/logs"
steps_file="$parts_dir/steps.jsonl"
mkdir -p "$parts_dir" "$logs_dir"
: > "$steps_file"

child_pid=
cleanup() {
  trap '' HUP INT TERM
  if [ -n "$child_pid" ]; then
    kill -TERM "$child_pid" 2>/dev/null || :
    wait_attempt=0
    while [ "$wait_attempt" -lt 3 ] && kill -0 "$child_pid" 2>/dev/null; do
      sleep 0.1 2>/dev/null || break
      wait_attempt=$((wait_attempt + 1))
    done
    if kill -0 "$child_pid" 2>/dev/null; then
      kill -KILL "$child_pid" 2>/dev/null || :
    fi
    wait "$child_pid" 2>/dev/null || :
    child_pid=
  fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Capture environment metadata once.
nvim_version=$("$nvim_path" --version | head -n 1 || printf 'unknown')
nvim_runtime=$("$nvim_path" --headless -u NONE -i NONE --noplugin \
  -c 'lua io.stdout:write(vim.env.VIMRUNTIME or "")' -c 'qa!' 2>/dev/null || printf '')
git_sha=$(git -C "$repo_root" rev-parse HEAD 2>/dev/null || printf 'unknown')
os_name=$(uname -s 2>/dev/null || printf 'unknown')
arch_name=$(uname -m 2>/dev/null || printf 'unknown')
term_name=${TERM:-}
tmux_version=
if command -v tmux >/dev/null 2>&1; then
  tmux_version=$(tmux -V 2>/dev/null | head -n 1 || printf '')
fi

printf 'check_nvim_compat: nvim=%s profile=%s mode=%s scope=%s network_isolated=%s\n' \
  "$nvim_version" "$profile" "$mode" "$scope" "$network_isolated"
printf 'check_nvim_compat: sha=%s os=%s arch=%s tmux=%s\n' \
  "$git_sha" "$os_name" "$arch_name" "${tmux_version:-none}"

rtp_cmd='lua local p=vim.fn.escape(vim.env.DEVON_REPO_ROOT,[[\*?[{}`]]);p=vim.fn.escape(p,",");if p:sub(-1)=="\\" then p=p.."/" end;vim.o.runtimepath=vim.o.runtimepath=="" and p or (p..","..vim.o.runtimepath);vim.env.DEVON_REPO_ROOT=nil'

cd "$repo_root"

record_step() {
  # Args: kind id scenario layer command exit_code report_json log_file status_override reason
  python3 - "$steps_file" "$@" <<'PY'
import json
import sys

steps_path = sys.argv[1]
kind = sys.argv[2]
step_id = sys.argv[3]
scenario = sys.argv[4]
layer = sys.argv[5]
command = sys.argv[6]
exit_code = int(sys.argv[7])
report_json = sys.argv[8] or None
log_file = sys.argv[9] or None
status_override = sys.argv[10] or None
reason = sys.argv[11] or None

rec = {
    "kind": kind,
    "id": step_id,
    "scenario": scenario,
    "layer": layer,
    "command": command,
    "exit_code": exit_code,
    "report_json": report_json,
    "log_file": log_file,
    "status_override": status_override,
    "reason": reason,
}
with open(steps_path, "a", encoding="utf-8") as handle:
    handle.write(json.dumps(rec) + "\n")
PY
}

wait_child() {
  child_pid=$1
  last_rc=0
  wait "$child_pid" || last_rc=$?
  child_pid=
}

print_step_result() {
  label=$1
  rc=$2
  log_file=$3
  if [ "$rc" -eq 0 ]; then
    printf 'PASS %s\n' "$label"
  else
    printf 'FAIL %s (exit=%d, log=%s)\n' "$label" "$rc" "$log_file" >&2
  fi
}

# 1. Legacy suites (unless --skip-existing)
if [ "$skip_existing" -eq 0 ]; then
  log_file="$logs_dir/legacy_run_sh.log"
  cmd_str="NVIM_BIN=$nvim_path sh tests/run.sh"
  NVIM_BIN="$nvim_path" sh "$repo_root/tests/run.sh" >"$log_file" 2>&1 &
  wait_child "$!"
  print_step_result "legacy:tests/run.sh" "$last_rc" "$log_file"
  record_step "legacy" "legacy_run_sh" "legacy:tests/run.sh" "headless" "$cmd_str" "$last_rc" "" "$log_file" "" ""

  log_file="$logs_dir/legacy_ui2_plain.log"
  cmd_str="NVIM_BIN=$nvim_path $nvim_path --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua plain"
  NVIM_BIN="$nvim_path" "$nvim_path" --headless -u NONE -i NONE --noplugin \
    -l "$repo_root/tests/test_ui2_driver.lua" plain >"$log_file" 2>&1 &
  wait_child "$!"
  print_step_result "legacy:test_ui2_driver:plain" "$last_rc" "$log_file"
  record_step "legacy" "legacy_ui2_plain" "legacy:test_ui2_driver:plain" "attached_plain" "$cmd_str" "$last_rc" "" "$log_file" "" ""

  log_file="$logs_dir/legacy_ui2.log"
  cmd_str="NVIM_BIN=$nvim_path $nvim_path --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua"
  NVIM_BIN="$nvim_path" "$nvim_path" --headless -u NONE -i NONE --noplugin \
    -l "$repo_root/tests/test_ui2_driver.lua" >"$log_file" 2>&1 &
  wait_child "$!"
  print_step_result "legacy:test_ui2_driver:ui2" "$last_rc" "$log_file"
  record_step "legacy" "legacy_ui2" "legacy:test_ui2_driver:ui2" "attached_ui2" "$cmd_str" "$last_rc" "" "$log_file" "" ""

  log_file="$logs_dir/legacy_pty.log"
  cmd_str="python3 tests/run_pty.py --nvim $nvim_path"
  python3 "$repo_root/tests/run_pty.py" --nvim "$nvim_path" >"$log_file" 2>&1 &
  wait_child "$!"
  print_step_result "legacy:run_pty.py" "$last_rc" "$log_file"
  record_step "legacy" "legacy_pty" "legacy:run_pty.py" "pty" "$cmd_str" "$last_rc" "" "$log_file" "" ""
fi

# 2. New 005 suites (always continue on failure so unified report is complete)

# 2a. Real scenarios (S1-S3 + S5 offline)
part_json="$parts_dir/real_scenarios.json"
log_file="$logs_dir/real_scenarios.log"
cmd_str="DEVON_PROFILE=$profile DEVON_COMPAT_MODE=$mode DEVON_SCOPE=$scope NVIM_BIN=$nvim_path $nvim_path --headless -u NONE -i NONE --noplugin -l tests/test_real_scenarios.lua"
DEVON_PROFILE="$profile" \
DEVON_COMPAT_MODE="$mode" \
DEVON_SCOPE="$scope" \
DEVON_REPORT_JSON="$part_json" \
NVIM_BIN="$nvim_path" \
"$nvim_path" --headless -u NONE -i NONE --noplugin -l "$repo_root/tests/test_real_scenarios.lua" >"$log_file" 2>&1 &
wait_child "$!"
print_step_result "005:test_real_scenarios.lua" "$last_rc" "$log_file"
record_step "part" "real_scenarios" "S1-S3+S5_offline: test_real_scenarios.lua" "headless" "$cmd_str" "$last_rc" "$part_json" "$log_file" "" ""

# 2b. Attached UI2 compatibility (S5 attached plain + ui2)
part_json="$parts_dir/compat_ui2.json"
log_file="$logs_dir/compat_ui2.log"
cmd_str="DEVON_PROFILE=$profile DEVON_COMPAT_MODE=$mode DEVON_SCOPE=$scope NVIM_BIN=$nvim_path $nvim_path --headless -u NONE -i NONE --noplugin -n --cmd 'set rtp^=.' -l tests/test_compat_ui2.lua"
DEVON_REPO_ROOT="$repo_root" \
DEVON_PROFILE="$profile" \
DEVON_COMPAT_MODE="$mode" \
DEVON_SCOPE="$scope" \
DEVON_REPORT_JSON="$part_json" \
NVIM_BIN="$nvim_path" \
"$nvim_path" --headless -u NONE -i NONE --noplugin -n --cmd "$rtp_cmd" \
  -l "$repo_root/tests/test_compat_ui2.lua" >"$log_file" 2>&1 &
wait_child "$!"
print_step_result "005:test_compat_ui2.lua" "$last_rc" "$log_file"
record_step "part" "compat_ui2" "S5: test_compat_ui2.lua" "attached_ui2" "$cmd_str" "$last_rc" "$part_json" "$log_file" "" ""

# 2c. Baseline benchmark (5 core workloads)
part_json="$parts_dir/bench_baseline.json"
log_file="$logs_dir/bench_baseline.log"
cmd_str="DEVON_PROFILE=$profile DEVON_COMPAT_MODE=$mode DEVON_SCOPE=$scope NVIM_BIN=$nvim_path $nvim_path --headless -u NONE -i NONE --noplugin -l tests/bench_baseline.lua"
DEVON_PROFILE="$profile" \
DEVON_COMPAT_MODE="$mode" \
DEVON_SCOPE="$scope" \
DEVON_REPORT_JSON="$part_json" \
NVIM_BIN="$nvim_path" \
"$nvim_path" --headless -u NONE -i NONE --noplugin -l "$repo_root/tests/bench_baseline.lua" >"$log_file" 2>&1 &
wait_child "$!"
print_step_result "005:bench_baseline.lua" "$last_rc" "$log_file"
record_step "part" "bench_baseline" "bench_baseline" "headless" "$cmd_str" "$last_rc" "$part_json" "$log_file" "" ""

# 2d. S4 isolated tmux resize & byte accounting
if [ "$skip_tmux" -eq 1 ]; then
  printf 'SKIP S4 tmux (recorded as unavailable: --skip-tmux)\n'
  record_step "skipped" "tmux_s4" "S4: isolated tmux resize and byte accounting" "tmux" \
    "skipped via --skip-tmux" 0 "" "" "unavailable" "S4 tmux skipped via --skip-tmux"
else
  part_json="$parts_dir/tmux_s4.json"
  log_file="$logs_dir/tmux_s4.log"
  cmd_str="DEVON_SCOPE=$scope python3 tests/run_tmux_pty.py --nvim $nvim_path --case tmux --profile $profile --mode $mode --report-json $part_json"
  DEVON_SCOPE="$scope" \
  python3 "$repo_root/tests/run_tmux_pty.py" \
    --nvim "$nvim_path" \
    --case tmux \
    --profile "$profile" \
    --mode "$mode" \
    --report-json "$part_json" >"$log_file" 2>&1 &
  wait_child "$!"
  print_step_result "005:run_tmux_pty.py:tmux" "$last_rc" "$log_file"
  record_step "part" "tmux_s4" "S4: isolated tmux resize and byte accounting" "tmux" "$cmd_str" "$last_rc" "$part_json" "$log_file" "" ""
fi

# 2e. S6 native :terminal coexistence
if [ "$skip_terminal" -eq 1 ]; then
  printf 'SKIP S6 terminal (recorded as unavailable: --skip-terminal)\n'
  record_step "skipped" "terminal_s6" "S6: native :terminal coexistence" "pty" \
    "skipped via --skip-terminal" 0 "" "" "unavailable" "S6 terminal skipped via --skip-terminal"
else
  part_json="$parts_dir/terminal_s6.json"
  log_file="$logs_dir/terminal_s6.log"
  cmd_str="DEVON_SCOPE=$scope python3 tests/run_tmux_pty.py --nvim $nvim_path --case terminal --profile $profile --mode $mode --report-json $part_json"
  DEVON_SCOPE="$scope" \
  python3 "$repo_root/tests/run_tmux_pty.py" \
    --nvim "$nvim_path" \
    --case terminal \
    --profile "$profile" \
    --mode "$mode" \
    --report-json "$part_json" >"$log_file" 2>&1 &
  wait_child "$!"
  print_step_result "005:run_tmux_pty.py:terminal" "$last_rc" "$log_file"
  record_step "part" "terminal_s6" "S6: native :terminal coexistence" "pty" "$cmd_str" "$last_rc" "$part_json" "$log_file" "" ""
fi

# 3. Unified aggregation, Markdown rendering, summary append, and Q5 exit-code contract
report_json="$report_dir/report.json"
report_md="$report_dir/report.md"

DEVON_AGG_STEPS="$steps_file" \
DEVON_AGG_REPORT_JSON="$report_json" \
DEVON_AGG_REPORT_MD="$report_md" \
DEVON_AGG_SUMMARY="$summary_path" \
DEVON_AGG_PROFILE="$profile" \
DEVON_AGG_MODE="$mode" \
DEVON_AGG_SCOPE="$scope" \
DEVON_AGG_NVIM_VERSION="$nvim_version" \
DEVON_AGG_RUNTIME="$nvim_runtime" \
DEVON_AGG_SHA="$git_sha" \
DEVON_AGG_OS="$os_name" \
DEVON_AGG_ARCH="$arch_name" \
DEVON_AGG_TERM="$term_name" \
DEVON_AGG_NETWORK_ISOLATED="$network_isolated" \
DEVON_AGG_TMUX_VERSION="$tmux_version" \
python3 - <<'PY'
import json
import os
from pathlib import Path
import re
import sys


def as_list(val):
    if isinstance(val, list):
        return val
    return []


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


def read_log_tail(log_path, max_lines=20, max_chars=1200):
    if not log_path:
        return None
    path = Path(log_path)
    if not path.is_file():
        return None
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return None
    tail = " | ".join(line.strip() for line in lines[-max_lines:] if line.strip())
    if not tail:
        return None
    if len(tail) > max_chars:
        tail = "..." + tail[-max_chars:]
    return tail


steps_path = Path(os.environ["DEVON_AGG_STEPS"])
report_json_path = Path(os.environ["DEVON_AGG_REPORT_JSON"])
report_md_path = Path(os.environ["DEVON_AGG_REPORT_MD"])
summary_path_raw = os.environ.get("DEVON_AGG_SUMMARY", "")

profile_tier = os.environ["DEVON_AGG_PROFILE"]
mode = os.environ["DEVON_AGG_MODE"]
scope = os.environ["DEVON_AGG_SCOPE"]
net_isolated = os.environ["DEVON_AGG_NETWORK_ISOLATED"] == "true"
host_tmux_version = os.environ.get("DEVON_AGG_TMUX_VERSION") or None

base_env = {
    "nvim_version": os.environ.get("DEVON_AGG_NVIM_VERSION") or "unknown",
    "runtime": os.environ.get("DEVON_AGG_RUNTIME") or "",
    "sha": os.environ.get("DEVON_AGG_SHA") or "unknown",
    "os": os.environ.get("DEVON_AGG_OS") or "unknown",
    "arch": os.environ.get("DEVON_AGG_ARCH") or "unknown",
    "term": os.environ.get("DEVON_AGG_TERM") or "",
    "network_isolated": net_isolated,
    "tmux_version": host_tmux_version,
}

base_profile = {
    "tier": profile_tier,
    "scope": scope,
}

runs = []
metrics = []
findings = []

steps = []
for raw_line in steps_path.read_text(encoding="utf-8").splitlines():
    if raw_line.strip():
        steps.append(json.loads(raw_line))


def merge_env(raw_env):
    merged = dict(base_env)
    if isinstance(raw_env, dict):
        if raw_env.get("nvim_version") and merged["nvim_version"] == "unknown":
            merged["nvim_version"] = raw_env["nvim_version"]
        if not merged["runtime"] and raw_env.get("runtime"):
            merged["runtime"] = raw_env["runtime"]
        if merged["tmux_version"] is None and raw_env.get("tmux_version"):
            merged["tmux_version"] = raw_env["tmux_version"]
    return merged


for step in steps:
    kind = step["kind"]
    scenario = step["scenario"]
    layer = step["layer"]
    command = step["command"]
    rc = int(step["exit_code"])
    log_file = step.get("log_file")

    if kind == "skipped":
        runs.append(
            {
                "scenario": scenario,
                "layer": layer,
                "profile": dict(base_profile),
                "environment": dict(base_env),
                "status": step.get("status_override") or "unavailable",
                "assertions": {
                    "passed": 0,
                    "total": 1,
                    "command": command,
                    "exit_code": 0,
                    "failure_summary": step.get("reason") or "skipped",
                },
            }
        )
        continue

    if kind == "legacy":
        passed = 1 if rc == 0 else 0
        status = "pass" if rc == 0 else "fail"
        summary = None if rc == 0 else (read_log_tail(log_file) or f"exited with status {rc}")
        runs.append(
            {
                "scenario": scenario,
                "layer": layer,
                "profile": dict(base_profile),
                "environment": dict(base_env),
                "status": status,
                "assertions": {
                    "passed": passed,
                    "total": 1,
                    "command": command,
                    "exit_code": rc,
                    "failure_summary": summary,
                },
            }
        )
        if rc != 0:
            findings.append(
                {
                    "severity": "hard_failure",
                    "source": scenario,
                    "nvim_version": base_env["nvim_version"],
                    "in_support_range": is_in_support_range(base_env["nvim_version"]),
                    "disposition": "fix_required",
                    "message": summary,
                    "repro_command": command,
                }
            )
        continue

    # kind == "part"
    part_path = Path(step["report_json"]) if step.get("report_json") else None
    part_data = None
    parse_error = None
    if part_path and part_path.is_file():
        try:
            loaded = json.loads(part_path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                part_data = loaded
            else:
                parse_error = f"part report root is {type(loaded).__name__}, expected object"
        except (OSError, json.JSONDecodeError) as exc:
            parse_error = str(exc)
    else:
        parse_error = f"missing part report JSON ({part_path})"

    if part_data is None:
        detail = read_log_tail(log_file) or parse_error
        msg = f"{parse_error}" + (f"; {detail}" if detail and detail != parse_error else "")
        runs.append(
            {
                "scenario": scenario,
                "layer": layer,
                "profile": dict(base_profile),
                "environment": dict(base_env),
                "status": "fail",
                "assertions": {
                    "passed": 0,
                    "total": 1,
                    "command": command,
                    "exit_code": rc if rc != 0 else 1,
                    "failure_summary": msg,
                },
            }
        )
        findings.append(
            {
                "severity": "hard_failure",
                "source": scenario,
                "nvim_version": base_env["nvim_version"],
                "in_support_range": is_in_support_range(base_env["nvim_version"]),
                "disposition": "fix_required",
                "message": msg,
                "repro_command": command,
            }
        )
        continue

    part_env = merge_env(part_data.get("environment"))
    if not base_env["runtime"] and part_env["runtime"]:
        base_env["runtime"] = part_env["runtime"]
    if base_env["tmux_version"] is None and part_env["tmux_version"]:
        base_env["tmux_version"] = part_env["tmux_version"]

    part_runs = as_list(part_data.get("runs") or part_data.get("scenario_runs"))
    part_metrics = as_list(part_data.get("metrics") or part_data.get("metric_samples"))
    part_findings = as_list(part_data.get("findings") or part_data.get("compat_findings"))

    step_has_failure = False
    for r in part_runs:
        if not isinstance(r, dict):
            continue
        r_copy = dict(r)
        r_copy["profile"] = dict(base_profile)
        r_copy["environment"] = merge_env(r.get("environment"))
        if r_copy.get("status") == "fail":
            step_has_failure = True
        runs.append(r_copy)

    for m in part_metrics:
        if isinstance(m, dict):
            metrics.append(m)

    step_has_hard_or_strict_dep = False
    for f in part_findings:
        if not isinstance(f, dict):
            continue
        findings.append(f)
        if f.get("severity") == "hard_failure":
            step_has_hard_or_strict_dep = True
        elif f.get("severity") == "deprecation" and is_devon_finding(f) and mode == "strict":
            step_has_hard_or_strict_dep = True

    if rc != 0 and not step_has_failure and not step_has_hard_or_strict_dep:
        detail = read_log_tail(log_file) or f"step exited with status {rc}"
        runs.append(
            {
                "scenario": scenario,
                "layer": layer,
                "profile": dict(base_profile),
                "environment": dict(base_env),
                "status": "fail",
                "assertions": {
                    "passed": 0,
                    "total": 1,
                    "command": command,
                    "exit_code": rc,
                    "failure_summary": detail,
                },
            }
        )
        findings.append(
            {
                "severity": "hard_failure",
                "source": scenario,
                "nvim_version": base_env["nvim_version"],
                "in_support_range": is_in_support_range(base_env["nvim_version"]),
                "disposition": "fix_required",
                "message": detail,
                "repro_command": command,
            }
        )

# Ensure all ScenarioRuns carry the final merged host runtime / tmux_version when known.
for r in runs:
    env = r.get("environment")
    if isinstance(env, dict):
        if not env.get("runtime") and base_env["runtime"]:
            env["runtime"] = base_env["runtime"]
        if env.get("tmux_version") is None and base_env["tmux_version"] is not None:
            env["tmux_version"] = base_env["tmux_version"]

# Q5 Exit-Code Contract:
# 1. Any failed ScenarioRun (status == "fail") OR any hard_failure CompatFinding -> fail, exit 1.
# 2. Else if Devon-origin deprecation findings > 0:
#      strict  -> fail, exit 1
#      nightly -> advisory_warn, emit GHA ::warning lines, exit 0
# 3. Else -> pass, exit 0.
has_failed_run = any(r.get("status") == "fail" for r in runs)
has_hard_failure = any(f.get("severity") == "hard_failure" for f in findings)
devon_deprecations = [
    f for f in findings if f.get("severity") == "deprecation" and is_devon_finding(f)
]

warnings = []
if has_failed_run or has_hard_failure:
    overall_status = "fail"
    exit_code = 1
elif devon_deprecations:
    if mode == "strict":
        overall_status = "fail"
        exit_code = 1
    else:
        overall_status = "advisory_warn"
        exit_code = 0
        for f in devon_deprecations:
            msg = f.get("message") or f.get("disposition") or "deprecation detected"
            warnings.append(
                "::warning title=Devon Neovim nightly deprecation::"
                f"{sanitize_gha(f.get('source'))}: {sanitize_gha(msg)}"
            )
else:
    overall_status = "pass"
    exit_code = 0

report = {
    "title": "Devon Neovim Compatibility Report",
    "mode": mode,
    "status": overall_status,
    "exit_code": exit_code,
    "profile": dict(base_profile),
    "environment": dict(base_env),
    "evaluation": {
        "mode": mode,
        "status": overall_status,
        "exit_code": exit_code,
        "warnings": warnings,
    },
    "runs": runs,
    "metrics": metrics,
    "findings": findings,
    "warnings": warnings,
}

report_json_path.parent.mkdir(parents=True, exist_ok=True)
report_json_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

passed_count = sum(1 for r in runs if r.get("status") == "pass")
failed_count = sum(1 for r in runs if r.get("status") == "fail")
unavail_count = sum(1 for r in runs if r.get("status") == "unavailable")
warn_count = sum(1 for r in runs if r.get("status") == "advisory_warn")

md = [
    "# Devon Neovim Compatibility Report",
    "",
    f"- **Overall Status**: `{escape_md_cell(overall_status)}`",
    f"- **Mode**: `{escape_md_cell(mode)}`",
    f"- **Profile / Scope**: `{escape_md_cell(profile_tier)}` / `{escape_md_cell(scope)}`",
    f"- **Exit code**: `{exit_code}`",
    f"- **Runs**: {len(runs)} total ({passed_count} pass, {failed_count} fail, {warn_count} advisory_warn, {unavail_count} unavailable)",
    f"- **Metrics**: {len(metrics)} | **Findings**: {len(findings)} ({len(devon_deprecations)} Devon deprecation(s))",
    "",
    "## Environment",
    "",
    "| Field | Value |",
    "| --- | --- |",
    f"| `nvim_version` | {escape_md_cell(base_env.get('nvim_version'))} |",
    f"| `runtime` | {escape_md_cell(base_env.get('runtime'))} |",
    f"| `sha` | {escape_md_cell(base_env.get('sha'))} |",
    f"| `os` / `arch` | {escape_md_cell(base_env.get('os') + ' / ' + base_env.get('arch'))} |",
    f"| `term` | {escape_md_cell(base_env.get('term'))} |",
    f"| `network_isolated` | {escape_md_cell(base_env.get('network_isolated'))} |",
    f"| `tmux_version` | {escape_md_cell(base_env.get('tmux_version'))} |",
    "",
    "## ScenarioRuns",
    "",
]

if not runs:
    md.append("_None._")
else:
    md += [
        "| Scenario | Layer | Tier | Scope | Neovim | Status | Assertions | Exit | Summary |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for r in runs:
        a = r.get("assertions") or {}
        p = r.get("profile") or {}
        e = r.get("environment") or {}
        passed = a.get("passed", "-")
        total = a.get("total", "-")
        md.append(
            f"| {escape_md_cell(r.get('scenario'))} | {escape_md_cell(r.get('layer'))} | "
            f"{escape_md_cell(p.get('tier'))} | {escape_md_cell(p.get('scope'))} | "
            f"{escape_md_cell(e.get('nvim_version'))} | `{escape_md_cell(r.get('status'))}` | "
            f"{passed}/{total} | {escape_md_cell(a.get('exit_code'))} | "
            f"{escape_md_cell(a.get('failure_summary'))} |"
        )

md += ["", "## MetricSamples", ""]
if not metrics:
    md.append("_None._")
else:
    md += [
        "| Workload | buf_writes | elapsed_ms (median / n) | pty_bytes_active | pty_bytes_idle | Notes |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for m in metrics:
        el = m.get("elapsed_ms")
        if isinstance(el, dict):
            el_text = f"{float(el.get('median', 0.0)):.3f} ms ({el.get('iterations', 1)})"
        else:
            el_text = el
        md.append(
            f"| `{escape_md_cell(m.get('workload'))}` | {escape_md_cell(m.get('buf_writes'))} | "
            f"{escape_md_cell(el_text)} | {escape_md_cell(m.get('pty_bytes_active'))} | "
            f"{escape_md_cell(m.get('pty_bytes_idle'))} | {escape_md_cell(m.get('notes'))} |"
        )

md += ["", "## CompatFindings", ""]
if not findings:
    md.append("_None._")
else:
    md += [
        "| Severity | Source | Neovim | In Range | Disposition | Message |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for f in findings:
        md.append(
            f"| `{escape_md_cell(f.get('severity'))}` | {escape_md_cell(f.get('source'))} | "
            f"{escape_md_cell(f.get('nvim_version'))} | {escape_md_cell(f.get('in_support_range'))} | "
            f"`{escape_md_cell(f.get('disposition'))}` | {escape_md_cell(f.get('message'))} |"
        )

if warnings:
    md += ["", "## Warnings", ""]
    for w in warnings:
        md.append(f"- `{w.replace('`', '\\`')}`")

md_text = "\n".join(md).rstrip() + "\n"
report_md_path.parent.mkdir(parents=True, exist_ok=True)
report_md_path.write_text(md_text, encoding="utf-8")

if summary_path_raw:
    summary_file = Path(summary_path_raw)
    summary_file.parent.mkdir(parents=True, exist_ok=True)
    with summary_file.open("a", encoding="utf-8") as handle:
        handle.write(md_text)

for w in warnings:
    print(w, flush=True)

print(
    f"CHECK_NVIM_COMPAT status={overall_status} mode={mode} profile={profile_tier} "
    f"scope={scope} runs={len(runs)} pass={passed_count} fail={failed_count} "
    f"unavailable={unavail_count} metrics={len(metrics)} findings={len(findings)} "
    f"exit={exit_code}",
    flush=True,
)
print(f"report.json: {report_json_path}", flush=True)
print(f"report.md: {report_md_path}", flush=True)

sys.exit(exit_code)
PY
