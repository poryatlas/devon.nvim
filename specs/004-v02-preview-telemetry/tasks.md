---
description: "Devon.nvim v0.2.0 预览控制器、树遥测与 API Level 2 的分阶段实施和验证任务"
---

# 004 分阶段任务 · 预览控制器、树遥测与 API Level 2

**第二版实施记录**　2026-12-19 · [需求](spec.md) · [技术方案](plan.md) · [研究](research.md) · [状态模型](data-model.md) · [验收指南](quickstart.md)

**范围**　首批 50 项及后续 17 项收敛任务均已完成。[开发验证记录](#local-checks)与 [T050 合入验收](#t050)按受验修订分列。沿用 T001–T050 和[首批范围](plan.md#交付建议)。按[方案 A](contracts/level2.md#features)先独立验收，再联合预验。T043 结束前公开 API 保持 Level 1，T044 才统一切换候选。接口名称按第二版提案编排。按需候选、评审工作台和 v0.1.0 发布另行处理。

**执行约定**　代码路径相对仓库根目录。`[P]` 只表示[并行表](#parallel)中同一组的任务在前置完成后可以同时做。每个故事先按[验收指南](quickstart.md#cases)编写对应的契约测试，确认正常对照通过且新断言能检出缺失行为，再实现和复跑。下文 US1.1 等编号指规格中的场景，P1、C1 等指验收分组。保留每次失败与重跑结果。

<a name="first"></a>

## 阶段 1 · 准备

**目标**　锁定实施基点、运行环境和第 1 级对照，明确每版每层分别验什么。

- [X] T001 按 `AGENTS.md`、`.specify/memory/constitution.md` 和 [R1](research.md#r1--以哪一版为基准)核对主题分支、完整 SHA、003 阶段 B 验收及后续兼容修复。记录干净基线，按[Q1–Q4](plan.md#decisions)区分已确认行为、接口提案和外部联调条件。
- [X] T002 [P] 依 `specs/003-neovim-013-compatibility/quickstart.md` 和 `.github/workflows/ci.yml` 核对 Neovim 0.12.0、0.12.7、0.13.0 的发行包、匹配 runtime、工具链、网络隔离、附着界面和 PTY。单列外部环境可用性。0.12.6 在支持范围内，固定样本不增加。
- [X] T003 [P] 将 `tests/fixture_level1_console.lua` 与 [Base UI 原件](research.md#r1--以哪一版为基准)逐字比对。清点 `tests/run.sh` 九套、`tests/test_ui2_driver.lua` 两种附着、`tests/run_pty.py` 原 22+5 项、五组网格与单格往返、旧客户端三种加载顺序，记录原有分母。

## 阶段 2 · 共同基础

**前置**　T001–T003 完成。先在未改动的基线取证，再准备供所有故事使用的测试工具。

- [X] T004 按 `specs/004-v02-preview-telemetry/quickstart.md` 的[矩阵](quickstart.md#matrix)运行基线 18 条命令，分列原有失败。按[研究 R8](research.md#r8--客户端夹具与版本断言分开保护)核对 `lua/devon/init.lua`、`lua/devon/health.lua` 与 `.github/workflows/ci.yml` 的公开对照。在 `tests/test_entrypoint_theme.lua` 补齐各批共用的第 1 级负例，保留原基线可独立重放。
- [X] T005 在 `tests/helpers/display_lifecycle.lua` 和 `tests/test_render_buf_guard.lua` 准备可控回包、写入计数、归属及资源快照。新建共享 `tests/fixture_level2_pty.lua`，让 `tests/run_pty.py` 按场景选择夹具并分组计数。用现有双窗做启动和清理对照，旧场景仍加载原样的 `tests/fixture_pty.lua`。

**进入各故事前**　确认测试助手能检出重复交付、乱序解绑及清理失败。共享终端夹具由 T005 创建，T008、T014、T019、T028、T032 只追加本故事场景。各故事用测试驱动调用私有构造路径，禁止向用户暴露试用开关或改写真实能力表。

**每批公开回归**　T004 先取未改基线证据，再补负例并重跑。此后至 T043 逐批执行 [A1 的 US8.1](contracts/level2.md#兼容性对照)。核对 14 个稳定键、2 个实验键、实例方法及实际调用，含直接加载公开子模块和表格、树经 `:selection_source()` 返回的对象。验证 `preview.follow`、`confirm.preview`、`kv` 不可用，确认构造和更新逐项拒绝 `preview`、`on_regenerate`、`arm_delay_ms`、`enabled`、`reason`（含假值和零），布局拒绝 `root` 与三窗，`progress_sink` 只接受函数。新类型在分项阶段仅作内部或预留标注。

## 阶段 3 · US1 双窗格跟随（P1，首批）

**目标**　[US1](spec.md#us1) 让列表读者无需移动光标即可获得正确详情，并能从来源安全翻阅。[接口 P](contracts/preview-confirm.md#follow)

**独立验收**　表格和静态树各跑 P1–P3 六组。无关更新时第 4 轮开始前显示有效详情，旧回复写入 0 次。原位刷新、切换、切回的首行依次为 50、1、1。借用文件和其他读者无变化。

### 契约与交互测试

- [X] T006 [P] [US1] 在 `tests/test_table_tree.lua` 覆盖 US1.1、US1.2、US1.3、US1.4。控制首订、双读者、扩展来源与公开来源隔离、A → B → A、同 ID 接受与绘制间隙、50 毫秒防抖到期、失败恢复、同轮删除重建的首行和连续 10 轮无关更新，保留旧光标去重断言。
- [X] T007 [P] [US1] 在 `tests/test_testing_grid_preview.lua` 覆盖 US1.5、US1.6。保留自定义控件往返，新增单窗隐藏与改绑、重挂、三种输入、非法跨度、首行恢复、内容变短及借用归还受阻重试。
- [X] T008 [P] [US1] 在 `tests/test_win_chrome_actions_layout.lua`、`tests/fixture_level2_pty.lua` 和 `tests/run_pty.py` 实测来源 `<C-d>`、`<C-u>`，对照同批与分次切窗、外部重定向、映射冲突、销毁后回包与原键恢复。

### 实现与验收

- [X] T009 [US1] 按 [`Selection.content`](data-model.md#selection)、[`Selection.binding`](data-model.md#selection)、[`Selection.view`](data-model.md#selection) 在 `lua/devon/render.lua` 为内部来源增加可选 `snapshot` 与 `observe`，公开来源的接入留至 T044，由 `lua/devon/layout.lua` 提供逻辑绑定，在 `lua/devon/types.lua` 标注协议。拆开模型接受、作废通知与提交后补读，逐次接受都检查所选成员的连续性。
- [X] T010 [US1] 新增 L1 `lua/devon/preview.lua`，依据 [`Follow.request`](data-model.md#selection)、[`Follow.target`](data-model.md#selection) 组合首读、防抖、隐藏来源重读与主循环交付。复用 `lua/devon/render.lua`、`lua/devon/buf.lua` 校验整份文档、借用和归还，保持 L1 仅经 L0 协议观察控件。
- [X] T011 [US1] 在 `lua/devon/preview.lua` 按 [`Follow.position`](data-model.md#selection) 接入逐窗阅读位置和远程滚动。复用 `lua/devon/actions.lua`、`lua/devon/guard.lua` 实现活动窗口分派、停用、幂等退订及换绑失败后的清理重试。
- [X] T012 [US1] 在 `tests/test_matrix_host.lua` 对照独立、宿主先和客户端先。按[首批门槛](quickstart.md#cases)复跑三版四层矩阵、原夹具和内部 P1–P3，单列 SC-001 与公开 Level 1 负例。此处可独立停止，`ui.has("preview.follow")` 仍为假。

## 阶段 4 · US2 确认预演（P1）

**目标**　[US2](spec.md#us2) 保证交给后端的目标和版本就是用户复核的一份。[接口 C](contracts/preview-confirm.md#confirm)

**独立验收**　依赖 US1 的显示能力。使用两个确认框、可控时钟和后端替身执行 C1、C2。停在首屏等满后仍需主动确认。改选 B、C 后仅有效的 A 执行一次，授权失效时执行 0 次。

### 契约与交互测试

- [X] T013 [P] [US2] 在 `tests/test_prompt_confirm.lua` 为 US2.2、US2.3、US2.4、US2.5 建立双刷新顺序、199/200 毫秒与零延时、双框互投、重开、无令牌替换、禁用后迟到成功、清理与最终查询中失效对照。执行替身记录 A → B → C、批准副本与同 ID 同版本重建、撤权及版本变更。
- [X] T014 [P] [US2] 在 `tests/test_ui2_driver.lua`、`tests/fixture_level2_pty.lua` 和 `tests/run_pty.py` 验证 US2.1 与首屏可见性。实际操作 100 行预演的 10 行窗口，分别停在首屏、提前滚到底、修改文案、文件在绘制前及展示至结算间漂移、缺变更号、缩小空间并恢复焦点。

### 实现与验收

- [X] T015 [US2] 在 `lua/devon/confirm.lua` 组合共享预览并在 `lua/devon/types.lua` 标注 `preview.review`、借用预演的 `preview.changedtick` 及刷新协议。依据 [`Review.target`](data-model.md#confirmation)、[`Review.presentation`](data-model.md#confirmation)、[`Review.refresh`](data-model.md#confirmation)、[`Review.arm`](data-model.md#confirmation) 实现 `mark_stale`、`on_regenerate`、`update(patch, token)`、主动禁用与展示后等待。
- [X] T016 [US2] 按 [`Review.revoked`](data-model.md#confirmation)、[`Review.approved`](data-model.md#confirmation) 在 `lua/devon/confirm.lua` 实现 `approved()` 并衔接 `lua/devon/guard.lua` 的事件分发。沿用 [003 生效点](../003-neovim-013-compatibility/contracts/interaction.md#确认结果的生效点)，保留布尔回调、退订顺序和首错。
- [X] T017 [US2] 复跑 `tests/test_prompt_confirm.lua` 和 `tests/test_ui2_driver.lua` 及本故事 PTY 组，对照 SC-002 核验后端实际送验内容、执行次数与终态事件。保留原普通确认、同批粘贴与文本锁回归。

## 阶段 5 · US3 树遥测与懒展开（P1）

**目标**　[US3](spec.md#us3) 让路由探测、局部更新与各分支加载互不干扰。[接口 T](contracts/telemetry-layout.md#tree)

**独立验收**　静态树、两个读者和两个可控分支即可跑 T1–T3。定宽独立标签只改一行，汇总与整树刷新一致。折叠再展开新增请求 0 次，显式失效后 1 次。恢复宽度后能搜索和复制完整遥测值。

### 契约与交互测试

- [X] T018 [P] [US3] 在 `tests/test_table_tree.lua` 覆盖 US3.1、US3.2、US3.3。对照 500 节点整树刷新、祖先汇总、隐藏补丁、非法变更和双分支乱序。逐项注入折叠、重建、换父、换源及分支替换，另区分展开中换键立即补取与折叠后按需重载，覆盖嵌套换键、空结果、重复完成、隐藏 ID 冲突、重试与销毁。
- [X] T019 [P] [US3] 在 `tests/test_testing_grid_preview.lua`、`tests/fixture_level2_pty.lua` 和 `tests/run_pty.py` 覆盖 US3.4。用净宽 50、缩进 2、深度 10 与 11 对照缩进临界点，在六档七尺寸验证双窗选择、列末格对齐、收列恢复及实际搜索复制。

### 实现与验收

- [X] T020 [US3] 依 [`Node.identity`](data-model.md#telemetry)、[`Node.cells`](data-model.md#telemetry) 在 `lua/devon/tree.lua` 与 `lua/devon/render.lua` 实现 `update_node` 的预检、按列合并和树索引更新，接入保留覆盖态的接受流程，对照整树投影重算依赖行。
- [X] T021 [US3] 在 `lua/devon/tree.lua` 复用 `lua/devon/render.lua` 的列分配器，实现真实文本遥测列、缩进收窄和右侧 chrome 提示。保留未声明列时的旧标签与 `format_node` 上下文，在 `lua/devon/types.lua` 标注列和补丁。
- [X] T022 [US3] 依 [`Node.load`](data-model.md#telemetry) 在 `lua/devon/tree.lua`、`lua/devon/render.lua` 实现 `on_expand(id, done)` 和 `load_key`，完整刷新时逐层匹配分支，接入展开、折叠、失败重试与销毁。补齐 `lua/devon/types.lua` 的加载协议。
- [X] T023 [US3] 复跑 `tests/test_table_tree.lua`、`tests/test_testing_grid_preview.lua` 和本故事 PTY 组。按 SC-003 分别核对实际写入、未受影响的标记、逐窗视口、请求数及交付次数，保留旧静态树对照。

## 阶段 6 · US4 纯摘要（P2）

**目标**　[US4](spec.md#us4) 在窄屏和不同字宽下保留可辨认的健康与额度状态。[接口 K](contracts/telemetry-layout.md#kv)

**独立验收**　无窗口、无 `setup` 运行 K1。零格为空，一格可区分三种内置状态，自定义徽标有明确裁剪提示。重复格式化不改变输入及编辑器状态。

### 契约测试

- [X] T024 [P] [US4] 在 `tests/test_render_buf_guard.lua` 覆盖 US4.1、US4.2。核对两种 `ambiwidth`、自定义字宽、跨片段组合字、控制字节、超宽缩进与徽标的零格、一格、恰好容纳和充足宽度结果。
- [X] T025 [P] [US4] 在 `tests/test_entrypoint_theme.lua` 建独立纯度对照，比较多次调用前后的输入、加载模块、选项、高亮、监听、计时器及 I/O，防止格式化隐式启动主题或界面。

### 实现与验收

- [X] T026 [US4] 依 [`Summary.row`](data-model.md#telemetry) 在 `lua/devon/text.lua` 实现 `kv.format` 所需的规范化、徽标预算和可见片段编译，维护 `lua/devon/types.lua` 预留标注。用内部入口复跑 T024、T025，按 SC-004 核对文档和纯度。

## 阶段 7 · US5 日志暂停与恢复（P2）

**目标**　[US5](spec.md#us5) 让同一日志的读者一起暂停和恢复，各自接续阅读。[接口 L](contracts/telemetry-layout.md#log)

**独立验收**　两个窗口共享一份日志，另设独立实例。执行 L1、L2 和容量组合对照。暂停中流式正文写入 0 次，双窗追加 2+1 行共享未读 3，重复恢复无重复行，独立实例持续更新。

### 契约与交互测试

- [X] T027 [P] [US5] 在 `tests/test_log.lua` 覆盖 US5.1、US5.2、US5.4。分别触发三项上限、已有待刷、跨块 UTF-8、ANSI、空行及队列上限 1。对照半行 `12345` 跨暂停后补换行或回车覆盖，区分未读丢失和仅淘汰已读行。
- [X] T028 [P] [US5] 在 `tests/fixture_level2_pty.lua`、`tests/run_pty.py` 覆盖 US5.3 与双窗读者操作。实测粘贴筛选、切换错误提示、覆盖中恢复、追尾和手动回看，核对共享提示与各窗阅读位置。

### 实现与验收

- [X] T029 [US5] 依 [`Log.interval`](data-model.md#telemetry)、[`Log.loss`](data-model.md#telemetry)、[`Log.reader`](data-model.md#telemetry) 在 `lua/devon/log.lua` 实现 `pause()`、`resume()`，统一处理入队、待刷、`set_state`、清空与销毁。接入现有 chrome，给 `lua/devon/types.lua` 补恢复结果类型。
- [X] T030 [US5] 复跑 `tests/test_log.lua` 和 `tests/run_pty.py`，按 SC-005 核验三个独立上限与组合溢出、跨暂停截断、共享计数及各窗恢复。重测自有与出借显示、撤销历史、清空后暂停和销毁后无交付。

## 阶段 8 · US6 缩放与嵌套（P2）

**目标**　[US6](spec.md#us6) 在浮窗和分屏中放大、切换、还原三窗布局，保留原双窗行为。[接口 Z](contracts/telemetry-layout.md#zoom)

**独立验收**　三个静态窗格跑 Z1、Z2。在 95、96、99、100 列，原横排主动还原依次为竖、横、横、横，自动增宽为竖、竖、竖、横。内部重排失败保留可用视图，外部关闭按旧契约清理。

### 契约与交互测试

- [X] T031 [P] [US6] 在 `tests/test_win_chrome_actions_layout.lua` 覆盖 US6.2、US6.3、US6.4。建立四宽度和仅横排可行时自动与固定纵向的对照，分别注入非法根、初开失败、重排第 2 或第 3 窗时的内部错误，保留 `layout_failed_split_relayout_closes_atomically` 外部关闭对照。
- [X] T032 [P] [US6] 在 `tests/test_testing_grid_preview.lua`、`tests/test_ui2_driver.lua` 覆盖 US6.1 的横竖切换、自动单窗再放大、后台页重测及两种缩放事件。用 `tests/fixture_level2_pty.lua`、`tests/run_pty.py` 验证调用方自定键、换目标与三叶循环。

### 实现与验收

- [X] T033 [US6] 依 [`Layout.zoom`](data-model.md#layout) 在 `lua/devon/layout.lua` 实现 `toggle_zoom(name?)`，先接入现有单双窗，分别处理主动还原和自动扩展，复用原活动窗、选择、视口与焦点恢复路径。
- [X] T034 [US6] 依 [`Layout.root`](data-model.md#layout)、[`Layout.reflow`](data-model.md#layout) 在 `lua/devon/layout.lua` 实现嵌套根预检、叶序、尺寸分配和分阶段重排。复用 `lua/devon/style.lua`、`lua/devon/win.lua` 的所属页测量，分开内部失败回滚与外部关闭，补齐 `lua/devon/types.lua`。
- [X] T035 [US6] 复跑 `tests/test_win_chrome_actions_layout.lua`、`tests/test_testing_grid_preview.lua` 与附着和 PTY 场景。按 SC-006 检查两种窗口模式、六档七尺寸、焦点归属、方向事件、未调整轴和失败后窗口数。

## 阶段 9 · US7 可选原生进度（P2）

**目标**　[US7](spec.md#us7) 由 azalea.nvim 宿主选择唯一进度出口，保留第 1 级业务状态与通知语义。[接口 N](contracts/level2.md#native)

**独立验收**　三版分别执行 N1、N2。关闭时原生投递 0 次，启用后 37% 正例恰有一份可见进度。只报告完成不推定成功。故障恢复后无重复、无失效显示，当前终态 WARN+ 通知一次。

### 契约与显示测试

- [X] T036 [P] [US7] 在 `tests/test_status_health.lua` 为 US7.2、US7.3、US7.4、US7.5 建立受控对照。覆盖来源缺省、空串、保留值与正常值，未知与 0 和运行中 100、同毫秒顺序、重入、快速重启、错误 ID、抛错、回执丢失、停用、切换与业务过期后清理。
- [X] T037 [P] [US7] 在 `tests/test_ui2_driver.lua` 的普通附着路径扩展 `tests/helpers/attached_ui.lua`，为 US7.1、US7.2、US7.3、US7.4 分进程跑关闭、按预期来源直调原生、适配器及故障对照。US7.2 另开函数接收方组核对未映射的原值。120×40 默认状态栏逐次 `flush` 还原完整画面，覆盖两种监听顺序、重入停用与重启、真实投递后丢回执、撤下和恢复。在 `tests/test_matrix_host.lua` 核对消息 ID、事件、通知及宿主收到的取消请求。

### 实现与验收

- [X] T038 [US7] 依 [`Progress.publication`](data-model.md#layout)、[`Progress.task`](data-model.md#layout) 在 `lua/devon/status.lua` 区分发布和任务生命周期，衔接已有完整键存储、纯读取、通知与到期路径，保留函数接收方签名。
- [X] T039 [US7] 按 [`Progress.message`](data-model.md#layout) 在 `lua/devon/status.lua` 实现内部单向 `nvim_echo` 适配器，处理显示来源映射、同键串行投递、私有 ID、启停、回执校验、显示撤下及后续显式重试。在 `lua/devon/types.lua` 标注内部输入，公开 `setup` 的新配置留到 T044。
- [X] T040 [US7] 三版复跑 `tests/test_status_health.lua`、`tests/test_ui2_driver.lua` 和 `tests/test_matrix_host.lua`。按 SC-007 对照真实事件、画面、MRU、独立快照、按次发布时间和保留期。若显示撤下误触业务取消、虚报结果、出现残留或无法确认收尾，阻断 T043。

## 阶段 10 · US8 能力发现与客户端共存（P2）

**目标**　[US8](spec.md#us8) 让旧客户端继续使用原接口，新客户端可判断能力并安全回退。[接口 A](contracts/level2.md#features)

**独立验收**　先用受控替身区分等级不足、逐键缺失和全部满足。缺预演时普通确认和执行均为 0 次。整级候选再用真实入口跑 A1、A2，旧新两套夹具在每版各通过 3/3 种加载顺序。

### 契约与客户端测试

- [X] T041 [P] [US8] 在 `tests/test_entrypoint_theme.lua`、`tests/test_testing_grid_preview.lua` 和 `tests/test_status_health.lua` 为 US8.1、US8.2、US8.4 分别编写两级独立预期表。核对等级 0、1 的合法请求、等级 2 切换前拒绝与切换后通过、超出受验等级的请求被拒，以及未知键、空表、稀疏或非法请求、查询纯度和完整健康报告。候选正例先在隔离对照中验证，禁止从被测表生成期望值。
- [X] T042 [P] [US8] 新建 `tests/fixture_level2_console.lua`，在 `tests/test_matrix_host.lua` 编排 US8.3、US8.5。注入等级和逐键缺失替身，核验跟随降级与预演停用。模拟 hoopa-ring.nvim 独立无 `setup`、azalea.nvim 宿主先、客户端先三种顺序，两种宿主顺序各初始化一次，覆盖主题切换、输入筛选词时持续收日志、两端清理和重试。重复配置另设受控回归组。旧 `tests/fixture_level1_console.lua` 逐字保留。

### 联合预验、候选切换与复验

- [X] T043 [US8] 等待七个分项验收及 T041、T042。用 `tests/test_matrix_host.lua` 和 `tests/fixture_level2_console.lua` 通过内部入口完成[组合演练](quickstart.md#组合演练)，串联树补丁与跟随、摘要文档、确认授权、暂停日志、缩放和进度。按拟新增的 10 个键逐项验证对应的内部行为，每版旧夹具走公开入口，新夹具分别验真实拒绝与注入后的正例，各跑 3/3 种顺序。独立复核公开 Level 1 对照并记录完整 SHA。任何一项失败均不得切换。
- [X] T044 [US8] 按下方[同修订清单](#cutover)在 `lua/devon/init.lua` 将 `api_level` 提至 2，同步开放完整能力、惰性入口、实例方法和新增合法输入。同步类型、帮助、健康、双语文档、CI 与断言，不交付部分开放的候选。
- [X] T045 [US8] 从候选公开入口重跑 US1–US7 与组合演练，按[阶段判据](quickstart.md#stages)执行 US8 五组，复核 `tests/test_matrix_host.lua`、`tests/test_entrypoint_theme.lua` 和 `tests/test_status_health.lua`。按 SC-008 核对新旧夹具各 3/3 种顺序、主题与帮助、2 秒内本次完整健康报告含末尾诊断、反向退出和跨客户端隔离。双端关闭后先查两项任务仍运行，再分别发布终态并验证独立到期。

<a name="cutover"></a>

**T044 同修订清单**　先以 T043 的实装结果核定键名。下列改动随同一个候选生效，候选复验使用公开调用。原基线可从 T004 独立重放。

| 范围 | 同步内容 |
| --- | --- |
| `lua/devon/init.lua`、`lua/devon/health.lua`、`lua/devon/types.lua` | 依[能力表](contracts/level2.md#features)核对 14 + 10 个稳定键、原 2 个实验键。保留旧等级合法请求及稳定能力至少一个完整等级的废弃预告。区分适配器可用与已启用。 |
| `lua/devon/preview.lua`、`lua/devon/render.lua`、`lua/devon/confirm.lua`、`lua/devon/tree.lua`、`lua/devon/text.lua`、`lua/devon/log.lua`、`lua/devon/layout.lua`、`lua/devon/status.lua` | 将内部已验路径接入公开构造和导出。核查新增方法可调用、表格与树的选择来源均能观察与退订、保留参数合法形状可用、非法输入拒绝、旧输入和旧函数接收方仍兼容。 |
| `.github/workflows/ci.yml` 与[研究 R8 列出的套件](research.md#r8--客户端夹具与版本断言分开保护) | 一起更新精确等级、键集、健康文字和冒烟断言。原预留项的负例在候选改为成对的合法与非法输入，其他既有回归保留。测试缺项只用替身。 |
| `doc/devon.txt` 与 T046 所列五对文档 | 同步示例、LuaCATS、能力发现、缺项回退和里程碑。仅说明候选真实支持的行为，验收和发布状态分别记录。 |

## 阶段 11 · 跨故事复核与证据

**前置**　T045 通过。按同一修订核对静态质量和 SC-009，分别列出本地、托管和外部环境的证据。

- [X] T046 [P] 只读核对 `doc/devon.txt`、`lua/devon/types.lua`，逐对比对 `README.md` / `README.zh-CN.md`、`CONTRIBUTING.md` / `CONTRIBUTING.zh-CN.md`、`docs/PRD.md` / `docs/PRD.zh-CN.md`、`docs/DESIGN.md` / `docs/DESIGN.zh-CN.md`、`docs/ROADMAP.md` / `docs/ROADMAP.zh-CN.md` 的段落、锚点、计数、接口及示例。仅在临时副本生成帮助索引。
- [X] T047 [P] 依据 `.specify/memory/constitution.md`、`.github/workflows/ci.yml` 与 `stylua.toml` 复核六原则、依赖方向、模块与高亮预算。执行 Lua 加载、StyLua、钩子与 `tests/run.sh` 的 `sh -n`、禁入路径、相对链接和锚点、UTF-8、末尾换行与 `git diff --check`。
- [X] T048 按 `specs/004-v02-preview-telemetry/quickstart.md` 在干净检出核对版本、修订与夹具，运行三版共 18 条命令。在同一受验修订逐项核对 35 组的[候选判据](quickstart.md#stages)、六档七尺寸、500 行写入与资源清理。分列九套、普通附着、`ui2` 加 `cmdheight=0`、网格、本地 PTY、独立及模拟宿主，复跑不重复计数。见[干净候选验收](#t048)。
- [X] T049 按 `.github/PULL_REQUEST_TEMPLATE.md` 单列真实 SSH 与双向字节、锁定修订的 azalea.nvim、hoopa-ring.nvim 独立及宿主内接入、macOS 校准的实测或缺口。记录环境、失败与同条件重跑，区分本地 PTY、模拟结果及生产接入。
- [X] T050 在后续获授权的交付流程中按 `specs/003-neovim-013-compatibility/contracts/qualification.md` 核对 PR 与合入后主干 CI 的实际检出。修订变化重跑 T046–T049，确认最终本地与主干推送证据同 SHA，按 SC-001 至 SC-009 汇总。进度只写开发检出。

## 依赖与执行顺序

下图中箭头表示完成后才能进入下一步。花括号表示所有分支均需完成。各故事内部按任务号推进，同一并行组全部完成再进入下一步。

```text
T001 → {T002, T003} → T004 → T005
T005 → US1 (T006–T012) → US2 (T013–T017)
T005 → US3 (T018–T023)
T005 → US4 (T024–T026)
T005 → US5 (T027–T030)
T005 → US6 (T031–T035)
T005 → US7 (T036–T040)
T005 → US8 契约对照 {T041, T042}
{T012, T017, T023, T026, T030, T035, T040, T041, T042}
     → T043 → T044 → T045 → {T046, T047} → T048 → T049 → T050
```

**跨故事协作**　US2 复用 US1 的显示。US3–US7 独立验收时只需本故事的数据与夹具。T041、T042 可提前准备，缺项替身不能替代 T043 的实际联合预验。跨故事演练集中到 T043。

<a name="parallel"></a>

### 并行示例

各行内任务可同时开展。跨行若改动相同文件则串行安排，尤其是 T008、T014、T019、T028、T032 共用的终端夹具与驱动，以及行引擎、布局、类型、网格、附着和宿主套件。共享文件的先后由实际排期确定，不要求先完成无关故事。

| 组别 | 前置 | 可同时开展的工作 | 汇合点 |
| --- | --- | --- | --- |
| 准备 | T001 | T002 发行包与环境、T003 旧夹具与分母 | T004 |
| US1 | T005 | T006 选择时序、T007 网格与借用、T008 按键与终端 | T009 |
| US2 | T012 | T013 授权与后端替身、T014 可见性与实际输入 | T015 |
| US3 | T005 | T018 数据与加载、T019 列与终端 | T020 |
| US4 | T005 | T024 排版边界、T025 纯度 | T026 |
| US5 | T005 | T027 解析与计数、T028 读者交互 | T029 |
| US6 | T005 | T031 几何与失败、T032 画面与按键 | T033 |
| US7 | T005 | T036 业务状态与故障、T037 附着显示与宿主 | T038 |
| US8 | T005 | T041 等级与能力预期、T042 客户端与回退 | T043 另等 US1–US7 |
| 复核 | T045 | T046 双语与帮助复核、T047 静态和宪法检查 | T048 |

### 实施策略

1. **首批 MVP**　只做 T001–T012，交付内部双窗格跟随的验收证据。无需真实守护进程、懒加载、确认框或三窗。下游仍用原有详情。
2. **逐项验收**　按 P1、P2 优先级安排各组。每项保留基线、正常及失败对照。独立验证通过只代表该项具备联合预验条件。
3. **整级复验**　T043 验证组合与原公开面，T044 一次切换，T045 从真实公开入口重验。任一承诺未通过就修复并复验，不宣告部分交付。T046–T050 按实际修订留证。

<a name="trace"></a>

## 需求、任务与验收追踪

| 故事 | 需求 | 任务 | [验收分组](quickstart.md#cases) | 成功标准 |
| --- | --- | --- | --- | --- |
| US1 | FR-001、FR-002、FR-003 | T006–T012 | P1–P3 · 6 组 | SC-001 |
| US2 | FR-004、FR-005、FR-006 | T013–T017 | C1、C2 · 5 组 | SC-002 |
| US3 | FR-007、FR-008、FR-009 | T018–T023 | T1–T3 · 4 组 | SC-003 |
| US4 | FR-010 | T024–T026 | K1 · 2 组 | SC-004 |
| US5 | FR-011 | T027–T030 | L1、L2 · 4 组 | SC-005 |
| US6 | FR-012、FR-013 | T031–T035 | Z1、Z2 · 4 组 | SC-006 |
| US7 | FR-014、FR-015 | T036–T040 | N1、N2 · 5 组 | SC-007 |
| US8 | FR-016、FR-017 | T041–T045 | A1、A2 · 5 组 | SC-008 |
| 全部 | FR-018 | T001–T005、T046–T050 | [四层矩阵与证据](quickstart.md#matrix) | SC-009 |

**[宪法检查](plan.md#constitution)**　I 原生与预算由 T025、T043、T047 核验。II 全局与终端隔离由 T008、T011、T037、T049 核验。III 增量与权属由 T005、T009–T011、T020–T023、T030 核验。IV 窗口和视觉由 T019、T024、T031–T035 核验。V 异步、输入和进度由 T013–T017、T027–T030、T036–T040 核验。VI 分层与增量演进由 T009–T012、T041–T047 核验。T046–T050 覆盖跨故事质量门槛，无例外申请。

<a name="local-checks"></a>

## 开发验证记录

**2026-12-19 · 本地开发检出**　分支 `feat/v0.2-planning`，基点 `edddb3b8d8ca78729a8a92ef063f3004d76e8c21`。该提交含[阶段 B 受验修订和后续兼容修复](research.md#r1--以哪一版为基准)。第 1 级客户端与 Base UI 原件逐字相同，Git 对象为 `dbbee4744013db881638daa376ff8dc1ccc12cb1`。旧 PTY 夹具也未改动。开发候选包含尚未提交的变更，不能用基点提交号证明候选已验收。

**环境**　Linux x86_64（WSL2），发行包与配套 runtime 按 [CI](../../.github/workflows/ci.yml) 校验。每条命令以 `unshare -rn` 隔离网络，分别使用临时 HOME、XDG 和日志目录。本地 PTY 使用 `TERM=xterm-256color`、`mouse=""`。开发矩阵从含新增文件的独立副本运行，比对运行前后的文件摘要。正式取证须重放[完整检出与命令检查](quickstart.md#matrix)。

| Neovim | Linux x86_64 发行包 SHA-256 |
| --- | --- |
| 0.12.0 | `160b69125defb16e60b283b69be112fd4850d67ac8f9a752328c20ad43ec34af` |
| 0.12.7 | `bb488a65a18b75c4bf35f128ac91b962eab845ba0e89685f33609b70f6090a12` |
| 0.13.0 | `c5729f72f4e1928b5a986237f6b9e0751471724734389c3d6110dab857a805a0` |

**切换过程**　干净基线、首批跟随预览和联合预验分别完成三版 18/18。首批按 SC-001 验证提交与失效、乱序、隐藏来源和远程滚动，公开查询仍拒绝新增能力。联合预验从内部入口验证十项行为，随后再跑三版公开第 1 级与组合演练，共 6/6。切换后删除内部构造入口，公开候选的正例直接使用第 2 级接口。等级不足与逐键缺失只由隔离替身构造。

**失败与修复**　确认预演首轮附着实测发现缩放后目标名滚出选择窗。现恢复首行并核对可见范围。首次公开候选 15/18，三版无头套件均检出重排期间外部关闭新分屏时误报内部错误，以及帮助缺少迁移记录提示。修正关闭识别并补回说明。额外回归覆盖预演被自动命令改写、计时器提前唤醒、树折叠后在通知中立即重开、快速事件中的加载、摘要非法文本与样式、进度丢失回执时配置重入。保留原断言，失败与复验分别计数。

**外部验证**　未提供真实 SSH 会话和远端测试环境，未测上下行字节。未提供锁定修订的 azalea.nvim 和 hoopa-ring.nvim 运行环境，独立及宿主内的真实下游联调均未验证。当前环境无法校准 macOS。以上由相应宿主、客户端和平台维护者在目标环境复验。无 PR、合入后推送 CI 或发布记录。原始日志仅留本地，正式交付时须按 [003 的取证约定](../003-neovim-013-compatibility/contracts/qualification.md)另行匹配最终提交。

### 实现复审

**2026-12-19 · 本地工作区**　按 004 的八个故事复核，并与 002 的公开入口及 003 的确认结算规则对照。以下场景均已加入回归测试。

- 跟随与遥测核对同一数据表原地修改后重提、快速事件回包复用、绘制失败、隐藏恢复、借用切换重入及按键归还。树加载在实际接纳时重查隐藏分支冲突，摘要输出不再与输入共享高亮数组。
- 确认核对空白文档和文件、窗体移出可用区、名称被折叠或截断、回包解析期间再次刷新，以及最终成员查询返回非法值。失败的刷新不得留下未经核验的文案，展示或计时失败不得批准。
- 日志核对暂停抢在排队绘制之前、恢复后立即再暂停、重挂及截断半行继续接收输入。布局核对嵌套缩放、宿主重定向焦点、通知抛错及关闭 `equalalways` 后还原宿主尺寸。
- 进度核对失败回执与后续发布交错、切换接收方后的迟到交付，以及宿主在 `setup()` 高亮回调中发布的第 1 级行为。新增客户端夹具通过公开选择快照、窗口内容和选择事件验证交互。

**缩放用例的时序**　复审中有一轮矩阵为 17/18。0.12.0 双浮窗往返缩放时，测试在初始视口的 `WinScrolled` 送达之前就请求缩屏。将两项操作放在同一批 RPC 中可复现，Neovim 在 Devon 首次观察前已改动两个首行。测试现先验证两窗初始首行 32、67 都已呈现，再逐次验证往返后的几何、选中 ID 和首行。原超时及断言不变，三版各重复 12 次均通过。此项验证已呈现的阅读位置，不承诺恢复从未向插件交付的中间状态。

### 公开候选复验

**修复后结果**　以[分层矩阵](quickstart.md#matrix)的 6 条命令分别验证 3 版，共 18/18，退出码均为 0。下表每行对应一个样本的一层。九套中复跑的网格与宿主结果不重复计数。35 组需求场景的分母见[追踪表](#trace)，与进程数、用例数分开统计。

| 版本 | 验证层 | 本地开发结果 |
| --- | --- | --- |
| 0.12.0 | 离线与附着 | 九套 9/9，普通附着通过，ui2 与 cmdheight=0 通过 |
| 0.12.0 | 实验网格 | 原五组、单格往返、跟随、遥测列与缩放通过 |
| 0.12.0 | 本地 PTY | 原 22/22，兼容 5/5，新增 12/12 |
| 0.12.0 | 独立与模拟宿主 | 原夹具 3/3，新增夹具 3/3，两个退出顺序均通过 |
| 0.12.7 | 离线与附着 | 九套 9/9，普通附着通过，ui2 与 cmdheight=0 通过 |
| 0.12.7 | 实验网格 | 原五组、单格往返、跟随、遥测列与缩放通过 |
| 0.12.7 | 本地 PTY | 原 22/22，兼容 5/5，新增 12/12 |
| 0.12.7 | 独立与模拟宿主 | 原夹具 3/3，新增夹具 3/3，两个退出顺序均通过 |
| 0.13.0 | 离线与附着 | 九套 9/9，普通附着通过，ui2 与 cmdheight=0 通过 |
| 0.13.0 | 实验网格 | 原五组、单格往返、跟随、遥测列与缩放通过 |
| 0.13.0 | 本地 PTY | 原 22/22，兼容 5/5，新增 12/12 |
| 0.13.0 | 独立与模拟宿主 | 原夹具 3/3，新增夹具 3/3，两个退出顺序均通过 |

**核对范围**　六档七尺寸，500 行写入对照，13 个临时帮助主题，24 个稳定键与 2 个实验键，按客户端清理及独立任务到期。三版分别完成 Lua 加载、CI 冒烟和设计示例。五对双语文档、类型声明、链接与锚点、UTF-8、末尾换行、StyLua 2.1.0、钩子及运行脚本语法、路径和空白检查通过。

<a name="t048"></a>

### T048 · 干净候选验收

**2026-12-20 08:01–08:09（北京时间）**　从开发分支预先记录候选提交 `30c461aa20e7a94b1560df10eec18d26d93cf86e`，在独立检出按[阶段 B 矩阵](quickstart.md#matrix)执行。运行前后均匹配该 SHA，含未跟踪文件的工作树状态均为空，148 个受控文件的摘要一致。Linux x86_64，发行包摘要与上表一致，使用配套 runtime。网络隔离、静态检查及原夹具一致性检查通过。18 条正式命令首次全部退出 0，无信号中断或超时。

| Neovim | 无头套件 | 普通附着 | `ui2` + `cmdheight=0` | 实验网格 | 本地 PTY（原 / 兼容 / 新增） | 独立及模拟宿主（旧 / 新） | 候选场景 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0.12.0 | 9/9 | 通过 | 通过 | 通过 | 22/22、5/5、12/12 | 3/3、3/3 | 35/35 |
| 0.12.7 | 9/9 | 通过 | 通过 | 通过 | 22/22、5/5、12/12 | 3/3、3/3 | 35/35 |
| 0.13.0 | 9/9 | 通过 | 通过 | 通过 | 22/22、5/5、12/12 | 3/3、3/3 | 35/35 |

验证覆盖六档七尺寸、500 行无变化及仅高亮变更零正文写入、独立资源清理、两种退出顺序及公开等级 2 的 24 个稳定键和 2 个实验键。每版另行复跑的 112 个具名用例与 10 个补充探针全部通过，未改受验文件。复跑和补充探针均不计入正式矩阵。逐组结果、命令和原始输出按候选 SHA 留在仓库外。

**验收边界**　仅本地候选通过。T049 所列真实 SSH、macOS 与实际下游接入仍未验证。后续合入验收见 [T050](#t050)。更换交付 SHA 后须独立重验。

## Phase 12: Convergence

- [X] T051 **CRITICAL** 让树懒加载的请求与结果在文本锁外交付，以独立单调令牌保护分支，覆盖 `on_lines`、快速事件、折叠和销毁期间的旧回包 per Constitution V、FR-009、T022 (contradicts)
- [X] T052 **CRITICAL** 在首屏、等待到期、选择与最终提交核验预演正文实际可读，防止完全折叠或遮蔽时批准，保留正常翻页和借用设置 per FR-004、FR-005、US2/AC1–2、SC-002 (contradicts)
- [X] T053 校验隐藏来源与目标的布局归属及原缓冲已提交正文，覆盖 40×12 下表格、树的同布局补读、跨布局和外部改写反例 per FR-002、US1/AC5、SC-001 (partial)
- [X] T054 归还最后一个借用文件窗口时保护文件上次光标标记，验证跟随和确认的滚动、切换及关闭路径 per FR-003、US1/AC6、SC-001 (partial)
- [X] T055 在确认预演退订或关闭时完全释放文件监听，验证后续编辑不再触发旧回调，仍能即时拒绝变更后的文件 per SC-009、FR-004、T015 (partial)
- [X] T056 保持快速恢复后再次暂停的正文冻结，覆盖重复 ready、错误提示往返、再恢复和容量上限 per FR-011、US5/AC3、SC-005 (contradicts)
- [X] T057 在嵌套分屏放大、还原和销毁时保持相邻无关分屏的几何与可用区域，覆盖两种 equalalways 设置 per FR-012、FR-013、US6/AC1、T033–T035 (partial)
- [X] T058 处理宿主抑制 Progress 事件时的未交付终态，在后续显式操作完成原显示的收尾，逐版验证重启和停用无残留 per FR-014、US7/AC4、SC-007 (partial)
- [X] T059 处理选择来源在订阅中同步销毁的情况，确保退订一次、无映射或挂载残留，接任者能立即使用目标 per FR-001、US1/AC1、T011 (partial)
- [X] T060 在日志 PTY 场景以真实导航键回看，核对暂停恢复前后阅读位置及另一窗口追尾 per US5/AC4、T028 (partial)

## Phase 13: Convergence

- [X] T061 **CRITICAL** 在预演首次展示、等待到期、选中和提交时拒绝被上层浮窗遮蔽的正文或选择，覆盖遮挡、隐藏、移开和不相交对照 per FR-004、FR-005、T052 (contradicts)
- [X] T062 **CRITICAL** 拒绝把借用正文或确认内容覆盖成不同文字的装饰，验证不修改宿主标记且普通高亮可用 per US2/AC1、SC-002、T052 (contradicts)
- [X] T063 防止解析懒加载子项期间重入删除或折叠后旧回复恢复分支，保留并发有效更新 per FR-009、US3/AC2、SC-003、T051 (contradicts)
- [X] T064 在隐藏来源被宿主改写后撤下已交付详情，覆盖表格、树、正常重挂与不重复取数 per FR-002、US1/AC5、T053 (partial)
- [X] T065 在布局反侧有连续邻窗时保护每条分隔位置，覆盖放大、还原和销毁及两侧对照 per FR-013、US6/AC1、SC-006、T057 (partial)
- [X] T066 将订阅时同步发出的读取合并到挂载后的首读，保持同步销毁与撤销语义，验证首屏和单次退订 per FR-001、US1/AC1、T059 (partial)

## Phase 14: Convergence

- [X] T067 在 Neovim 0.12 上按分隔线位置恢复连续邻窗，避免相邻分屏宽度不足时丢列，验证反向切分、两侧放大、还原、销毁和后台页焦点 per FR-013、US6/AC1、US6/AC3、SC-006、T065 (partial)

<a name="t050"></a>

## T050 · PR #8 合入验收

2026-12-20，[PR #8](https://github.com/poryatlas/devon.nvim/pull/8) 从 `edddb3b8d8ca78729a8a92ef063f3004d76e8c21` 合入分支头 `048d425a947a7f36a5bc66a9e002521fc59d4fde` 的变更。[PR CI](https://github.com/poryatlas/devon.nvim/actions/runs/50558406587) 检出临时合并提交 `85c180d6f59416a65021616f613c48852d9387d0`，4/4 通过。压缩合入后，[主干推送 CI](https://github.com/poryatlas/devon.nvim/actions/runs/50559749367) 在 `5b5bad7291e556431603f155976f2a86c95e937a` 上通过 4/4。PR 的 `verify` 日志开头被截断，推送原始日志下载返回 403，缺失的检出行由事件 SHA 与各作业的检出相等断言核实。

同一主干提交在 Linux x86_64 干净检出中按[验收矩阵](quickstart.md#matrix)隔离网络复验。Neovim `0.12.0`、`0.12.7`、`0.13.0` 每版 SC-001 至 SC-008 依次通过 6/6、5/5、4/4、2/2、4/4、4/4、5/5、5/5，共 35/35 组。SC-009 每版 6/6 条命令退出码为 0，合计 18/18。

- 每版无头 9/9，覆盖六档七尺寸、普通附着输入和 `ui2` 搭配 `cmdheight = 0`。实验网格快照与单格往返通过。
- 每版本地 PTY 通过 22 + 5 + 12 组。第 1 级和第 2 级客户端夹具分别通过独立、宿主先、客户端先三种顺序，各 3/3。
- 真实 SSH 双向流量、锁定修订的 azalea.nvim、hoopa-ring.nvim 独立及宿主内接入与 macOS 校准未测。此记录仅覆盖上述提交，后续发布提交须重新验收。
