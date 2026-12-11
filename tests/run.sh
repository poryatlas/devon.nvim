#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -P -- "$(dirname -- "$0")/.." && pwd -P)

nvim_bin=${NVIM_BIN:-nvim}
if ! nvim_path=$(command -v -- "$nvim_bin") || [ ! -f "$nvim_path" ] || [ ! -x "$nvim_path" ]; then
  printf 'devon.nvim: Neovim executable unavailable (%s)\n' "$nvim_bin" >&2
  exit 127
fi

if [ "$#" -eq 0 ]; then
  set -- \
    "$repo_root/tests/test_entrypoint_theme.lua" \
    "$repo_root/tests/test_render_buf_guard.lua" \
    "$repo_root/tests/test_win_chrome_actions_layout.lua" \
    "$repo_root/tests/test_testing_grid_preview.lua" \
    "$repo_root/tests/test_table_tree.lua" \
    "$repo_root/tests/test_log.lua" \
    "$repo_root/tests/test_prompt_confirm.lua" \
    "$repo_root/tests/test_status_health.lua" \
    "$repo_root/tests/test_matrix_host.lua"
fi

suite_pid=
cleanup() {
  trap '' HUP INT TERM
  if [ -n "$suite_pid" ]; then
    kill -TERM "$suite_pid" 2>/dev/null || :
    wait_attempt=0
    while [ "$wait_attempt" -lt 3 ] && kill -0 "$suite_pid" 2>/dev/null; do
      sleep 0.1 2>/dev/null || break
      wait_attempt=$((wait_attempt + 1))
    done
    if kill -0 "$suite_pid" 2>/dev/null; then
      kill -KILL "$suite_pid" 2>/dev/null || :
    fi
    wait "$suite_pid" 2>/dev/null || :
    suite_pid=
  fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

rtp_cmd='lua local p=vim.fn.escape(vim.env.DEVON_REPO_ROOT,[[\*?[{}`]]);p=vim.fn.escape(p,",");if p:sub(-1)=="\\" then p=p.."/" end;vim.o.runtimepath=vim.o.runtimepath=="" and p or (p..","..vim.o.runtimepath);vim.env.DEVON_REPO_ROOT=nil'

status=0
for suite in "$@"; do
  if [ ! -f "$suite" ]; then
    printf 'FAIL %s (suite file missing)\n' "$suite" >&2
    status=1
    continue
  fi

  # An explicit wait allows signal traps to run while Neovim is active.
  DEVON_REPO_ROOT="$repo_root" "$nvim_bin" --headless -u NONE -i NONE --noplugin \
    --cmd "$rtp_cmd" -l "$suite" <&3 3<&- &
  suite_pid=$!
  suite_status=0
  wait "$suite_pid" || suite_status=$?
  suite_pid=

  if [ "$suite_status" -eq 0 ]; then
    printf 'PASS %s\n' "$suite"
  else
    printf 'FAIL %s (Neovim exited with status %d)\n' "$suite" "$suite_status" >&2
    status=1
  fi
done 3<&0

exit "$status"
