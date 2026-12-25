# 005 需求规格 · 原生 Neovim 真实场景验证、升级体检与双层 CI 增强

**分支** `feat/v0.3-planning` · **日期** 2026-12-25 · **状态** 已澄清对齐，待批准实施

[调研依据](research.md) · [场景与指标契约](contracts/native-scenarios.md) · [报告数据模型](data-model.md) · [技术方案](plan.md) · [分阶段任务](tasks.md) · [验收指南](quickstart.md) · [质量自检](checklists/requirements.md)

## 一句话目标

**围绕纯原生 Neovim，构建一套零第三方依赖的真实高压场景验证、版本升级兼容体检与性能/字节基线套件，并接入双层 CI。**

- **不绑定下游**：Devon.nvim 是独立 UI 内核，不替 `azalea.nvim` 或 `Hoopa` 验证下游业务与锁文件升级；下游按自身场景验证并在遇到真实缺口时向 Devon 反馈。
- **不盲目加功能**：继续沿用已发布的 **API Level 2**，不新增公共核心模块（维持 19/20）、不新增高亮令牌（维持 21/24）、不新增能力键（维持 24 稳定 + 2 实验），也不为凑版本硬推 `v0.3.0` 新控件。
- **直击长期价值**：把社区最常踩坑的 6 类真实场景固化为可重复运行的自动化验证，一方面推进 [v1.0.0 退出标准](../../docs/ROADMAP.zh-CN.md#v100-exit-criteria)中的性能与终端字节基线，另一方面为未来 Neovim `0.13.x` / `0.14+` 升级提供自动兼容性体检与改进依据。

| 状态 | 范围界定 |
| --- | --- |
| 已交付 | [v0.2.0](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.0) 已交付 API Level 2（19 个核心模块、24 稳定 + 2 实验能力键、21 个高亮令牌），并在 `0.12.0` / `0.12.7` / `0.13.0` 上通过原有 9 套无头单测、附着 `ui2` 与 39 个单点 PTY 用例。 |
| 本次规划（005） | 落地 **6 大纯原生 Neovim 真实场景**（中规模确定性档 + 万级高压基准档）、**版本升级兼容探针**（含 `vim.deprecate` 捕获）、**5 类核心负载性能与终端字节采集**，以及 **PR 必过门禁 + 定时/手动扩展哨兵的双层 CI**。 |
| 明确非目标 | 不开发内置终端管理器（不派生业务子进程、不做 `toggleterm` 封装）；不引入 `nvim-treesitter`、`lua-language-server` 或任何第三方运行时依赖；不晋升候选池与评审工作台；不替代真实跨机 SSH 实测；不自动修改阶段 B 的 Neovim 支持底线。 |

## Clarifications

### Session 2026-12-25

- Q: 当用户在原生 `:terminal` 窗口处于终端输入态（`t` 模式）时呼出 Devon 的 `prompt` 或 `confirm` 并在操作完成后关闭，预期的模式恢复行为应该是什么? → A: 返回原 `:terminal` 窗口并停留在 Terminal-Normal（`nt`）模式，不自动重新进入终端输入态，仅保证焦点、缓冲与子进程完好。
- Q: 如果实施 S1–S6 真实场景测试时，在受支持的 Neovim 版本（`0.12.0`/`0.12.7`/`0.13.0`）上发现了 `lua/devon/` 的真实缺陷，本特性分支应该如何处理? → A: 本分支严格只改测试与 CI 基础设施；若发现 `lua/devon/` 真实缺陷，保留最小复现并另开独立 `fix/` PR 修复后再合入本分支。
- Q: 本次增强 CI 时，是否应该一并接入 `LuaCATS` 静态类型检查（`lua-language-server`）来校验 `lua/devon/types.lua` 与实现的一致性? → A: 本次不接入，列为后续独立议题；`verify` 保持现有 `stylua`、Lua 语法加载与脚本校验。
- Q: 本次 005 的测试套件与双层 CI 全部验收并合入 `main` 后，对应的版本发布策略应该是什么? → A: 仅合入 `main`，不创建新版本标签；当前正式发布维持 `v0.2.0`，仅在贡献/验证说明确有变化时同步双语文档。
- Q: 独立定时/手动工作流（`compat-bench.yml`）在 Neovim `nightly` 上运行体检时，如果出现测试硬失败或新捕获到上游 `vim.deprecate` 弃用提示，该作业应该如何报告状态? → A: `nightly` 上硬失败标红作业（非 0 退出），仅新增 `vim.deprecate` 提示时输出 `::warning::` 告警注解与 `advisory_warn` 摘要（0 退出），两种情况均上传完整报告 artifact。

<a name="decision"></a>

## 范围边界与已确认决策

本轮 5 项关键决策（原生 `:terminal` `nt` 模式回落、本分支严格仅改测试与 CI、暂不接入 `LuaCATS`、`main` 合入不打新标签、以及 `nightly` 硬失败标红而新增弃用仅标黄告警）已全部澄清并固化于上方 `Clarifications` 及下文需求条目中，无剩余未决阻塞项。

## 用户场景与独立验收

<a name="us1"></a>

### US1 · 纯原生高频数据与大代码真实场景（P1，首个可独立交付切片）

作为 Devon.nvim 维护者与外部工具作者，我希望在不安装任何第三方插件的纯原生 Neovim 下，用贴近社区真实规模的连续工作流检验渲染效率、异步防抖、缓冲隔离与内存有界性，而不仅仅依赖小样本单模块测试。

**优先依据**　现有测试只覆盖了小规模孤立动作，缺少大代码文件开启 Tree-sitter 预览、深层大树频繁更新、海量提交历史与流式日志连续交互的长链路实测，也缺少可直接用于 [v1.0.0 性能基线](../../docs/ROADMAP.zh-CN.md#v100-deliverables) 的结构化耗时数据。

**独立验收**　在 `0.12.0`、`0.12.7`、`0.13.0` 的离线隔离环境中，无需外部插件、无需网络，即可直接运行以下三个场景并输出结构化指标：

1. **场景 1 · 大代码文件 + 原生 Tree-sitter 预览与借用**：离线生成大型 C 文件与 Diff 文件（`ci` 档 1,500 行 / `stress` 档 8,000 行），启用 Neovim 官方内置的 `c` / `diff` Tree-sitter 解析器与 Tree-sitter 折叠，作为 `role = "code"` 借用缓冲接入 `preview.follow`。快速连续切换选中项、远程 `<C-d>`/`<C-u>` 滚动、缩放重排并退出后，断言迟到预览回写为 0，原缓冲的 Tree-sitter 解析器、高亮、折叠、extmark、撤销历史与窗口选项零破坏。
2. **场景 2 · 大规模 & 深层级文件树**：构造多层嵌套文件树（`ci` 档 600 节点 16 层 / `stress` 档 3,000 节点 20 层，混入 CJK 文件名、长路径与右对齐遥测列）。在窄屏（`60×20`、`80×24`）验证缩进超过净宽 40% 时自动收窄为 1 格并隐藏引导线；并发触发多个分支的 `on_expand` 与中途折叠取消；用 `batch()` + `tree:update_node()` 高频更新节点，断言光标始终按稳定 ID 保持、无变更 0 写入、单行更新不触碰无关行。
3. **场景 3 · 海量 Commit 历史表 + 高频流式日志**：
   - **提交表 + Diff 联动**：用 `table` 承载大量 commit（`ci` 档 1,000 条 / `stress` 档 8,000 条，含彩色分支标签与 CJK 标题），配合 `prompt` 实时过滤（含括号粘贴）和右侧 `preview.follow` Diff 预览，验证过滤与增量补丁正确且无焦点错乱；
   - **高频流式日志**：向 `log` 连续灌入大量带 ANSI 转义、`\r` 进度覆盖、跨块半行的日志，穿插查看历史行与 `log:pause()`/`log:resume()`，断言行数、排队字节与半行长度三上限生效、阅读位置不跳走、撤销栈无膨胀。

<a name="us2"></a>

### US2 · 真实 `tmux` 终端字节开销与原生 `:terminal` 共存（P1）

作为主要在 SSH / `tmux` 终端和原生 `:terminal` 分屏中工作的 Neovim 用户，我希望 Devon 窗口在真实 `tmux` 高频缩放、弱终端能力以及旁边开着原生 `:terminal` 分屏时，依然无残影、无空闲重绘字节、不误伤终端进程或打乱焦点。

**优先依据**　社区大量浮窗残影和字节暴涨问题只出现在真实终端多路复用器下；同时 Devon 现有测试从未覆盖相邻原生 `:terminal` 窗口的焦点流转、缩放与清理隔离。

**独立验收**　在离线独立 `tmux` 会话与原生 PTY 中独立运行以下两个场景，不依赖外部宿主插件或跨机网络：

1. **场景 4 · 真实 `tmux` 分屏缩放与终端字节开销**：以隔离 `tmux -L` 会话运行原生 Neovim（`TERM=tmux-256color`、`mouse = ""`），覆盖真彩与 16 色（`notermguicolors`）、`ambiwidth = double`，真实执行连续 `tmux resize-pane`（横屏 → 竖屏 → 极小屏 fit rescue → 恢复宽屏）。断言纯键盘完整操作、布局无残影、**空闲观测窗口内终端输出严格为 0 字节**，并记录操作期终端字节数。
2. **场景 6 · 原生 `:terminal` 共存与兼容**：由测试驱动在原生 Neovim 中打开普通 `:terminal` 窗口（充当用户环境，Devon 自身零子进程派生），分别在 `t`（Terminal-Insert）和 `nt`（Terminal-Normal）模式下与相邻窗口触发 Devon 浮窗、分屏、`layout:toggle_zoom()`、`prompt`、`confirm` 与 `devon.close_all()`。断言用户终端进程与缓冲不被关闭或篡改、相邻关闭与 `E444` 守卫不异常崩溃、`preview` 显式拒绝非法 `buftype = "terminal"` 缓冲，且从 `t` 或 `nt` 模式呼出 `prompt`/`confirm` 关闭后，焦点安全回到原 `:terminal` 窗口并停留在 `nt` 模式（不自动进入终端输入态）。

<a name="us3"></a>

### US3 · Neovim 版本升级兼容探针与一键体检（P2）

作为 Devon.nvim 维护者，当 Neovim 发布 `0.13.x` 补丁版、预发布版或 `0.14` 开发版（`nightly`）时，我希望只指定一个 `NVIM_BIN` 就能跑完核心兼容探针与真实场景，立刻得到一份区分“硬失败 / 新增弃用警告 / 行为变化”的体检报告，用来指导兼容性改进。

**优先依据**　Neovim `0.12` 到 `0.13+` 在 `ui2`、`winborder`、`DiffUpdated`、默认键位和 API 弃用方面变化迅速。提前捕获 `vim.deprecate` 与易变边界回归，可以避免等用户升级后才被动救火。

**独立验收**　针对任意指定的 Neovim 可执行文件运行**场景 5 · 版本升级敏感区与弃用探针**：

1. 全程挂钩拦截 `vim.deprecate` 并检查 `:checkhealth devon`，在固定支持样本（`0.12.0`、`0.12.7`、`0.13.0`）上断言 **0 条 Devon 自身触发的弃用警告**（违例返回非 0 退出码）；在 `nightly` 上仅真实断言失败或崩溃返回非 0 退出码，单纯新增的上游弃用提示标记为 `advisory_warn`（退出码 0，CI 输出 `::warning::` 告警注解）并按来源、消息和复现命令归档输出。
2. 覆盖版本演进最敏感的真实边界：`ui2` + `cmdheight = 0` 下浮窗与命令行/消息共存、只读 `vim.o.winborder` 回落链、多窗口共享同一借用代码缓冲配合 `diff`/`scrollbind`/`DiffUpdated` 期间并发重排、借用代码窗格对原生键位（`q`、`?`、宏录制、原生多光标相关键）零劫持，以及 `:mksession` 会话清理隔离。

<a name="us4"></a>

### US4 · 双层 CI 增强：PR 确定性门禁 + 定时升级哨兵与跨平台校准（P2）

作为仓库维护者，我希望把确定性高、耗时可控的真实场景检查纳入每次 PR/push 必过 CI，同时把高压基准、Neovim `nightly` 哨兵和 `macos-latest` 校准放到独立定时/手动工作流里，既持续积累趋势数据又不拖慢或误杀正常 PR。

**优先依据**　现有 [.github/workflows/ci.yml](../../.github/workflows/ci.yml) 仅有静态检查与 Linux 三版基础矩阵，缺乏真实场景门禁、离线 `tmux` 检查、`vim.deprecate` 探针、`nightly` 提前预警和 [v1.0.0 要求的 macOS 校准](../../docs/ROADMAP.zh-CN.md#v100-exit-criteria)。

**独立验收**　分别验证两层工作流职责分离：

1. **必过 PR / Push CI（`ci.yml`）**：在原有 `0.12.0`、`0.12.7`、`0.13.0` 离线隔离矩阵上，增量运行 6 大场景的 `ci` 中规模确定性档、离线 `tmux` 缩放与空闲 0 字节检查、`vim.deprecate` 0 警告探针、以及 5 类负载的确定性写入门禁；将毫秒耗时与终端字节趋势写入 `$GITHUB_STEP_SUMMARY`，不以绝对毫秒阈值误杀 PR。
2. **独立扩展 CI（`compat-bench.yml`）**：仅由每周定时 `schedule` 与手动 `workflow_dispatch` 触发，包含三类独立作业——（a）Linux `stress` 高压基准档、（b）Neovim `nightly` 升级兼容哨兵、（c）`macos-latest` 原生验证与 5 类耗时校准。`nightly` 作业遇到真实断言失败或崩溃时正常标红失败（非 0 退出触发提醒），仅出现新增 `vim.deprecate` 提示时输出 `::warning::` 注解并标记 `advisory_warn`（0 退出）；无论结果如何均上传结构化体检报告 artifact 与 Summary，**绝不阻塞正常 PR 合并，也绝不自动改变支持底线**。

### 边界情况与失败保护

- **内置 Tree-sitter 解析器校验**：场景 1 启动前显式核验目标 Neovim 运行时存在内置 `c` 与 `diff` 解析器，缺失时明确报环境失败，不静默降级为纯文本伪装通过。
- **离线 `tmux` 环境隔离**：使用独立临时 socket（`-L`）和空配置文件（`-f /dev/null`），绝不读取用户 `~/.tmux.conf` 或干扰宿主机已有 tmux 会话；缺失 `tmux` 时报明确环境缺口，不静默跳过。
- **测试 `:terminal` 清理**：场景 6 退出前必须可靠终止测试夹具创建的短命原生 `:terminal` 缓冲并等待作业退出，不留孤儿进程；该终端仅由测试驱动创建，Devon 运行时代码保持零子进程派生。
- **云端 CI 抖动隔离**：写入次数（无变更 0 写入、单行不碰无关行）、空闲 0 字节、0 弃用警告和行为正确性属于**确定性硬门禁**；毫秒耗时与操作期字节数仅作基线记录与趋势比对，避免共享 runner 抖动造成假红。
- **真实跨机 SSH 与下游联调界限**：本套件的本地 PTY、本地 `tmux` 和纯原生测试结果绝不冒充真实跨机 SSH 实测，也不替代下游（如 Azalea / Hoopa）各自的集成验收。

## 需求列表

### 功能需求

| 编号 | 需求描述 |
| --- | --- |
| FR-001 | 提供 100% 离线、确定性、零第三方插件依赖的真实场景数据生成器，支持 `ci`（中规模快速档）与 `stress`（万级高压档）两种档位。 |
| FR-002 | 实现场景 1（大代码文件 + 原生内置 `c`/`diff` Tree-sitter 预览与借用）、场景 2（大规模深层级文件树与窄屏 40% 缩进收窄）、场景 3（海量 Commit 表联动 Diff + 高频流式有界日志）。 |
| FR-003 | 实现场景 4（离线独立 `tmux` 会话真实 `resize-pane`、真彩/16 色、`ambiwidth=double`、操作期与空闲期字节统计，断言空闲期 0 字节输出）。 |
| FR-004 | 实现场景 6（与原生 `:terminal` 窗口在 `t`/`nt` 模式下的共存隔离、缩放、`close_all()` 保护与 `preview` 拒绝非法终端缓冲校验），并断言 `prompt`/`confirm` 从 `t` 或 `nt` 模式关闭后焦点回到原 `:terminal` 窗口且停留在 `nt` 模式（不自动重入终端输入态）。 |
| FR-005 | 实现场景 5 与统一升级体检探针：挂钩捕获 `vim.deprecate` 警告，核查 `:checkhealth devon`、`ui2` + `cmdheight=0`、`winborder`、多窗 `diff`/`DiffUpdated` 与借用键位隔离，支持对任意 `NVIM_BIN` 输出结构化体检报告；固定三版样本上 Devon 自身弃用警告 > 0 或断言失败均返回非 0，`nightly` 模式下仅硬失败返回非 0、仅新增弃用警告输出 `::warning::` 注解与 `advisory_warn`（退出码 0）并始终上传报告。 |
| FR-006 | 提供面向 [v1.0.0 退出标准](../../docs/ROADMAP.zh-CN.md#v100-deliverables) 的 5 类核心负载基线脚本（500 行无变更、单单元格编辑、仅高亮更新、窗口重排、有界流式日志），同时输出确定性写入次数与耗时样本。 |
| FR-007 | 实施双层 CI：在 [.github/workflows/ci.yml](../../.github/workflows/ci.yml) 的 `verify` 保持现有 `stylua`、Lua 语法加载与脚本校验（本次不接入 `lua-language-server`），并在 `qualification` 增加确定性中规模真实场景、离线 `tmux`、`vim.deprecate` 探针与 Summary 汇总；新增独立工作流运行 `stress` 高压基准、Neovim `nightly` 哨兵与 `macos-latest` 校准，不阻塞 PR 门禁。 |
| FR-008 | 严格遵守[宪法 2.0.0](../../.specify/memory/constitution.md)与模块/令牌预算：本分支严格限定在测试、脚本、CI 与必要双语验证文档，不修改 `lua/devon/` 运行时代码（实测发现运行时缺陷时保留最小复现并另开独立 `fix/` PR 修复）；合入 `main` 后不创建新版本标签，正式发布维持 `v0.2.0`；保持 19 核心模块、21 高亮令牌、24 稳定 + 2 实验能力键、API Level 2 不变，零第三方运行时依赖；按本地、PR、主干推送、`nightly`、`macos` 与真实跨机 SSH 分层报告。 |

### 关键数据对象

[报告数据模型](data-model.md)定义了场景执行记录（`ScenarioRun`）、性能与字节采样（`MetricSample`）和版本兼容发现（`CompatFinding`），仅供测试脚本与 CI 汇总使用，不向 Devon 运行时增加公开类型或持久化存储。

## 成功标准

| 编号 | 可验证标准 | 对应验收 |
| --- | --- | --- |
| SC-001 | 场景 1–3 在 `0.12.0`、`0.12.7`、`0.13.0` 的 `ci` 档 3/3 通过：大代码 Tree-sitter 预览零损坏与 0 次迟到覆盖、深层大树 40% 缩进收窄与 ID 稳定、海量 Commit 表与有界日志零溢出。 | [A · 离线场景与基线](quickstart.md#layer-a) |
| SC-002 | 5 类核心负载基线在三版 Neovim 上可离线复现并输出结构化 JSON + Markdown 报告；500 行无变更稳定满足 **0 次文本写入**，单格/仅高亮更新 0 次触碰无关行。 | [A · 离线场景与基线](quickstart.md#layer-a) |
| SC-003 | 场景 4 在三版 Neovim 的离线 `tmux` 会话中 3/3 通过：连续缩放无残影、纯键盘完整可用、**空闲期输出严格 0 字节**，且输出操作期字节统计。 | [C · PTY 与 tmux](quickstart.md#layer-c) |
| SC-004 | 场景 6 在三版 Neovim 上 3/3 通过：相邻原生 `:terminal` 进程与缓冲零误删、非法借用拒绝率 100%，`prompt`/`confirm` 关闭后焦点稳定回到原 `:terminal` 窗口且停留在 `nt` 模式。 | [C · PTY 与 tmux](quickstart.md#layer-c) |
| SC-005 | 场景 5 与升级体检入口支持任意 `NVIM_BIN` 一键运行：固定三版 Neovim 上 Devon 自身触发 `vim.deprecate` 警告为 **0 条**，`ui2`/`winborder`/`DiffUpdated` 与 `:checkhealth devon` 全部通过；`nightly` 模式下严格区分硬失败（非 0 退出）与仅新增弃用告警（0 退出 + `::warning::` + `advisory_warn`）。 | [B · 附着 UI 与探针](quickstart.md#layer-b) |
| SC-006 | 双层 CI 职责清晰且运行通过：原有 `ci.yml` 在三版矩阵保持全绿并输出趋势 Summary；独立扩展工作流可在手动触发下跑通高压基准、`nightly` 哨兵与 `macos-latest` 校准，且不阻塞 PR 合并或擅自更改支持底线。 | [E · 双层 CI](quickstart.md#layer-e) |

## 假设与非目标

- 本轮仅更新 `specs/005-v03-planning/` 规划材料，尚未修改运行时代码、测试或 CI 工作流，也未运行新增场景。
- 实施阶段严格限定在测试、验证脚本、CI 工作流与对应双语验证文档，不修改 `lua/devon/` 运行时代码，合入 `main` 后不创建新版本标签（当前正式发布维持 `v0.2.0`）；若实测证实 Devon 运行时存在契约缺陷，须保留最小复现并另开独立 `fix/` PR 修复，再继续合入本分支。
- 真实跨机 SSH 实测、下游 `azalea.nvim` 锁升级验证与 `hoopa-ring.nvim` 独立客户端接入分别归属获准的跨机环境及各下游项目，在最终验收报告中单独标明状态，绝不混入本套件通过数。
