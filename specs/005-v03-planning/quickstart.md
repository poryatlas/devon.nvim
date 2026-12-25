# 005 验收指南 · 原生真实场景、升级体检与双层 CI 分层验收

[需求规格](spec.md) · [场景契约](contracts/native-scenarios.md) · [数据模型](data-model.md) · [技术方案](plan.md) · [分阶段任务](tasks.md)

**当前状态**　本稿为重构后的规划与验收说明，**新增测试脚本与工作流尚未实现，以下新增命令均未执行**。后续实测结果必须严格按验证层、修订号和触发来源分开汇报，绝不混计或借用历史 `v0.2.0` 的通过记录。

<a name="prep"></a>

## 准备与隔离要求

1. 固定支持样本为官方 Linux x86_64 构建的 Neovim `0.12.0`、`0.12.7`、`0.13.0`（摘要与匹配 runtime 核对沿用 [003 准备步骤](../003-neovim-013-compatibility/quickstart.md#准备)）。前瞻升级体检可额外传入本地 `nightly` 或未来版本路径作为 `NVIM_BIN`。
2. 每次本地运行使用全新 `HOME`、XDG 各目录、临时目录与 `NVIM_LOG_FILE`，并在网络隔离（`unshare -rn`）下执行；外层超时 120 秒，记录实际 `"$NVIM_BIN" --version` 首行与当前提交 SHA：

```sh
set -eu
git rev-parse HEAD
git status --short --untracked-files=all
"$NVIM_BIN" --version | head -n 1
```

3. 所有临时报告和原始日志输出到仓库外的独立目录（例如 `mktemp -d`），不向 Git 写入日志、`.shada`、`Session.vim` 或临时产物。

<a name="layer-a"></a>

## A · 离线无头真实场景与 5 类性能基线（US1）

在三版固定 Neovim 上逐版运行原有 9 套无头单测，以及新增的原生真实场景与性能基线（拟议命令，待阶段二实现）：

| 检查项 | 拟议命令 | 硬通过标准 |
| --- | --- | --- |
| 原有 9 套无头契约 | `NVIM_BIN="$NVIM_BIN" sh tests/run.sh` | 9/9 通过（含六档七尺寸、16 色与 `ambiwidth=double`）。 |
| S1–S3 真实场景（`ci` 档） | `DEVON_PROFILE=ci NVIM_BIN="$NVIM_BIN" sh tests/run.sh tests/test_real_scenarios.lua` | 内置 `c`/`diff` Tree-sitter 解析器已启用且零破坏；迟到预览回写 0 次；深层树窄屏 40% 缩进收窄且 ID 稳定；Commit 表过滤与有界日志三上限全通。 |
| 5 类核心负载基线 | `DEVON_PROFILE=ci "$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l tests/bench_baseline.lua` | `noop_500` 与 `highlight_only` 严格 `buf_writes == 0`；`single_cell_edit` 不触碰无关行；产出结构化 JSON + Markdown 耗时样本。 |
| `stress` 高压基准档 | 同上，设 `DEVON_PROFILE=stress` | 8,000 行大代码、3,000 节点深树、8,000 条 commit 与 30,000 行日志全部通过，单列高压耗时报告（不作为 PR 必过耗时红线）。 |

<a name="layer-b"></a>

## B · 附着 UI（`plain` / `ui2`）与版本升级兼容探针（US3）

| 检查项 | 拟议命令 | 硬通过标准 |
| --- | --- | --- |
| 普通附着界面 | `NVIM_BIN="$NVIM_BIN" "$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua plain` | 输入、缩放、预览确认与原生进度对照全部通过。 |
| 附着 `ui2` + `cmdheight=0` | `NVIM_BIN="$NVIM_BIN" "$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua` | 命令行重叠、浮窗层级、粘贴、焦点与缩放全部通过（原文件保持零改动）。 |
| S5 独立附着探针与一键体检 | `NVIM_BIN="$NVIM_BIN" sh tests/check_nvim_compat.sh --profile ci --mode strict --report-dir "$REPORT_DIR"` | 串联 `tests/test_compat_ui2.lua` 与 S1–S6；固定三版上 Devon 自身触发 `vim.deprecate` **严格为 0**（违例非 0 退出）；`:checkhealth devon` 无错误；`winborder`、多窗 `diff`/`DiffUpdated` 与键位隔离通过。`--mode nightly` 下仅硬失败返回非 0，仅新增弃用输出 `::warning::` 与 `advisory_warn`（0 退出）。 |

<a name="layer-c"></a>

## C · 真实终端本地 PTY、离线 `tmux` 与 `:terminal` 共存（US2）

| 检查项 | 拟议命令 | 硬通过标准 |
| --- | --- | --- |
| 原有本地 PTY（39 项） | `python3 tests/run_pty.py --nvim "$NVIM_BIN"` | 原有 22/22、兼容 5/5、Level 2 12/12 全通，`mouse=""`、粘贴+`<CR>`、`yank()` 无隐式剪贴板查询。 |
| S4 离线 `tmux` 缩放与字节 | `python3 tests/run_tmux_pty.py --nvim "$NVIM_BIN" --case tmux` | 独立 `tmux -L` + `-f /dev/null`；`TERM=tmux-256color`、真彩/16 色、`ambiwidth=double`；4 步连续 `tmux resize-pane` 无残影；**空闲观测期输出严格为 0 字节**；记录操作期字节数。 |
| S6 原生 `:terminal` 共存 | `python3 tests/run_tmux_pty.py --nvim "$NVIM_BIN" --case terminal` | 测试驱动开启短命 `:terminal`（Devon 零子进程）；`t`/`nt` 模式共存、并排缩放与 `close_all()` 均不误关或污染用户终端缓冲；`preview` 100% 拒绝 `buftype = "terminal"`；`prompt`/`confirm` 从 `t` 或 `nt` 模式关闭后焦点稳定回到原 `:terminal` 窗口且停留在 `nt` 模式（不自动重入终端输入态），退出后无孤儿进程。 |

<a name="layer-d"></a>

## D · 实验性网格快照与模拟宿主夹具

| 检查项 | 命令 | 通过标准 |
| --- | --- | --- |
| 实验网格快照 | `NVIM_BIN="$NVIM_BIN" sh tests/run.sh tests/test_testing_grid_preview.lua` | 五组原画面、3×3 → 1×1 → 3×3 缩放、尺寸通知与资源恢复通过。 |
| 原样两代模拟宿主夹具 | `NVIM_BIN="$NVIM_BIN" sh tests/run.sh tests/test_matrix_host.lua` | Level 1 与 Level 2 夹具各自在独立、模拟宿主先、模拟客户端先 3/3 通过。 |

<a name="layer-e"></a>

## E · 双层 CI 验收（US4）

1. **必过 PR / Push CI（[.github/workflows/ci.yml](../../.github/workflows/ci.yml)）**：
   - `verify` 通过密钥扫描、禁入路径、`sh -n`（含 `tests/check_nvim_compat.sh`）、`python3 -m py_compile`（含 `tests/run_tmux_pty.py`）、Git hook 冒烟、Markdown 链接/锚点与 `stylua --check .`，保持轻量且不引入 `lua-language-server`。
   - `qualification` 在进入无网隔离 `run_offline` 前于 `ubuntu-latest` 核验/安装 `tmux`，在 `0.12.0`、`0.12.7`、`0.13.0` 离线隔离矩阵全绿，覆盖原有矩阵 + A/B/C 的 `ci` 确定性档，并在 `$GITHUB_STEP_SUMMARY` 输出耗时与终端字节趋势。
2. **独立定时 / 手动扩展 CI（`.github/workflows/compat-bench.yml`）**：
   - 手动执行一次 `workflow_dispatch`，分别核对三类独立作业产出报告：Linux `stress` 高压基准、Linux Neovim `nightly` 升级兼容哨兵（硬失败标红、仅新增弃用输出 `::warning::` 与 `advisory_warn` 且退出码 0）、`macos-latest` 跨平台校准（采用固定摘要官方 macOS 构建、如实记录平台环境无 Linux `unshare`，运行原生套件、`tests/test_real_scenarios.lua`、`tests/run_pty.py` 与 `tests/bench_baseline.lua`），且各作业均通过 `if: always()` 上传报告 artifact。
   - 确认该工作流未列入 PR 必过门禁，且其运行结果不会自动修改阶段 B 支持底线。

<a name="layer-f"></a>

## F · 显式单列项（本套件不替代的外部验证）

- **真实跨机 SSH 双向字节**：需在获准的两端主机环境中记录真实 SSH 客户端/服务端版本、终端、tmux、按键流程与上下行字节数，不能由本地 PTY 或本地 `tmux` 替代。
- **真实下游宿主与外部独立客户端**：`azalea.nvim` 锁升级与业务集成、`hoopa-ring.nvim` 及第二个独立外部客户端接入分别由各下游按自身场景验证，待取得实测证据后另表汇总，不混入本套件结果。

<a name="delivery"></a>

## 交付与静态检查判定

进入代码实施并准备合入时，必须同时满足：

1. 静态检查全通：`stylua --check .`、`sh -n`、`python3 -m py_compile`、全仓 Markdown 链接/锚点与 `git diff --check`。
2. 按 [003 资格契约](../003-neovim-013-compatibility/contracts/qualification.md#托管验证与修订匹配) 分别记录本地干净检出、PR 实际检出与合入后 `main` 推送的实际检出 SHA；修订变化必须重跑本地矩阵。
3. 本分支严格限定在测试、验证脚本、CI 与必要双语验证文档，不修改 `lua/devon/` 运行时代码，也不申请更改 API 等级或 Neovim 阶段 B 支持底线；若实测暴露 Devon 运行时缺陷，须保留最小复现并另开独立 `fix/` PR 修复。验收通过合入 `main` 后不创建新版本标签，正式发布维持 `v0.2.0`。
