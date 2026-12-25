# 005 技术方案 · 原生真实场景套件与双层 CI 架构

**已澄清对齐，待批准实施** 2026-12-25 · `feat/v0.3-planning` · [需求规格](spec.md) · [调研](research.md) · [场景契约](contracts/native-scenarios.md) · [数据模型](data-model.md) · [任务](tasks.md) · [验收指南](quickstart.md)

<a name="slice"></a>

## 1. 建议推进路线与首个独立切片

整个 005 计划围绕**纯原生 Neovim** 分阶段推进，**不改动公共 API，不引入第三方插件依赖，也不依赖下游仓库**：

| 阶段 | 启动条件 | 核心交付与停止点 |
| --- | --- | --- |
| **0 · 本轮规划** | 已核对 `v0.2.0` (`3d1275d`) 基线与社区痛点 | 交付重构后的 005 规划评审稿，不改运行时、测试、CI 或双语正文。 |
| **1 · US1 首个独立切片（推荐优先）** | 评审通过本方案 | 交付确定性场景生成器 + **S1 大代码 Tree-sitter、S2 深层大树、S3 海量 Commit 表与流式日志** + **5 类性能基线脚本**。可在三版 Neovim 离线独立跑通验收。 |
| **2 · US2 真实终端与 `:terminal` 共存** | 阶段 1 基础设施就绪 | 交付 **S4 离线 `tmux` 缩放与空闲 0 字节驱动** 与 **S6 原生 `:terminal` 共存测试**（含 `prompt`/`confirm` 关闭回落 `nt` 模式硬断言）。若实测暴露 `lua/devon/` 缺陷，保留最小复现并另开独立 `fix/` PR，不在本分支修改运行时。 |
| **3 · US3 版本升级兼容探针** | 阶段 1–2 就绪 | 交付 **S5 升级敏感区与 `vim.deprecate` 拦截探针**（含独立附着 `ui2` 探针）及任意 `NVIM_BIN` 一键体检入口，按固定三版与 `nightly` 区分退出码并输出 JSON + Markdown 报告。 |
| **4 · US4 双层 CI 增强与收口** | 本地三版干净矩阵全绿 | 增强 [.github/workflows/ci.yml](../../.github/workflows/ci.yml)（`verify` 保持轻量不引入 `lua-language-server`；`qualification` 先准备 `tmux` 再进无网隔离跑 `ci` 档、离线 `tmux`、弃用 0 警告与 Summary），新增 `.github/workflows/compat-bench.yml`（定时/手动 Linux `stress` 高压档、Linux `nightly` 哨兵硬失败标红/仅新增弃用 `::warning::` 0 退出、`macos-latest` 使用官方 macOS 构建运行原生套件/PTY/5 类校准并如实记录无 Linux `unshare`，始终上传 artifact）。合入 `main` 不创建新版本标签。 |

<a name="layout"></a>

## 2. 目标文件布局（全部落在 `tests/` 与 `.github/workflows/`）

以下为**批准实施后的拟议文件落点**，不触碰 `lua/devon/` 模块数量，也不新增顶层 `plugin/`：

```text
tests/
├── helpers/
│   ├── scenario_gen.lua         # 离线确定性样本生成（大 C/Diff 文件、深层大树、Commit 列表、ANSI 流日志，支持 ci/stress 档）
│   └── compat_probe.lua         # vim.deprecate 拦截探针、写入计数器、JSON/Markdown 体检报告输出器
├── test_real_scenarios.lua      # S1（大代码+内置 Tree-sitter）、S2（深层大树）、S3（海量 Commit+流式日志）与 S5 离线升级探针
├── test_compat_ui2.lua          # S5 独立附着 plain/ui2 + cmdheight=0 与 vim.deprecate 探针（不修改原 test_ui2_driver.lua）
├── bench_baseline.lua           # 面向 v1.0.0 的 5 类核心负载基线（写入次数硬断言 + 中位数耗时采样）
├── run_tmux_pty.py              # Python 标准库驱动：S4 离线独立 tmux 缩放与空闲 0 字节统计 + S6 原生 :terminal 共存与 nt 回落断言
└── check_nvim_compat.sh         # 面向未来 Neovim 升级的一键体检入口（支持固定样本与 nightly 模式退出码区分）
.github/workflows/
├── ci.yml                       # 现有 PR/Push 必过门禁：verify 保持轻量（不接 LuaLS），qualification 挂入 ci 档真实场景、离线 tmux、0 弃用警告与 Job Summary
└── compat-bench.yml             # 新增定时/手动工作流：Linux stress 高压基准、Neovim nightly 哨兵、macos-latest 校准，始终上传报告 artifact
```

- **为何复用现有工具栈**：沿用 Neovim 原生 Lua 与 Python 3 标准库（和 [tests/run_pty.py](../../tests/run_pty.py) 保持一致），离线 `tmux` 直接调用系统 `tmux -L <unique-socket> -f /dev/null`，零新增第三方测试框架依赖。
- **与现有测试关系**：保留全部 9 套原有无头测试、[tests/test_ui2_driver.lua](../../tests/test_ui2_driver.lua)、[tests/run_pty.py](../../tests/run_pty.py)（39 项）与两代原样夹具零改动；新增套件单独分层统计，不混入原有历史计数。

<a name="options"></a>

## 3. 版本、API 与兼容修复取舍

| 方案 | 适用情形 | 处置原则 |
| --- | --- | --- |
| **保持 API Level 2，仅合入 `main`（当前已定案）** | 本分支严格仅交付测试、升级体检与双层 CI，不修改 `lua/devon/` | 零新增公共模块、能力键或高亮令牌；验收通过后直接合入 `main` 且不创建新版本标签，正式发布维持 `v0.2.0`。 |
| **独立分支兼容修复（另开 `fix/` PR）** | S1–S6 实测在固定支持样本暴露出 `lua/devon/` 真实缺陷 | 保留最小复现并另开独立 `fix/` 分支与 PR 修复，合入后再推进本分支；**不在 005 分支混改运行时，也不因修 bug 升 API 等级**。 |
| **未来新能力提案（`v0.3.0` / Level 3）** | 有具名下游提出公开议题并承诺接入，且现有 API 确实无法组合 | 另行立项并核对 `<= 20` 公共模块预算、精确能力键与回退策略，不在本轮预支。 |

### 现有模块与预算核对（零消耗）

按 [DESIGN.zh-CN.md](../../docs/DESIGN.zh-CN.md#module-layout) 与 [lua/devon/](../../lua/devon) 逐文件核对：

| 架构层 | 现有核心模块（省略 `.lua`） | 数量 |
| --- | --- | --- |
| 0 | `theme`、`style`、`text`、`render`、`buf`、`guard` | 6 |
| 1 | `win`、`layout`、`chrome`、`actions`、`preview` | 5 |
| 2 | `table`、`tree`、`log`、`prompt`、`confirm` | 5 |
| 3 | `init`、`status`、`health` | 3 |

共 21 个 Lua 文件：19 个核心模块 + `types.lua`（纯类型）+ `testing.lua`（实验性）。`popup`、`split`、`help`、`kv` 由入口门面导出。对照 `v1.0.0` 硬预算（核心公共模块 `<= 20`、规范高亮令牌 `21 / <= 24`、稳定能力键 `24` + 实验 `2`），**本方案占用为 0**。

<a name="constitution"></a>

## 4. 宪法六项原则与平台合规复核

对照 [宪法 2.0.0](../../.specify/memory/constitution.md) 与 [AGENTS.md](../../AGENTS.md) 逐项核查，本方案不申请任何治理例外：

| 原则 | 合规约束与核验方式 |
| --- | --- |
| **I · 零依赖原生内核与预算** | 运行时零第三方依赖、无顶层 `plugin/`、不新增核心模块或高亮令牌；所有场景使用 Neovim 官方自带 `c`/`diff` Tree-sitter 解析器；缓冲区局部自动命令维持 `buffer`（绝不混用 `pattern`）。 |
| **II · 全局与终端隔离** | 严守只读 `vim.o.winborder`、不改 `mouse`/`clipboard`、不劫持 `vim.ui.*`/`vim.notify`、不绑定 `<leader>` 或遮挡 `?`；Devon 运行时保持零网络、零轮询、零子进程（S6 中的 `:terminal` 仅由测试驱动创建以模拟用户环境）。 |
| **III · 真实文本渲染与三元所有权** | S1 验证 `role = "code"` 借用大代码缓冲零污染（含 Tree-sitter、折叠、extmark 与撤销）；S2/S3 验证无变更 0 写入、单行不碰无关行与稳定 ID 视口恢复。 |
| **IV · 多分辨率、窗口稳定与视觉红线** | S4 在真实 `tmux` 连续缩放下验证 `horizontal -> vertical -> single`、fit rescue、16 色与 `ambiwidth=double`，确保零空闲重绘和六项反模式零出现。 |
| **V · 粘贴安全、文本锁安全与异步守卫** | S1/S2 验证快速切换与并发 `on_expand` 下的令牌取消；S3 验证 `prompt` 括号粘贴 + `<CR>`、文本锁外 `on_change` 与 `log` 三维有界；保留第 1 级进度存储契约。 |
| **VI · 按需演进与严格分层** | 场景全部经公共入口调用，不破坏 `L3 -> L0` / `L2 -> L1 -> L0` 分层；候选池与工作台继续冻结待具名消费方承诺。 |

- **支持平台底线不变**：继续执行[阶段 B](../../docs/ROADMAP.zh-CN.md#co-evolution)（`Neovim >= 0.12.0`，支持 `0.12.x` 与 `0.13.x`，固定样本 `0.12.0`、`0.12.7`、`0.13.0`）。`nightly` 哨兵仅做前瞻预警，绝不自动改变支持底线或门禁范围。
- **双语文档同步**：本轮仅编辑 `specs/005-v03-planning/` 中文规划稿；后续实施阶段若修改了公开测试入口或贡献验证流程，须按 [CONTRIBUTING.zh-CN.md](../../CONTRIBUTING.zh-CN.md#contributing-verification) 同步更新五组中英文文档对并校验链接与锚点。

<a name="risks"></a>

## 5. 风险识别与应对

| 风险 | 应对措施 |
| --- | --- |
| **云端 CI 耗时波动导致误报红灯** | 把确定性指标（写入次数、空闲 0 字节、0 弃用警告、行为断言）作为 PR 硬门禁；毫秒耗时与操作期字节数仅输出到 Summary 和定时基准报告，不做硬阈值卡死。 |
| **环境缺少内置 Tree-sitter 解析器或 `tmux`** | 启动前显式预检：全版本（`0.12.0`/`0.12.7`/`0.13.0`）必检内置 `c` 与 `lua` 解析器，`0.13.0+` 另必检内置 `diff` 解析器（`0.12.x` 对 Diff 文件使用原生 `diff` 语法高亮）；缺失必检解析器或 `tmux` 时明确标记失败或 `unavailable`，绝不静默跳过。CI `ubuntu-latest` 在无网隔离前显式核对/安装 `tmux`。 |

<a name="impl-note"></a>

## 6. 实施注记（T001 基线核对 · 2026-12-25）

- 已核实工作树分支 `feat/v0.3-planning` 基线 `HEAD = 3d1275d330d5718a783f9310045f27bb910d1c2b`，与 `v0.2.0` 一致，已确认 [spec.md#decision](spec.md#decision) 全部 5 项边界。
- 已以 SHA-256 摘要核验三套官方 Linux x86_64 Neovim 构建（`NVIM v0.12.0`、`NVIM v0.12.7`、`NVIM v0.13.0`）、`stylua 2.1.0`、`tmux 3.6` 与 `unshare -rn`。
- 实测各版本内置 Tree-sitter 解析器差异：`0.12.0` 与 `0.12.7` 内置 `c`/`lua`/`markdown`/`markdown_inline`/`query`/`vim`/`vimdoc`（未内置 `diff.so`）；`0.13.0` 新增内置 `diff.so`。因此 S1/S3 在全版本硬断言内置 `c` 与 `lua` Tree-sitter 解析器与折叠，`0.13.0+` 另硬断言内置 `diff` Tree-sitter 解析器，`0.12.x` 对 Diff 缓冲采用原生 `diff` 语法高亮。
| **S6 场景遗留 `:terminal` 子进程导致测试卡住或僵尸进程** | 测试驱动使用极简可控短命命令，在 `finally`/退出钩子中显式关闭作业与缓冲、设置外层超时（120 秒）并校验进程已退出。 |
| **`nightly` 上游抖动干扰正常开发** | `compat-bench.yml` 与 `ci.yml` 完全物理分离，仅定时与手动运行，不加入分支保护必需检查列表。 |
| **把本地 `tmux` / PTY 当成真实跨机 SSH 结论** | 在报告模型与验收指南中明确分列“本地 PTY / 本地 `tmux`”与“真实跨机 SSH（需获准双端环境）”，严禁混计。 |
