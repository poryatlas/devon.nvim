# 005 调研 · 社区真实场景、原生能力与 CI 缺口

[需求规格](spec.md) · [场景契约](contracts/native-scenarios.md) · [技术方案](plan.md) · [验收指南](quickstart.md)

截至 2026-12-25，基于本地干净工作树、Devon 运行时源码、现有 CI 配置与社区 Neovim UI 实践整理。所有“已交付”严格限定于已发布提交；新增场景与双层 CI 尚处于规划待实施阶段。

<a name="baseline"></a>

## R1 · 仓库基线与现有测试覆盖盘点

当前独立工作树分支为 `feat/v0.3-planning`，`HEAD`、`origin/main` 与 `v0.2.0^{}` 均指向 `3d1275d330d5718a783f9310045f27bb910d1c2b`。

- **支持政策与预算**：[阶段 B](../../docs/ROADMAP.zh-CN.md#co-evolution) 已生效，要求 `Neovim >= 0.12.0`，支持 `0.12.x` 与 `0.13.x`，固定样本为 `0.12.0`、`0.12.7`、`0.13.0`（`0.12.6` 在范围内按需补测）。当前共有 **19 个核心模块**（上限 20）、**24 项稳定 + 2 项实验能力键**（API Level 2）、**21 个规范高亮令牌**（上限 24）。
- **v0.2.0 已覆盖的测试**（`3d1275d` 历史结果，005 未重跑）：
  - 9 套离线无头单元测试（[tests/run.sh](../../tests/run.sh)），覆盖 6 档分辨率与各模块 API 契约；
  - 附着 UI 专项驱动（[tests/test_ui2_driver.lua](../../tests/test_ui2_driver.lua)），覆盖 `plain` 与 `ui2` + `cmdheight = 0`；
  - 实验网格快照（[tests/test_testing_grid_preview.lua](../../tests/test_testing_grid_preview.lua)）；
  - 本地 PTY 单点交互 39 项（[tests/run_pty.py](../../tests/run_pty.py)：原有 22 + 兼容 5 + Level 2 12 项）；
  - 两代模拟宿主夹具（[tests/test_matrix_host.lua](../../tests/test_matrix_host.lua)）。
- **仍存在的独立 UI 库测试空白**：
  1. **缺少长链路、高压规模的真实工作流**：现有测试以小样本、单模块、短命用例为主，未覆盖大代码 Tree-sitter 预览、数千节点深层树、海量 commit 列表与突发流式日志。
  2. **缺少真实 `tmux` 分屏缩放与空闲字节门禁**：`run_pty.py` 已统计 PTY 输出字节，但未在真实 `tmux`（`TERM=tmux-256color` + `tmux resize-pane`）下验证残影、重排与空闲 0 字节。
  3. **缺少原生 `:terminal` 共存实测**：从未验证用户在旁边开着 `:terminal` 分屏或从 `t` 模式呼出 Devon 控件时的行为。
  4. **缺少面向未来 Neovim 升级的自动化体检**：没有 `vim.deprecate` 自动捕获、没有 Neovim `nightly` 提前预警工作流、没有可横向对比的 5 类性能耗时基线脚本，也没有 `macos-latest` 校准记录。

<a name="community"></a>

## R2 · 社区高频真实场景与纯原生复现依据

通过核查 Neovim 社区主流 UI 插件（`trouble.nvim`、`neo-tree.nvim`、`nvim-tree.lua`、`diffview.nvim`、`neogit`、`snacks.nvim`、`overseer.nvim`、`grug-far.nvim`、`nui.nvim`）及 Neovim `0.12` / `0.13` 升级反馈，提炼出 6 类最能检验独立 UI 内核质量与升级韧性的真实场景：

| 场景 | 社区高频痛点 | 纯原生零依赖复现方式 | 对应 Devon 核心能力 |
| --- | --- | --- | --- |
| **1 · 大代码 + 原生 Tree-sitter** | 快速切列表项时预览浮窗同步解析大文件导致卡顿、旧预览回写或破坏原缓冲折叠与语法。 | Neovim `0.12+` 官方运行时**自带内置 `c`、`diff`、`lua`、`markdown` 解析器**，零第三方插件即可用 `vim.treesitter.start()` 与 Tree-sitter 折叠压测千行至万行 C/Diff 文件。 | `preview.follow` 防抖与令牌取消、`role = "code"` 三元所有权、`<C-d>`/`<C-u>` 远程滚动 |
| **2 · 大规模深层级文件树** | 数千节点与 15–20 层深目录在窄屏下缩进挤占正文、并发懒展开乱序、高频状态刷新重建整树导致光标跳丢（如 `nui.nvim#421`）。 | 离线确定性生成 600–3,000 节点、16–20 层嵌套目录树，混入 CJK、超长路径与右对齐遥测列，在 `60×20` / `80×24` 窄屏下高频批量更新。 | `tree` 稳定 ID、`tree.columns`、`tree:update_node`、`tree.on_expand`、`batch()`、40% 缩进收窄 |
| **3 · 海量 Commit 表 + 高频流式日志** | 万条 `git log` 全量渲染/过滤阻塞主线程；海量 ANSI + `\r` 构建输出撑爆内存或撤销栈，打断用户回看历史。 | 拆为两条独立流：（a）1,000–8,000 条结构化 commit 表联动 `prompt` 实时过滤与内置 `diff` Tree-sitter 预览；（b）万行级带 ANSI/`\r`/半行的突发流式日志穿插 `pause()`/`resume()`。 | `table` 增量补丁、`prompt` 防粘贴竞态与文本锁外 `on_change`、`log` 三维有界裁剪与按窗阅读位置保护 |
| **4 · 真实 `tmux` 缩放与弱终端** | `tmux` 内频繁 `SIGWINCH` 导致浮窗残影、边框错乱、`TERM=tmux-256color` / 16 色异常、空闲重绘浪费 SSH 带宽。 | 使用本机或 CI 环境的 `tmux`（独立临时 socket `-L` + `-f /dev/null`），驱动原生 Neovim 在真彩、16 色与 `ambiwidth=double` 下连续 `tmux resize-pane`，统计操作期与空闲期字节数。 | `layout` 方向链与迟滞、`chrome` L0–L5 降级与 fit rescue、零空闲重绘 |
| **5 · 版本升级敏感区与弃用探针** | Neovim `0.12` → `0.13` → `0.14` 持续调整 `ui2`、`winborder`、extmark、`DiffUpdated`、默认键位及 API 弃用（如 `vim.deprecate` 提示）。 | 在运行期挂钩记录每次 `vim.deprecate` 调用，组合 `ui2` + `cmdheight=0`、全局 `winborder`、多窗 `diff`/`DiffUpdated` 与借用键位隔离检查，并运行 `:checkhealth devon`。 | 全局隔离、`win` 稳定性、`health` 诊断、`buffer` 局部自动命令兼容基线 |
| **6 · 原生 `:terminal` 共存与兼容** | 用户在编辑器里常驻原生 `:terminal` 分屏，呼出浮窗/输入框/确认框或执行缩放与清理时，容易出现焦点错乱、模式卡死或误触终端窗口。 | 测试夹具用原生 Neovim 启动短命 `:terminal`（Devon 自身绝不派生子进程），实测 `t`/`nt` 模式共存、并排缩放、`close_all()` 隔离与 `preview` 拒绝非法终端缓冲。 | `win` 焦点栈与关闭回退、`guard` 资源清理、`preview` 缓冲校验 |

<a name="terminal-audit"></a>

### 关于原生 `:terminal` 的源码核查发现

核查当前 `v0.2.0` 运行时源码，确认四处与原生 `:terminal` 相关的现状，均需在场景 6 中实测验证：

- [lua/devon/prompt.lua](../../lua/devon/prompt.lua) 与 [lua/devon/confirm.lua](../../lua/devon/confirm.lua) 在打开前仅记录 `origin.insert = fn.mode() == "i"`，未区分源自 `:terminal` 的 `t` 模式（Terminal-Insert），从 `t` 模式呼出并关闭后的模式与焦点落点尚未实测；已在 [spec.md 已确认决策](spec.md#decision) 中明确预期为回到原 `:terminal` 窗口并停留在 `nt` 模式。
- [lua/devon/win.lua](../../lua/devon/win.lua) 的 `split_close_fallback` 仅特别避让了 `previewwindow` 与 `buftype == "quickfix"`，相邻 `:terminal` 窗口在关闭回退、`E444` 守卫、缩放和 `close_all()` 下的表现尚无回归测试。
- [lua/devon/preview.lua](../../lua/devon/preview.lua) 在 `_prepare()` 中强制要求 `vim.bo[b].buftype == ""`，从而明确拒绝将 `:terminal` 缓冲误当作代码文件借用预览；该保护行为应在场景 6 中作为正向防错断言覆盖。
- 严格维持红线：Devon **不做**内置终端管理器，不在运行时调用 `termopen`/`jobstart` 或 `nvim_open_term`；场景 6 仅验证“用户已开原生 `:terminal` 时的良好共存与边界清晰”。

### T011 · S6 实测结论与真实运行时缺陷记录（2026-12-25）

在 Linux x86_64 网络隔离环境（`unshare -rn`）下，对 `NVIM v0.12.0`、`NVIM v0.12.7`、`NVIM v0.13.0` 执行 `python3 tests/run_tmux_pty.py --nvim "$NVIM_BIN" --case terminal` 实测结果如下：

- **已通过项（14/15，三版一致）**：
  - `6a`：`nt` 模式下相邻 `:terminal` 与 `popup`、`split`、`layout` + `toggle_zoom()`、`close_all()`、`prompt`、`confirm` 共存全部通过；
  - `6b` 焦点与 `nt` 回落契约：从 `t` 模式呼出 `prompt`（取消/提交）与 `confirm`（取消/确认）后，焦点 4/4 回到原 `:terminal` 窗口且模式为 `nt`（`nvim_get_mode().mode == "nt"`）、终端子进程存活；
  - `6c`：对 `buftype == "terminal"` 缓冲，`confirm({ preview = { bufnr = term_buf, ... } })` 与 `preview.follow` 100% 拒绝；
  - `6d` / `6e`：`:terminal` 作为唯一普通窗口时相邻 `devon.split` 关闭无 `E444`，退出后零孤儿进程，三版均 0 条 `vim.deprecate` 警告。
- **发现的真实运行时缺陷（`CompatFinding`）**：
  - `CompatFinding.severity`：`hard_failure`
  - `CompatFinding.source`：[lua/devon/prompt.lua](../../lua/devon/prompt.lua)（`Prompt.open` 末尾同步调用 `vim.cmd.startinsert({ bang = true })`）
  - `CompatFinding.nvim_version`：`NVIM v0.12.0`、`NVIM v0.12.7`、`NVIM v0.13.0`（均在阶段 B 固定支持样本范围内）
  - `CompatFinding.disposition`：`fix_required` — 当用户在原生 `:terminal` 的 `t`（Terminal-Insert）模式下呼出 `devon.prompt` 时，Neovim 退出 `t` 模式的收尾流程会覆盖同步 `vim.cmd.startinsert({ bang = true })`，导致 `prompt` 停留在 Normal 模式（`n`）而非 Insert 模式（`i`），键入 `"hello<CR>"` 被当作普通模式动作执行并提交 `" "`。按 [spec.md#decision](spec.md#decision)，本分支不修改 `lua/devon/` 也不放宽断言，须先另开独立 `fix/` PR 修复该缺陷并补最小回归用例后再合入 005。
  - 最小复现命令：`unshare -rn python3 tests/run_tmux_pty.py --nvim "$NVIM_BIN" --case terminal`（失败子项：`6b_t_prompt_submit`）
  - **独立修复结论**：已通过独立分支与 [PR #9](https://github.com/poryatlas/devon.nvim/pull/9)（合入 `main` 提交 `4c130724e124c6625f2e7e4cc104da0fb30c1200`）修复 `lua/devon/prompt.lua` 并补充 5 项 `Terminal` PTY 回归测试与 11 项附着 UI 测试；本分支快进同步至 `4c13072` 后，S6 在三版固定 Neovim 上由 `14/15 FAIL` 转为 `15/15 PASS`。

<a name="downstream"></a>

## R3 · 下游边界与候选池现状（为何本轮剥离下游联调）

- **职责清晰分离**：Devon.nvim 是独立、零依赖的 UI 内核。`azalea.nvim` 主线当前仍锁定 Devon `v0.1.0`，其是否升锁至 `v0.2.0`、如何适配自身状态栏/主题、以及其在 Neovim `0.13.0` 上的 `:checkhealth` 测试读取时序，均应由 Azalea 仓库按自身使用场景验证与决策。`Hoopa` 的 `hoopa-ring.nvim` 尚未确定编辑器 UI 方案，主线无 Lua 客户端实现。
- **候选池与工作台维持冻结**：按 [ROADMAP.zh-CN.md](../../docs/ROADMAP.zh-CN.md#v020-deliverables) 治理规则，`tabs`、多选/`ctx.ids`、`ctx.col_id`、`sticky_header`、`section = true`、`match`、控制台 `select` 及评审/审批工作台（`composer`、`decor`、`layout:set_root()`）必须由具名消费方提交公开议题并承诺接入后才进入评审。截至 2026-12-20 核查三仓库公开 Issues 尚无符合条件的接入承诺，本轮全部保留在候选区，不占用剩余的 1 个公共模块预算。
- **反馈回流机制**：若下游在其自身验证中发现可脱离下游复现的 Devon 契约缺陷，或提出带承诺的通用能力缺口，再回 Devon 单独开立回归修复或能力提案。

<a name="ci-gap"></a>

## R4 · 双层 CI 架构调研

核对当前 [.github/workflows/ci.yml](../../.github/workflows/ci.yml) 后，确定两层拆分原则：

| 维度 | 现有 `ci.yml`（PR / Push 必过） | 新增 `compat-bench.yml`（定时 + 手动） |
| --- | --- | --- |
| 触发时机 | `push` / `pull_request` 到 `main` / `master` | 每周 `schedule` + 随时 `workflow_dispatch` |
| 运行环境 | `ubuntu-latest`，固定 `0.12.0` / `0.12.7` / `0.13.0`（离线网络隔离） | `ubuntu-latest`（高压基准 + `nightly` 哨兵）+ `macos-latest`（跨平台与耗时校准） |
| 门禁性质 | **硬门禁**：全部确定性断言必过（行为正确、0 写入、空闲 0 字节、受支持版本 0 弃用警告），耗时与字节只写 Summary | **观察与预警**：记录高压基线、提前暴露上游 `nightly` 破坏或新弃用、积累 macOS 数据；**绝不阻塞正常 PR，绝不自动移动支持底线** |
| 本地与真实 SSH 边界 | 仅覆盖托管 CI 内可确定性执行的离线与本地 `tmux` 检查 | 真实跨机 SSH 双向字节需获准的两端环境，仍在发布验收中单列，不以本工作流替代 |
