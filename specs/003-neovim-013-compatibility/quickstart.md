# 规格 003 验收指南

[实施计划](plan.md) · [资格契约](contracts/qualification.md) · [基点结果](research.md)

## 准备

在仓库根目录操作。自动矩阵适用于 Linux x86_64，需 Git、POSIX shell、Python 3 标准库、可用的本地伪终端、`timeout` 和允许 `unshare -rn` 的环境。开发静态检查使用仓库固定的 StyLua 2.1.0。发行包下载与测试分开，运行时无需联网。

在开发检出读取本指南、更新任务勾选。对照基点、试跑、候选和最终交付分别用独立的干净检出，按[进度记录规则](contracts/qualification.md#验收检出与进度记录)操作。在受验检出的根目录中运行以下步骤。先从 T001、候选记录或相应的合入事件取得预期的完整提交号，导出为 `DEVON_EXPECTED_SHA`。不要用受验目录当前的 `HEAD` 反填期望值。基点没有本指南，仍从开发侧读取步骤。不要将任务勾选写入受验检出。

按[工作流](../../.github/workflows/ci.yml)与[补充版本摘要](research.md)核对官方归档。把 `DEVON_NVIM_ROOT` 指向本机已解压发行包的绝对父目录，结构为 `nvim-版本/bin/nvim`，每版保留匹配的运行时目录。设置 `DEVON_PHASE=A` 运行五版过渡，A 验收通过且 B 基点包含已生效的治理修订后，用 `DEVON_PHASE=B` 运行三版。设置 B 只选择样本，不会修改产品底线。

```sh
(
set -eu
: "${DEVON_EXPECTED_SHA:?请指定受验的完整提交号}"
git branch --show-current
actual=$(git rev-parse HEAD)
test "$actual" = "$DEVON_EXPECTED_SHA"
changes=$(git status --short --untracked-files=all)
test -z "$changes"
git diff --check
git diff --cached --check
empty_tree=$(git hash-object -t tree --stdin </dev/null)
git diff-tree --no-color --check -r "$empty_tree" HEAD
for file in .githooks/commit-msg .githooks/pre-commit .githooks/pre-push; do
  sh -n "$file" || exit 1
  test -x "$file"
done
sh -n tests/run.sh
list=$(mktemp)
trap 'rm -f "$list"' EXIT
git ls-files -z -- '*.lua' > "$list"
test -s "$list"
xargs -0 stylua --check --config-path stylua.toml < "$list"
git diff --exit-code 78bba658f044a5e92e723da65f62178da1071ff2 -- tests/fixture_level1_console.lua
actual=$(git rev-parse HEAD)
changes=$(git status --short --untracked-files=all)
test "$actual" = "$DEVON_EXPECTED_SHA"
test -z "$changes"
)
```

任何静态检查失败均须处理。按仓库工作流检查全部 Markdown 的相对链接和锚点、UTF-8、末尾换行和英中一致性。若网络隔离不可用，按仓库已有的受控 CI 环境运行或记录不可用原因，不得把普通联网运行标为离线通过。

## 运行本地矩阵

先将父目录写入环境，如 `export DEVON_NVIM_ROOT="$HOME/opt/neovim-releases"`。下面的命令在子 shell 中运行，默认阶段 A。每项单独输出，失败后继续收集其他行，最后汇总退出码。隔离检查本身失败时立即停止。

```sh
(
set -eu
: "${DEVON_NVIM_ROOT:?请指定解压后的各版发行包的父目录}"
: "${DEVON_EXPECTED_SHA:?请指定受验的完整提交号}"
phase=${DEVON_PHASE:-A}
case "$phase" in
  A) versions="0.11.0 0.12.0 0.12.6 0.12.7 0.13.0" ;;
  B) versions="0.12.0 0.12.7 0.13.0" ;;
  *) exit 2 ;;
esac
repo=$(git rev-parse --show-toplevel)
cd "$repo"
out=$(mktemp -d)
printf '结果目录 %s\n' "$out"
printf '%s\n' "$phase" > "$out/phase"
printf '%s\n' "$DEVON_EXPECTED_SHA" > "$out/expected"
git rev-parse HEAD > "$out/revision"
git status --short --untracked-files=all > "$out/changes"
if [ "$(cat "$out/revision")" != "$DEVON_EXPECTED_SHA" ] || [ -s "$out/changes" ]; then
  printf '%s\n' '受验提交不符或工作树不干净，停止本轮验收。' >&2
  exit 1
fi
uname -sm > "$out/platform"
unshare -rn -- true
failed=0
devon_run_check() {
  name=$1
  shift
  dir="$out/$version/$name"
  mkdir -p "$dir/home" "$dir/tmp" "$dir/run" "$dir/config" "$dir/data" "$dir/state" "$dir/cache"
  chmod 700 "$dir/run"
  code=0
  timeout -k 5 120 unshare -rn -- env -i PATH="$PATH" LANG=C.UTF-8 \
    HOME="$dir/home" TMPDIR="$dir/tmp" XDG_RUNTIME_DIR="$dir/run" \
    XDG_CONFIG_HOME="$dir/config" XDG_DATA_HOME="$dir/data" \
    XDG_STATE_HOME="$dir/state" XDG_CACHE_HOME="$dir/cache" \
    NVIM_BIN="$bin" NVIM_LOG_FILE="$dir/nvim.log" "$@" > "$dir/result" 2>&1 || code=$?
  printf '%s\t%s\t%s\n' "$version" "$name" "$code" | tee -a "$out/results.tsv"
  if [ "$code" -ne 0 ]; then failed=1; fi
}
for version in $versions; do
  bin="$DEVON_NVIM_ROOT/nvim-$version/bin/nvim"
  if [ ! -x "$bin" ] || [ "$("$bin" --version | sed -n '1p')" != "NVIM v$version" ]; then
    printf '%s\tversion\tunavailable\n' "$version" | tee -a "$out/results.tsv"
    failed=1
    continue
  fi
  devon_run_check headless sh "$repo/tests/run.sh"
  devon_run_check grid sh "$repo/tests/run.sh" "$repo/tests/test_testing_grid_preview.lua"
  devon_run_check host sh "$repo/tests/run.sh" "$repo/tests/test_matrix_host.lua"
  case "$version" in
    0.12.*|0.13.*)
      devon_run_check ui2 "$bin" --headless -u NONE -i NONE --noplugin -l "$repo/tests/test_ui2_driver.lua"
      ;;
  esac
  devon_run_check pty python3 "$repo/tests/run_pty.py" --nvim "$bin"
done
git rev-parse HEAD > "$out/revision.after"
git status --short --untracked-files=all > "$out/changes.after"
if [ "$(cat "$out/revision.after")" != "$DEVON_EXPECTED_SHA" ] ||
   [ -s "$out/changes" ] || [ -s "$out/changes.after" ]; then
  printf '%s\n' '修订有变化或工作树有差异，本次结果仅供排查。' >&2
  failed=1
fi
test "$failed" -eq 0
)
```

输出目录中的 `phase`、`expected`、`revision`、`changes`、两个 `.after` 文件、`platform`、`results.tsv` 和每个 `版本/检查/result` 用于区分基线和交付结果。每行记录版本、检查名和退出码。0 表示该命令成功，非零或 `unavailable` 必须追查。保留命令、工具版本、时间和环境，开始前提交不符或检出不干净时不会产生矩阵结果。运行中提交改变或结束时工作树有差异，即使各行成功也判失败。请勿把临时目录或原始日志加入仓库。

| 检查 | 修复后预期 | 失败定位 |
| --- | --- | --- |
| `headless` | 每版 9/9，含新增场景和六档尺寸 | 查看失败套件及场景名，测试驱动输出的首个编辑器错误与断言分开记录。 |
| `grid` | 原五组画面、新增极窄网格往返、尺寸助手和清理全部通过 | 分开检查网格内容、原生等待句柄与尺寸通知。 |
| `host` | 独立、宿主优先、客户端优先全部通过 | 基点驱动在首次失败时停止，须分模式复核。阶段 A 驱动逐项运行并汇总失败，未到达的模式不能记为通过。 |
| `ui2` | A 为 4/4，B 为 3/3 | 实际附着界面，确认命令行覆盖、缩放、粘贴和焦点恢复。 |
| `pty` | 各版本保留原有 22/22，新增项另报 | 区分等待超时、按键语义、非预期剪贴板查询和文字损坏。 |

阶段 A 正常产生 24 行，B 产生 15 行。`grid` 与 `host` 是默认九套中的两个套件单独复核，不能重复计入 9/9。T004 原版 0.13.0 预期导致脚本非零退出。保留失败并核对所有行才算完成基点采集。T072 是独立试跑，验收修复版时不能将这些失败标为已知例外。新用例必须先确认已收录，再检查通过数。

### 核对托管修订

按[托管验证与修订匹配](contracts/qualification.md#托管验证与修订匹配)分别保留 A 和 B 的合并请求与 `main` 推送运行。记录事件、目标基点、来源分支头、运行链接与实际检出提交。推送事件记推送前后提交。把本次 `expected`、`revision` 和 `revision.after` 与对应阶段合入后的提交、托管推送任务的 `git rev-parse HEAD` 逐一对照，`changes` 与 `changes.after` 均应为空。若合入时提交号变化，在新提交上重跑静态检查、矩阵和手工对照。手工对照前后同样核对期望提交和完整工作树状态。不能以主题分支推送、过时的合并请求检查或另一阶段的结果代替。

在 A、B 之间核对治理修订已合入 `main` 且满足生效条款。在 B 主题分支开始工作前，将 `GOVERNANCE_SHA` 设为生效的合入提交，运行 `git merge-base --is-ancestor "$GOVERNANCE_SHA" HEAD`。退出码非零或正式条款仍有冲突时，停止 B，维持 A。

按[交付记录与支持生效](contracts/qualification.md#交付记录与支持生效)核对 A 和 B 各自的通过记录。模拟 B 的合入检查失败、提交号不符及结论尚未发布，确认三种情形都能定位 A 的已验收完整提交号。对照结论发布后才启用 B 的正式支持。后续任务勾选仅在开发侧完成。

## 在干净会话复核关键交互

从仓库根目录启动同一版本的真实终端界面。每组独立启动，使用临时空缓冲区，结束时退出该独立进程。先用 0.13.0，再按适用性覆盖其余版本。交互对照不能替代自动矩阵。

```sh
bin="$DEVON_NVIM_ROOT/nvim-0.13.0/bin/nvim"
home=$(mktemp -d)
unshare -rn -- env -i HOME="$home" PATH="$PATH" LANG=C.UTF-8 TERM="$TERM" \
  NVIM_LOG_FILE="$home/nvim.log" "$bin" -u NONE -i NONE --noplugin -n \
  --cmd 'set rtp^=.' -c 'lua ui = require("devon")'
```

### 1. 关闭期间取消

在普通模式逐行执行。按 `l` 再按回车，随后执行 `:lua print(vim.inspect(result))`。应得到 `{ false }`。在新会话中省略第三行重试，应得到 `{ true }`。再按[确认契约](contracts/interaction.md)用 T011 覆盖成员查询撤销令牌、令牌查询删除重建外部目标、查询异常和连续抛错。首个结果分发后或退订时才撤销的请求保持原结果。

```vim
:lua token, result = ui.guard.token(), {}
:lua dialog = ui.confirm({title="Review", cancel_on=token}, function(ok) table.insert(result, ok) end)
:lua vim.api.nvim_create_autocmd("WinClosed", {once=true, pattern=tostring(vim.api.nvim_get_current_win()), callback=function() token:cancel() end})
```

### 2. 同文件按键

先在临时空缓冲区准备唯一匹配目标。挂载前先做一次下方的搜索对照，再打开布局。

```vim
:lua vim.api.nvim_buf_set_lines(0, 0, -1, false, {"first", "a x b", "last"})
```

每次都从普通模式按 `G0` 回到最后一行首列，再分别输入以下序列。`<CR>` 表示回车。可视测试完成后按 `<Esc>` 返回普通模式。

| 输入 | 无用户映射时的对照 |
| --- | --- |
| `?x<CR>` | 落在第二行的 `x` 上。 |
| `v?x<CR>` | 选区一端在最后一行首列，另一端在 `x` 上。 |
| `y?x<CR>` | 用 `:echo string(getreg('0'))` 记录反向复制内容，挂载前后均应为 `x b`。 |

在原普通窗口执行以下命令，分别在借用窗格及同文件的普通窗口重复三组对照。

```vim
:lua ordinary = vim.api.nvim_get_current_win()
:lua layout = ui.layout.new({mode="split", panes={{name="code",role="code",bufnr=vim.api.nvim_get_current_buf()}}})
:lua assert(layout:open() and layout:focus("code"))
```

在无用户重映射和相关显式动作的会话输入 `qa` 后应开始录制，再按 `q` 停止。0.13 上用 `:setlocal follow?` 比较输入 `q=` 前后。回到普通窗口用 `:lua vim.api.nvim_set_current_win(ordinary)` 重复检查。两窗都不应意外关闭布局、进入插入或等待模式。再按[交互对照](contracts/interaction.md)分别重开会话。显式 `close_keys = { "q" }` 时只在命中窗格按 `q` 关闭一次，普通窗口仍按原有输入验收。挂载换绑和重定向各测默认与显式 `q`。另测旧映射、禁用和乱序解绑。按 T019 验证以 `?` 开头的 Devon 多键配置失败，`g?` 及原有用户映射仍按各自配置生效。

### 3. 可用空间和后台浮窗

将实际界面设为 80×22，逐行观察双窗格、单窗格、双窗格。中途不要再拖动窗口。

```vim
:set laststatus=0 showtabline=0 cmdheight=1
:lua layout = ui.layout.new({mode="float",hysteresis=0,panes={{name="a"},{name="b"}}})
:lua assert(layout:open())
:set cmdheight=4
:set cmdheight=1
```

按[实验尺寸助手](contracts/windows.md#实验尺寸助手)另测命令行高度由 4 自动夹紧到 1 的环境。未写入、观察到再写 1、屏蔽事件再写 1 的恢复值依次为 4、1、4。另在能容纳不同值的环境验证屏蔽事件但实测改变的情况。按[反例](contracts/qualification.md#避免错误通过)分别核对无回调的泄漏、重复注册或刷新、空闲重启和迟到投递。

另开 80×24 会话执行下列操作。最后两个值都应为 23，原页窗口身份保持不变。另按[窗口对照](contracts/windows.md)检查三窗相邻边界、临时覆盖、不同回差和差异刷新。

```vim
:set laststatus=0 showtabline=0 cmdheight=1
:lua popup = ui.popup({border="none",height=200,width=40,enter=false})
:lua id = assert(popup:open())
:tabnew
:set cmdheight=6
:lua popup:update({title="updated"})
:tabprevious
:lua print(vim.api.nvim_win_get_config(id).height, vim.api.nvim_win_get_height(id))
```

另按[极窄网格往返](contracts/windows.md#极窄网格往返)记录三次实际画面的单格正文和周围八格，保留恢复前后对照。与几何预检及原有五组画面分列。

### 4. 诊断与宿主

在干净会话运行 `:checkhealth devon`，等待完整报告，再返回原页，调整 `:set ambiwidth=double` 并重跑。对照[宿主契约](contracts/host.md)分开核对实际版本的运行底线、目标线、矩阵归属与外部交付记录，按表另测预发布、开发版和未知构建的受控输入。核对版本边界、实际图标诊断及进度设置。T050 的 2 秒上限只用于集成读取，确认本次重写并核对配置项后的警告变化。帮助索引只在临时副本生成，检查现有 11 个帮助标签均能准确跳转。

使用非空 `HOME`，对照 `~/repo $HOME 50%` 在原生标题和实际求值窗栏中的完整文字与窄宽度裁剪。再用相同键与文本分别发布缺省百分比、0 和运行中 100%，核对快照及接收方的值、完成标志与 `updated_at`，用发布前后单调时钟毫秒值限定范围，允许同毫秒并列。另测含字面百分号的状态栏文字、计数与裁剪。关闭窗格、解除订阅和按客户端清理均应保留进度。

按同一契约复核两个客户端的选择性会话清理，并单独记录受控会话载入结果。真实 SSH、传输字节、生产宿主、外部客户端和托管 CI 需要各自的环境与证据，不能根据此处的命令推断通过。
