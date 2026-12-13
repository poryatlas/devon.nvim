---
description: "规格 003 的分故事实施与验证清单，覆盖 Neovim 0.13 修复、五版过渡和两条正式支持线"
---

# Tasks: Neovim 0.13 兼容修复、全面回归与支持线滚动

**输入**　[规格 003](spec.md) · [实施计划](plan.md) · [研究 R1–R9](research.md) · [数据模型](data-model.md) · [验收指南](quickstart.md)

**契约**　[确认与按键](contracts/interaction.md) · [窗口与尺寸](contracts/windows.md) · [宿主与演进](contracts/host.md) · [资格与追踪](contracts/qualification.md)

**交付范围**　US1 至 US5 为 P1，US6 为 P2。阶段 A 维持 0.11.0 底线及 0.11.x、0.12.x 正式支持线。A 通过记录已发布、独立治理修订在 `main` 生效且已纳入 B 基点后才能实施 B。B 验收通过且发布该提交的结论后正式支持 0.12.x、0.13.x。两阶段都要完成。下文 Phase 1–9 是工作顺序。

## 格式与路径

- 编号按建议执行顺序排列。`[P]` 只表示在文末所列的同组任务中可并行。`[USn]` 对应[用户故事](spec.md#user-scenarios--testing-mandatory)。每项完成时记录验证结果。在开发检出勾选 `tasks.md`，按[验收检出与进度记录](contracts/qualification.md#验收检出与进度记录)另用独立干净检出核对受验提交。合入后的勾选归入后续主题分支，只引用原提交的资格。
- 文件路径相对仓库根。设计资料在 `specs/003-neovim-013-compatibility/`。字段链接采用数据模型的原表行或条目名及其属性名，指向该组约束所在章节。字段名用于追踪设计，无需为此新增公开字段。
- **先测后改**　每个故事先在修复前运行新增用例，保留首次失败、正常对照和修复后的同条件结果。已有行为符合契约时保留通过的对照及证据，按需修正对应模块。保留原有断言和测试分母。不得用更换快照、全局静默事件或宽松计数掩盖失败。
- **独立验证**　在[隔离环境](quickstart.md#运行本地矩阵)中用 `NVIM_BIN="$bin" sh tests/run.sh` 后接本故事的一个或多个套件路径。单独运行附着 UI 和 PTY。其他故事尚有基线失败时，分开记录已覆盖、失败和未执行的场景，整套仍按实际退出码报告。

## Phase 1: 准备开发与验证环境

**目标**　固定未修改的第 1 级对照、工具和可复现的命令。

- [X] T001 按 `AGENTS.md` 先读 `CONTRIBUTING.md`、`docs/PRD.md`、`docs/DESIGN.md`、`docs/ROADMAP.md` 和 `.specify/memory/constitution.md`，核对主题分支、HEAD、工作区和暂存区，按 `specs/003-neovim-013-compatibility/plan.md` 确认 A 的边界。保存 `78bba658f044a5e92e723da65f62178da1071ff2` 的基点标识和当前差异清单。
- [X] T002 [P] 依据 `.github/workflows/ci.yml` 和 `specs/003-neovim-013-compatibility/research.md` 的 R9 核对五版 Linux x86_64 发行包的来源、摘要、可执行文件和配套运行时，验证 StyLua 2.1.0、Python 3、PTY、`timeout`、`unshare -rn` 可用。
- [X] T003 [P] 清点 `tests/run.sh` 的九套入口、`tests/test_testing_grid_preview.lua` 的五组画面和 `tests/run_pty.py` 的原有 22 项。将 `tests/fixture_level1_console.lua` 与 T001 基点逐字比较，锁定三个加载模式所用的同一份样例。

**检查点**　环境和基点可复核。旧候选补丁与旧临时目录均不作为输入。

## Phase 2: 建立各故事共用的验证基础

**目标**　先记录原版，再让测试共用真实输入和缩放驱动。完成本阶段后才开始故事实现。

- [X] T004 从开发检出读取 `specs/003-neovim-013-compatibility/quickstart.md`，以 T001 原始提交为期望值，在该基点独立干净检出运行 A 的 24 行检查。原版已知失败按实际退出码归档，完整复现和记录差异即可完成基点采集。按[推进规则.原版对照](data-model.md#4-资格与政策)将[一次记录.阶段、一次记录.源码修订、一次记录.工作树状态、一次记录.构建来源、一次记录.系统环境、一次记录.精确版本、一次记录.验证层、一次记录.场景](data-model.md#4-资格与政策)写入仓库外的每次运行记录，隔离各版本的用户目录与网络。
- [X] T005 对照 `specs/003-neovim-013-compatibility/contracts/qualification.md` 为基点及后续运行保存[一次记录.命令、一次记录.预期、一次记录.实际、一次记录.退出码、一次记录.证据位置、一次记录.未执行原因、一次记录.采集时间](data-model.md#4-资格与政策)。逐项定位 0.13.0 的五套失败，分列画面与测试助手。若宿主驱动提前退出，按 `tests/test_matrix_host.lua` 的子进程参数逐模式单跑，单独记录与[研究基线](research.md#证据边界)的差异。
- [X] T006 从 `tests/test_ui2_driver.lua` 抽取 `tests/helpers/attached_ui.lua`，复用子进程、RPC、网格、真实输入与缩放、有限等待、异常终止和资源回收。原驱动保留专有的 `ui2` 启用与断言，测试助手不进入运行时。
- [X] T007 在 `tests/test_ui2_driver.lua` 保留独立命令入口，验证 `tests/helpers/attached_ui.lua` 在五版普通附着下均能收发按键、观察刷新并在超时后退出。另跑四版 `ui2`，对照提取前结果，保证 0.11.0 的普通路径不加载 `vim._core.ui2`。

**检查点**　基点结果可追溯，驱动拆分未改变原验证含义，五版普通附着可用。

---

## Phase 3: User Story 1 · 只确认仍然有效的操作 (Priority: P1) · MVP

**目标**　FR-001、FR-002。按[确认契约](contracts/interaction.md#确认结果的生效点)处理界面清理和最终查询期间的撤销、多个请求的重入及分发后的外部退订。

**独立验收**　US1.1–US1.4，SC-001。用真实按键选择确认，在开窗、界面清理、最终查询、首个结果事件内及交付后退订时分别撤销。生效前失效的请求均为否，持续有效的主动确认为真。结果、关闭和完成各一次且一致。

### 先写回归

- [X] T008 [P] [US1] 在 `tests/test_prompt_confirm.lua` 使用 `tests/helpers/attached_ui.lua` 的真实输入覆盖直接回车、选择后更新、旧按键及 `BufWinEnter`、`WinClosed`、焦点恢复时的令牌撤销、直接取消、同客户端关闭、所属窗丢失。对照正常内部关闭和首个结果后的迟到撤销。
- [X] T009 [P] [US1] 在 `tests/test_render_buf_guard.lua` 覆盖数据已接受但画面尚未更新、监听器重入、来源销毁、通知期间删除重建和解除观察，断言同一目标的后注册观察者不会漏掉短暂删除。
- [X] T010 [P] [US1] 在 `tests/test_table_tree.lua` 组合在籍更新、删除重建、折叠再展开、隐藏即取消和只依赖外部令牌的过滤，对照表格与树的成员、可见性和已提交选择。
- [X] T011 [US1] 在 `tests/test_prompt_confirm.lua` 新增双请求绑定同一 ID、首个取消回调重建并尝试确认另一个时两者均取消的测试。按[确认契约](contracts/interaction.md#确认结果的生效点)用真实按键覆盖外部成员查询撤销令牌、令牌查询删除并通知后重建目标仍返回未撤销、递归查询、合并通知配独立撤销、正常在籍更新及查询抛错。另测交付后退订触发撤销、删除重建、同客户端 `close_all` 和连续抛错，核对旧结果不变和首错。在 `done` 中打开新句柄，分别验证旧回调无效、显式清理仍关闭同客户端新句柄且保留其他客户端。记录 T008–T011 修复前结果。

### 实施与验收

- [X] T012 [US1] 在 `lua/devon/render.lua` 按[模型.已接受数据、模型.已提交画面、模型.items_by_id、模型.visible_ids](data-model.md#1-确认请求与目标有效性)增加活动目标观察。在模型接受和销毁入口先标记所有受影响的观察，再通知可重入监听者。按[目标观察.ID、目标观察.隐藏策略、目标观察.是否已失效、目标观察.释放凭据](data-model.md#1-确认请求与目标有效性)释放记录，保留原私有查询与订阅接口。
- [X] T013 [US1] 在 `lua/devon/confirm.lua` 按[请求.阶段、请求.所属窗口、请求.客户端、目标观察.行来源、目标观察.稳定 ID、目标观察.取消令牌](data-model.md#1-确认请求与目标有效性)提前登记请求与观察。在创建失败、快速事件和仅提供既有查询及通知的来源上验证撤销与回收。保留注册、内置观察及外部模型与令牌订阅直至最终判定。外部模型通知仅复核成员和隐藏策略，递归时无法判定即取消。
- [X] T014 [US1] 在 `lua/devon/confirm.lua` 将候选选择、界面清理与结果提交分开。先查成员再查令牌，期间记录双向重入造成的失效。无法完成授权查询则取消并保留错误。按[请求.当前选择、请求.请求展示版本、请求.实际展示版本、请求.失效原因、请求.终态、终态.布尔结果](data-model.md#1-确认请求与目标有效性)及[状态转换](data-model.md#状态转换)复核，冻结结果、停用授权回调、解除内部观察及注册，立即保护调用 `lua/devon/guard.lua` 的既有分发。分发返回或抛错后同步逐一退订，先移出待办再各调用一次。收尾后传播首错，保留文本锁外投递和幂等清理。
- [X] T015 [US1] 五版重跑 `tests/test_prompt_confirm.lua`、`tests/test_render_buf_guard.lua`、`tests/test_table_tree.lua` 和[撤销操作](quickstart.md#1-关闭期间取消)。对已成功构造的请求核对外部授权退订晚于完成回调、各退订仅执行一次、事件次序、首个错误、焦点、注册和观察释放，验证保留参数仍拒绝，`doc/devon.txt` 仍要求由后端在执行前校验。

**检查点**　T015 可单独验收第一个增量。结果已经发出后，其他监听者不得翻转结论。

## Phase 4: User Story 2 · 在控制台和普通编辑窗口中保留原生按键 (Priority: P1)

**目标**　FR-003、FR-004。按[按键契约](contracts/interaction.md#按键的有效范围)区分借用、展示、显式配置与临时接管。

**独立验收**　US2.1–US2.3，SC-002。普通窗和两个借用窗共用文件。无接管时实际键入 `qa`、`?` 和适用的 `q=`。有用户映射时对照挂载前行为。显式 `q` 只在命中窗关闭一次。检查其他窗口、卸载后输入及所有配置下的 `?`，不允许误改原文、误关、误入插入或等待。

### 先写回归

- [X] T016 [P] [US2] 在 `tests/test_win_chrome_actions_layout.lua` 通过 `tests/helpers/attached_ui.lua` 增加同文件多窗、跨页、角色重绑和提示接管测试。原挂载换绑与 `BufEnter` 重定向用例只在调用处加 `close_keys = { "q" }`，保留映射转移、两次关闭各一次回调及回收断言。另用省略配置走同一路径，借用后 `qa` 应录制且不关闭。分开验证默认键、显式 `q`、单独帮助键、禁用配置、冲突失败及展示窗保留的关闭行为。同一前缀分窗验证，显式 `q` 只在命中窗关闭一次，未命中和卸载后对照挂载前输入。
- [X] T017 [P] [US2] 在 `tests/test_table_tree.lua` 用真实输入选择共享缓冲区中的不同业务行，核对窗口订阅优先级、显式缓冲级动作、逆序卸载和焦点返回后的原有选择。
- [X] T018 [P] [US2] 在 `tests/fixture_pty.lua` 和 `tests/run_pty.py` 新增宏录制、反向搜索、适用版本跟随及显式关闭场景。无用户重映射及相关显式动作时要求原生 `qa` 和适用的 `q=`，显式 `q` 命中时仅要求关闭。捕获 `RecordingEnter`、`InsertEnter`、寄存器内容、等待状态与修改计数，另列原 22 项结果。
- [X] T019 [US2] 在 `tests/test_win_chrome_actions_layout.lua` 覆盖同缓冲换窗、非嵌套回调重定向、同键多模式、局部与全局映射、递归与表达式、特殊键、计数和寄存器。中途换键并乱序退出，保留修复前的首键误投证据。按[按键契约](contracts/interaction.md#按键的有效范围)测试动作、帮助和关闭键的 `?`、`?x`、等价写法及合法 `g?`。按[同文件按键](quickstart.md#2-同文件按键)从唯一匹配下方分别搜索、选择和复制，核对落点、选区、复制内容、原映射与动作次数。

### 实施与验收

- [X] T020 [US2] 在 `lua/devon/actions.lua` 分开存储订阅和当前映射。按[按键槽.缓冲区、按键槽.展开后的原生模式、按键槽.规范化按键、按键槽.窗口 ID、按键槽.当前物理映射、按键槽.回调身份、按键槽.原局部映射、按键槽.等价键、按键槽.nowait、按键槽.代次](data-model.md#2-视图几何和按键)预检冲突，模式展开及键码规范化后对 `n`、`x`、`o` 中以 `?` 开头的映射整批拒绝，安装失败只回滚本轮取得的映射。
- [X] T021 [US2] 在 `lua/devon/actions.lua` 依据[映射生命期.无订阅、映射生命期.已订阅但挂起、映射生命期.当前窗口命中并安装、映射生命期.离开后恢复或被用户替换、映射生命期.最后一个订阅退出后释放](data-model.md#2-视图几何和按键)处理 `WinEnter`、`BufEnter`、解绑、关闭与缓冲释放。对漏事件的首键按 [R2](research.md#r2--映射随当前窗口的实际订阅生效)交回原生解析，文本锁外复核动作上下文。排除重复编码、吞键和递归重入。
- [X] T022 [US2] 在 `lua/devon/layout.lua` 和 `lua/devon/actions.lua` 根据[归属.窗格、归属.窗口、归属.缓冲区、归属.代次、归属.权属](data-model.md#2-视图几何和按键)区分默认、禁用和显式 `close_keys`、`help_key`。在重绑和归还时重判真实角色，将动作、帮助和关闭键统一交给 T020 预检，禁止遮蔽 `?` 前缀、绑定 `<leader>` 或给借用代码施加焦点配色。
- [X] T023 [US2] 在 `lua/devon/layout.lua` 与 `lua/devon/prompt.lua` 按[映射生命期.提示框临时接管](data-model.md#2-视图几何和按键)处理接管、取消和原窗消失。用 `tests/test_prompt_confirm.lua` 验证嵌入提示退出只结束提示，用户后改的映射仍在。
- [X] T024 [US2] 五版执行 `tests/test_win_chrome_actions_layout.lua`、`tests/test_table_tree.lua`、`tests/test_prompt_confirm.lua` 和 `tests/run_pty.py`。按[同文件操作](quickstart.md#2-同文件按键)对照无布局会话，逐模式核验 T016–T019，包括三种搜索模式的 `?x<CR>` 输入、换绑与重定向下的默认和显式 `q`、用户映射未丢失、未重放或吞掉首键。

**检查点**　默认借用不改变编辑输入，显式动作只有在命中配置上下文时生效。

---

## Phase 5: User Story 3 · 切换标签页和改变可用空间时保留工作位置 (Priority: P1)

**目标**　FR-005、FR-006、FR-007。布局、独立浮窗和分屏共用[目标页的空间计算](contracts/windows.md#目标页事件与责任)，各自承担正确的重排职责。

**独立验收**　US3.1–US3.6，SC-003。只更改占行选项即可切换方向，后台仅改标题的浮窗保留 23 行。真实缩放和合成通知均保留无关窗口、用户焦点与工作位置。差异刷新失败不留半个布局。

### 先写回归

- [X] T025 [P] [US3] 在 `tests/test_win_chrome_actions_layout.lua` 补齐[窗口对照](contracts/windows.md#必须保留的对照)中 80×22 的两种占行序列、标签页和分屏数变化、只改后台页高度、跨页仅改标题、`update({})` 与后台即时补开详情。比较配置、实测内径、附着画面、选中项与窗口 ID。
- [X] T026 [P] [US3] 在 `tests/test_ui2_driver.lua` 附着 `ui2` 并设置 `cmdheight=0`，输入占三行的命令，80×22 调至 81×22 再退出。分别核对真实占行、覆盖模式、零回差与默认回差在 22 和 24 行的恢复。
- [X] T027 [P] [US3] 在 `tests/test_entrypoint_theme.lua` 为 `style_geometry` 增加显式受限的 3×3 和 1×1 可用区对照，分开验证物理尺寸是否可设、设置失败后恢复、保留边框和退为无边框。覆盖相对锚点、显式目标页与存活窗口冲突。
- [X] T028 [P] [US3] 在 `tests/fixture_pty.lua` 与 `tests/run_pty.py` 追加键盘驱动的隐藏、缩放与恢复场景，核对方向、焦点、选中业务行和回看位置。用终端真实调整尺寸，保留无鼠标和无剪贴板查询检查。
- [X] T029 [US3] 在 `tests/test_win_chrome_actions_layout.lua` 对照[单轴分屏](contracts/windows.md#单轴分屏)做四向三窗扩缩、固定尺寸、嵌套及空间不足测试。验证 22→25 列和 7→10 行的空间取自相邻宿主，另一轴与无关窗不变，0.13 不出现弃用提示。
- [X] T030 [US3] 在 `tests/test_win_chrome_actions_layout.lua` 区分自然缩放和静默改尺寸后的定向 `WinResized`。补测无关窗、`:only`、内部关闭、重绑、销毁及 `DiffUpdated` 限制下的同步失败、有效延后与失效丢弃，记录两种资源基线。

### 实施与验收

- [X] T031 [US3] 在 `lua/devon/style.lua` 提取无监听的目标页测量，按[几何输入.标签页、几何输入.屏幕行列、几何输入.命令行占行、几何输入.两栏实际可见性、几何输入.布局模式、几何输入.分屏分配、几何输入.锚点、几何输入.用户显式约束](data-model.md#2-视图几何和按键)选择读取作用域。核实旧版状态栏实际占行，区分未知与零。
- [X] T032 [US3] 在 `lua/devon/layout.lua` 接入共享测量，按[归属.布局、归属.标签页、归属.命名窗格、几何输入.页内采样、几何输入.最近应用结果](data-model.md#2-视图几何和按键)在初始化、离页和回页复核。让后台页利用最新屏幕尺寸，未知时延后不可信的写入。
- [X] T033 [US3] 在 `lua/devon/win.lua` 为独立浮窗按[归属.独立浮窗、几何输出.可用矩形、几何输出.各窗格位置、几何输出.内径、几何输出.实际窗口 ID](data-model.md#2-视图几何和按键)实现归属检测与回页原窗校正。覆盖标题更新和换页，避免对布局已分配区域重复扣行。
- [X] T034 [US3] 在 `lua/devon/layout.lua` 合并两类缩放、`OptionSet`、窗口和标签页变化、`CmdlineLeave` 后的复测。按[几何输出.方向、几何输出.边框退化、几何输出.结构窗口提示、失效与恢复.待复核、失效与恢复.旧代次、失效与恢复.重排责任方](data-model.md#2-视图几何和按键)维护回差、结构变化、内部关闭与过期待办，核实 `lua/devon/chrome.lua` 的一行结构窗口提示。
- [X] T035 [US3] 在 `lua/devon/win.lua` 的 `resize_split` 中根据实际父框与共享分隔线选择宿主。按四向契约在 0.13 使用 `nvim_win_resize` 的固定边与未改轴参数，旧版走可用的轴向接口。无合法共享边界时保持原分配。
- [X] T036 [US3] 在 `tests/test_entrypoint_theme.lua`、`tests/test_table_tree.lua` 适配设宽接口，按实际尺寸结果保留窄屏断言。在 `tests/test_win_chrome_actions_layout.lua` 仅对受控准备步骤屏蔽原生中间事件，保持自然事件和原有方向断言有效。
- [X] T037 [US3] 核对 `lua/devon/win.lua` 和 `lua/devon/layout.lua` 的打开失败路径，按 T030 修复残留、错关或焦点异常。分别对比打开前与构造前状态，保留原错误、同步返回和仅在适用场景处理 `E444` 的边界。
- [X] T038 [US3] 在 `doc/devon.txt` 写入 T030 验证过的[差异刷新用法](contracts/windows.md#差异更新与失败清理)，用 `vim.schedule` 延后并复核请求和目标，说明过期时丢弃、调用方释放句柄的方法。
- [X] T039 [US3] 五版复跑 `tests/test_win_chrome_actions_layout.lua`、`tests/test_entrypoint_theme.lua`、`tests/test_table_tree.lua` 及 `tests/run_pty.py`，四版跑 `tests/test_ui2_driver.lua`。对照[真实空间操作](quickstart.md#3-可用空间和后台浮窗)及六档布局，检查重排次数、焦点归还、回页内径和无残留。

**检查点**　真实与受控缩放分别有证据。单改标题、无关窗口变化和已销毁对象的迟到事件不干扰当前编辑。

---

## Phase 6: User Story 4 · 升级后继续读写控制台并获得可信的诊断 (Priority: P1)

**目标**　FR-008、FR-009、FR-010、FR-011、FR-012、FR-013。按[宿主契约](contracts/host.md)保留第 1 级客户端行为，补齐当前阶段的诊断和使用说明。

**独立验收**　US4.1–US4.5，SC-004。原样例在独立、宿主优先和客户端优先三种模式下通过。分别检查原生标题和窗栏的字面量、结构化进度与状态栏文字。反复检查正文、标记、视口、提示、日志、进度、帮助及健康报告。只清理客户端 A 时，其他客户端和用户文件保持完整。

### 先写回归

- [X] T040 [P] [US4] 在 `tests/test_entrypoint_theme.lua` 覆盖 `require`、能力查询、格式化和状态读取的纯度，首次高亮和显式配置、三种覆盖形式、21 个语义高亮、16 色回退及运行时图标宽度变化。
- [X] T041 [P] [US4] 在 `tests/test_render_buf_guard.lua` 扩充混合中英泰文、半角假名、组合字、制表与控制字节用例。核对 UTF-8 区间、500 行无变化与焦点切换零写入、单行及仅高亮时的命名标记和无关行。在 `tests/test_win_chrome_actions_layout.lua` 用非空 `HOME` 和同一串 `~/repo $HOME 50%` 对照原生标题文本块及指定目标窗求值的 `winbar`。宽时原样显示，窄时按格裁剪，均不展开或重复转义。
- [X] T042 [P] [US4] 在 `tests/test_table_tree.lua` 检查同缓冲双视口、窄宽度、排序过滤和折叠后的业务选择、真实搜索复制与徽标文字。在借用、出借、乱序卸载时核查文本、窗口选项和销毁权。
- [X] T043 [P] [US4] 在 `tests/test_log.lua` 覆盖两位读者回看与跟随、显示行数、排队字节和未换行片段同时受限、首写前关闭撤销记录，以及停止、销毁和新实例接管后的迟到追加。
- [X] T044 [P] [US4] 在 `tests/test_prompt_confirm.lua` 覆盖同批粘贴与回车、补全接受、取消、文本锁外回调、失效请求与焦点恢复，验证嵌套弹窗和提示销毁后不会二次提交。
- [X] T045 [P] [US4] 在 `tests/test_status_health.lua` 覆盖不同来源复用键、快照突变、快速事件、终态重入、WARN 转发、默认 3 秒和立即过期、100 毫秒节流。相同键与文本分别发布缺省、0、100，通过 `status_items()` 与 `progress_sink` 核对原值、运行状态和 `done=false`。按[发布时间](contracts/host.md#进度和显示)验证 `updated_at` 为单调时钟整数毫秒，逐次比对接收方与读取值。覆盖同毫秒并列、跨毫秒、快速事件延迟投递和旧快照。另用实际状态栏求值器验证换行、计数、窄宽度及两种用法的字面百分号。
- [X] T046 [P] [US4] 在 `tests/test_matrix_host.lua` 构造连续切换字宽后的两份报告，捕获空报告、复用旧报告、半写入、配置项之后的警告变化、窗口或缓冲区被换、关闭和超时。让三个加载模式都能报告各自的错误，避免首次失败遮住其余结果。
- [X] T047 [P] [US4] 在 `tests/fixture_pty.lua`、`tests/run_pty.py` 复核并补齐真实同批粘贴与回车、补全、取消、恢复焦点和纯键盘复制，对照原 22 项并明确记录新增项。
- [X] T048 [US4] 在 `tests/test_matrix_host.lua` 增加临时帮助索引的 11 个主题跳转和双客户端会话对照。只对 A 调用 `close_all({ client = "example-a" })`，B 保留。预先发布两个客户端的不同完整键，分别核对关闭窗格、解除订阅和 `close_all` 后进度及保留期均不变。另测清理失败时宿主可决定是否继续保存。在干净进程只载入本次生成的会话，比较普通文件、B 的窗口和 A 的临时名称及分屏残留。
- [X] T049 [US4] 在 `tests/test_status_health.lua` 先断言 A 的版本诊断、14 项稳定与 2 项实验能力、保留参数拒绝和帮助示例。用受控输入与真实运行分别核对[支持边界](contracts/host.md#健康报告和支持状态)，保留修复前结果。

### 实施与验收

- [X] T050 [US4] 在 `tests/test_matrix_host.lua` 的 `health_report` 实现[健康报告验收流程](data-model.md#健康报告验收流程)。记录环境、旧报告和期望，锁定本次窗口及缓冲区。最多等待 2 秒，确认本次重写、文件类型、不可修改状态、标题和配置项，再核对全文及配置项之后的诊断。区分失效、超时和内容不符，输出最后观察值，只清理本次创建的报告。
- [X] T051 [US4] 在 `lua/devon/health.lua` 建立私有版本判定并呈现阶段 A 的[政策快照.阶段、政策快照.最低版本、政策快照.目标支持线、政策快照.固定验证版本、政策快照.附着界面适用集合](data-model.md#4-资格与政策)。按[健康报告.运行版本、健康报告.能力清单、健康报告.配置摘要、健康报告.诊断明细](data-model.md#3-进度诊断与临时尺寸)同步输出，保留原标题和诊断顺序，按[判定表](contracts/host.md#健康报告和支持状态)独立判断最低要求、目标线和样本归属，不断言验收结论，验证检查不改变用户配置。
- [X] T052 [US4] 根据 T040–T042 在 `lua/devon/text.lua`、`lua/devon/render.lua` 和 `lua/devon/chrome.lua` 核对并修正字宽、零格与一格预算、标题字面量、增量写入和标记恢复。检查 `lua/devon/theme.lua` 的惰性初始化及用户设置优先级。
- [X] T053 [US4] 在 `lua/devon/buf.lua`、`lua/devon/render.lua`、`lua/devon/table.lua` 与 `lua/devon/tree.lua` 按[归属.业务选择、归属.滚动位置、归属.权属](data-model.md#2-视图几何和按键)核对并修复共享缓冲区最窄窗口排版、换绑和卸载行为。保留 0.13 仍需要的命名标记位置恢复。
- [X] T054 [US4] 对照 T043、T044、T047，在 `lua/devon/log.lua` 和 `lua/devon/prompt.lua` 防止迟到写入与重复提交，验证 `lua/devon/guard.lua` 的请求代次和快速事件调度。保留三项日志上限、独立回看及原生补全行为。
- [X] T055 [US4] 在 `lua/devon/status.lua` 核对并按 T045 修复[进度项.key、进度项.发布代次、进度项.文本、进度项.等级、进度项.可选状态、进度项.百分比、进度项.标题、进度项.来源、进度项.完成标志、进度项.updated_at、进度项.保留期限](data-model.md#3-进度诊断与临时尺寸)的校验、替换和到期顺序。发布时采集非递减的单调时钟整数毫秒，同毫秒仍按发布次序排序。保留缺省和零的区别，禁止仅凭 100% 设置完成标志。保留无键消息委托、终态提示、同键重入和状态变化事件。
- [X] T056 [US4] 在 `lua/devon/init.lua`、`lua/devon/status.lua` 落实[对外快照.条目副本、对外快照.最近更新项优先、对外快照.updated_at、对外快照.原生消息标识](data-model.md#3-进度诊断与临时尺寸)与只读查询边界。同代次时间戳在读取和投递时保持不变。核验接收方改写快照不会污染内部条目，按 T048 检查 `close_all` 的客户端隔离及失败传播，确保窗格与订阅释放不缩短进程内进度的寿命。
- [X] T057 [US4] 同步 `lua/devon/types.lua` 和 `doc/devon.txt` 的第 1 级签名、外部来源逐次通知与撤销责任、授权退订顺序、按键迁移与搜索前缀、进度键前缀和发布时间单位、状态栏表达式与格式串、按客户端清理会话的示例。区分 `toggle_zoom`、`has_children`、`mark_stale`、预览确认与已交付能力，保留 `root` 等参数的拒绝说明。
- [X] T058 [US4] 用 `tests/run.sh` 定向复跑 T040–T049 涉及的套件与 `tests/run_pty.py`，确认 `tests/fixture_level1_console.lua` 与基点一致且三种模式逐一通过。按[诊断与宿主](quickstart.md#4-诊断与宿主)复核标题与窗栏、进度快照与状态栏文字、连续读取、帮助跳转和独立会话载入。

**检查点**　第 1 级样例无需修改。会话测试只证明选择性清理与保存结果，不据此承诺恢复客户端业务状态。

---

## Phase 7: User Story 5 · 用可复查的证据判断是否可以升级 (Priority: P1)

**目标**　FR-014、FR-015、FR-016、FR-017、FR-018、FR-019。按[实验尺寸契约](contracts/windows.md#实验尺寸助手)修复受控缩放，按[资格契约](contracts/qualification.md#四层验证)区分产品行为、测试干扰和环境缺失。

**独立验收**　US5.1–US5.3，SC-005、SC-006。80×24 → 90×26 → 80×24 静默零通知，开启时两次完整通知。核验同值写入的可观察边界及异常恢复。无投递但资源未释放仍判失败。用失败与缺失记录检验报告不会误报通过。两阶段的最终资格分别由 Phase 8、9 复核。

### 先写回归

- [X] T059 [P] [US5] 在 `tests/test_testing_grid_preview.lua` 记录真实 `VimResized` 的时序和两维实测值，覆盖 `notify=false`、开启通知、嵌套、回调多返回值含空值、进入通知失败、回调失败和恢复通知失败。新增[极窄网格往返](contracts/windows.md#极窄网格往返)独立用例，实测 3×3 → 1×1 → 3×3 可用区中同窗的正文、八个边框格、焦点与销毁后画面。保留原五组快照。
- [X] T060 [P] [US5] 在 `tests/test_log.lua` 增加 `vim.wait` 原生计时器与日志刷新同轮发生的对照，断言一批一次刷新、空闲不重启、销毁后不追加，分别注入重复刷新、空闲重启、无投递但未关闭和迟到追加，各自必须失败。
- [X] T061 [P] [US5] 在 `tests/test_entrypoint_theme.lua` 固定状态栏后记录加载和首次应用前后的监听差值，另在默认状态栏下复现首次显示的原生监听。保留纯查询及首次注册的总数断言，验证重复注册即使尚未触发也能单独检出。
- [X] T062 [P] [US5] 在 `tests/test_matrix_host.lua` 核对六档尺寸及超宽双样本、`notermguicolors`、`ambiwidth=double` 和两种图标回退。将每种加载顺序的布局结果与健康报告结果分开标识。
- [X] T063 [US5] 在 `tests/test_testing_grid_preview.lua` 测试命令行高 4 时调至 40×3、高 12 时调至 40×12，另测 40×2 和 3×3，覆盖回调与通知中的主动写值、同页嵌套、正常和异常退出、关闭原页、部分设置失败与首个错误。对允许和拒绝的尺寸分别记录实际结果。从 4 夹紧到 1 时，未写、可观察地再写 1、屏蔽事件再写 1 应分别恢复为 4、1、4。另测可容纳不同值时屏蔽事件后改值仍保留。
- [X] T064 [US5] 在 `tests/test_testing_grid_preview.lua` 给快速事件、超时和排队清理加入无关原生活动对照，核对自身异步及检查句柄、超时后未投递和异常后测试包装已归还。分别注入句柄未关闭但无回调及已关闭后仍投递，均须检出。保留加载时总句柄断言。
- [X] T065 [US5] 按 `specs/003-neovim-013-compatibility/contracts/qualification.md` 用 T004 的记录和隔离副本演练失败、缺版、重复计数、漏跑加载模式、过期修订、误用临时合并提交、分支头和实际检出不同、期望提交不符、任务勾选造成的工作树差异、不适用行、B 合入后失败或结论未发布。对照 `.github/workflows/ci.yml` 列明 A 尚缺的版本、附着行和报告项。

### 实施与验收

- [X] T066 [US5] 在 `lua/devon/testing.lua` 的 `with_size` 中按[尺寸调用.原页、尺寸调用.原屏幕、尺寸调用.原命令行高度、尺寸调用.请求与实测尺寸、尺寸调用.通知策略](data-model.md#3-进度诊断与临时尺寸)用一次 `noautocmd set` 设置两维，核验后按策略发出完整通知并等待排队任务收尾，保留输入校验和回调返回值。
- [X] T067 [US5] 在 `lua/devon/testing.lua` 以调用层次维护[尺寸调用.自动夹紧值、尺寸调用.调用方写入标记、尺寸调用.首个错误](data-model.md#3-进度诊断与临时尺寸)，为原页临时观察 `OptionSet cmdheight`。排除助手自身写入，保留内层对同页的可观察改动。先恢复两维，存活原页观察到写入或实测偏离夹紧值则保留有效选择，否则恢复原值。最后发送恢复通知，保留处理器所设值。所有出口解除观察，逐项重跑 T059、T063。
- [X] T068 [US5] 在 `tests/test_testing_grid_preview.lua`、`tests/test_log.lua`、`tests/test_entrypoint_theme.lua` 分开追踪自有句柄、关闭状态与监听注册。T060、T061、T064 任一真实泄漏、重复注册或刷新、空闲重启、迟到投递均须独立修复，按归属检查 `lua/devon/testing.lua`、`lua/devon/log.lua` 和 `lua/devon/theme.lua`。复跑各反例与原生活动对照，保留纯度断言。
- [X] T069 [US5] 在 `doc/devon.txt` 说明实验助手与真实缩放的差异，记录调用方屏蔽事件且重写相同值时按未修改恢复原值的限制。对照 `tests/test_testing_grid_preview.lua` 复跑 T059，若出现实际画面偏差，按归属修复 `lua/devon/style.lua`、`lua/devon/win.lua` 或 `lua/devon/chrome.lua`，重跑 T059，记录受影响的共享文件供 T072 复测。单列原五组画面、新增极窄网格往返、宽字与组合字和尺寸恢复结果。
- [X] T070 [US5] 依据 [R9](research.md#r9--验证矩阵和治理分界) 扩展 `.github/workflows/ci.yml` 的固定版本和摘要，保留 0.11.0、0.12.0、0.12.6，追加 0.12.7、0.13.0。各版隔离运行纯加载、九套含新增回归和 PTY，三个 0.12 与 0.13.0 运行真实附着 `ui2`。保留下载校验和静态检查，逐版记录错误，某一版本失败时仍须让整体检查失败。各检出任务记录 `git rev-parse HEAD`，关联[一次记录.触发事件、一次记录.目标基点、一次记录.来源分支头、一次记录.运行链接](data-model.md#4-资格与政策)。推送事件记录前后修订。
- [X] T071 [US5] 在 `.github/PULL_REQUEST_TEMPLATE.md` 补齐 A 的四层记录、版本与修订、原有与新增用例各自的总数、直接证据和不可用原因。按[托管验证与修订匹配](contracts/qualification.md#托管验证与修订匹配)区分合并请求、主分支推送和实际检出。对照 T065 逐类复核，分别保留本地与托管结果以及失败后的重跑记录。
- [X] T072 [US5] 依 `specs/003-neovim-013-compatibility/quickstart.md` 在固定试跑提交的独立干净检出中按五版试跑 `tests/run.sh`、网格、宿主、附着和 PTY，核实 T059–T071 的独立结果及 24 行归类。在同一试跑提交核对 T027、T039、T059 的几何、窗口与实际网格结果，含 T069 涉及的共享文件。将 US1–US4 的原故障、正常对照和同条件复测逐项配对，未完成项保留待验状态。

**检查点**　六档为 40×12、60×20、80×24、70×55、120×40、超宽 220×65 与 320×80。网格和宿主的单跑用于定位，不能重复计入九套。此处的试跑可与相同修订的 A 验收共用原始结果。

---

## Phase 8: User Story 6 · 明确支持版本和后续功能的兼容边界 (Priority: P2)

**目标**　FR-020、FR-021、FR-022、FR-023、FR-024。使[版本诊断](contracts/host.md#健康报告和支持状态)、五组英中文档、治理、验证版本和[未来验收约束](contracts/host.md#只写入相应里程碑的验收条件)一致。

**独立验收**　US6.1–US6.3，SC-006、SC-007、SC-008。对每阶段分别检查低于底线、最低版、矩阵内外补丁、未来版、预发布版、开发版及未知构建。逐项核对正式支持、实测证据、升级路径及未交付能力。B 的实施以 T084 为前提，资格须在 T095 确认。

### 先验证当前声明与未来边界

- [X] T073 [P] [US6] 在 `tests/test_status_health.lua` 按[版本判定表](contracts/host.md#健康报告和支持状态)覆盖 A 栏，含底线同号预发布、`0.12.0-rc1`、`0.13.0-dev`、未知构建和未来正式版。逐行断言诊断等级及矩阵身份。验证运行版本、最低版本、支持线、固定样本和迁移提示分别可辨，避免把受控值计入实测。
- [X] T074 [P] [US6] 对照 `specs/003-neovim-013-compatibility/contracts/host.md`、`lua/devon/types.lua`、`doc/devon.txt` 和 `docs/ROADMAP.md` 检查第 1 级能力、保留参数与未来里程碑，列明双语缺项、已过时的托管状态和进度退场冲突，留作修改前对照。

### 同步阶段 A 并取得五版资格

- [X] T075 [P] [US6] 更新 `README.md`、`README.zh-CN.md`，在两版 `#readme-platforms` 下同步增加未发布的兼容性与迁移说明。列明现行底线、五版过渡定位、第 1 级能力、默认借用键及恢复显式 `q` 或禁用的迁移示例。说明如何查找合并请求的交付记录、双客户端进度键、百分号与保存会话的宿主责任。
- [X] T076 [P] [US6] 更新 `CONTRIBUTING.md`、`CONTRIBUTING.zh-CN.md` 的五版命令、四版附着、六档布局、离线要求和四层报告、独立验收检出及合入后任务进度记录方法，区分原有场景、新增项与真实外部环境。
- [X] T077 [P] [US6] 同步 `docs/PRD.md`、`docs/PRD.zh-CN.md` 的当前交互与兼容要求，引入 FR-022 至 FR-024 各能力的进入条件和可观察结果。标明预览、缩放、按需加载、原生进度及工作台各自所属里程碑。
- [X] T078 [P] [US6] 同步 `docs/DESIGN.md`、`docs/DESIGN.zh-CN.md` 的 LuaCATS、窗口归属、关闭生效点、进度与会话示例。写明第 2 级首次订阅、同 ID 更新、模型先于画面、A→B→A、重挂、删除重建、刷新禁用、树折叠及缩进超过 40% 的验收。
- [X] T079 [P] [US6] 同步 `docs/ROADMAP.md`、`docs/ROADMAP.zh-CN.md` 的历史托管事实及 FR-022 至 FR-024 验收。覆盖原生进度单向选择、缺省与零、100% 仍运行、取消请求、消息 ID、重复展示和失败回退，列出缩放嵌套、日志暂停、窄屏键值、候选池、工作台和稳定版的独立条件。
- [X] T080 [US6] 依据 `specs/003-neovim-013-compatibility/contracts/host.md` 处理 T073、T074 揭示的 `lua/devon/health.lua` 和 `doc/devon.txt` 声明偏差，复跑 `tests/test_status_health.lua`。逐项核对双语 PRD、DESIGN、ROADMAP 的里程碑与验收条件，含具名消费方承诺、原生多光标、表头与分区、列定位、共享代码与诊断、空提交与取消、重启、跨平台及至少两个外部客户端有无宿主的实测要求。尚未生效的政策标明提案状态。
- [X] T081 [US6] 在 A 候选修订的独立干净检出执行 `specs/003-neovim-013-compatibility/quickstart.md` 的静态检查和 `DEVON_PHASE=A` 矩阵及手工对照，核对期望提交号和实际检出。按 `.github/PULL_REQUEST_TEMPLATE.md` 汇总四层结果、全部新增用例和外部环境缺口。核实五版各 9/9、六档、原五组网格与新增极窄往返、22/22、3/3，另有适用的附着 4/4。
- [X] T082 [US6] 按[托管验证与修订匹配](contracts/qualification.md#托管验证与修订匹配)核对 A 面向 `main` 的合并请求和合入后 `push` 的 `.github/workflows/ci.yml` 五版结果。留存运行链接、实际检出、命令和各版结果。最终修订与 T081 不同则重跑 T081。仅在最终修订一致且通过时确认[推进规则.A 本地五版及托管结果齐备](data-model.md#4-资格与政策)。按[推进规则.发布 A 通过记录、一次记录.结论链接](data-model.md#4-资格与政策)由获授权维护者在 A 合并请求发布交付结论并保存可固定的完整提交号。缺证、失败或未发布阻断 T083，不得借用历史结果。
  - [阶段 A 验收结论](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863)已发布，可固定到 [`316cf0793f2a32bcbb6b05014eefa8dcf56a957f`](https://github.com/poryatlas/devon.nvim/commit/316cf0793f2a32bcbb6b05014eefa8dcf56a957f)。

### 独立治理修订和有条件的阶段 B

- [X] T083 [US6] A 通过后，在独立主题分支按[治理程序](../../.specify/memory/constitution.md#governance)修订 `.specify/memory/constitution.md`，同一合并请求同步 `AGENTS.md`、`.github/PULL_REQUEST_TEMPLATE.md` 及 T075–T079 五组双语资料。明确[政策快照.正式支持线、政策快照.规则修订、政策快照.生效状态、推进规则.正式治理修订生效](data-model.md#4-资格与政策)、语义版本依据、授权实施 B 的条件和 B 通过记录发布前仍以 A 已验收提交履行承诺的规则。只退役 0.11 专用适配，保留第 1 级 MRU、快照和过期。提交前移除临时影响报告。
  - 本项记录同一分支中的修订提案与配套资料。宪法 `1.0.2` → `2.0.0` 按主版本修订，因为原则 I 的强制平台条件改为分阶段生效，且不再允许随上游发版自动移除第 1 级进度存储。审批、合入、生效和 B 基点另由 T084 核实。
- [X] T084 [US6] 核对治理合并请求和 `main` 实际合入的 `.specify/memory/constitution.md`。记录审批、正式版本、合入修订与生效依据，逐项验证冲突已消除、配套同步且生效条件满足。用 `git merge-base --is-ancestor` 确认 B 主题分支基点包含该修订。仅批准、未生效或任一核对失败均维持 A，禁止开始 T085–T095。
  - [治理 PR #4](https://github.com/poryatlas/devon.nvim/pull/4) 经维护者授权的独立 AI 审查通过后合入 [`13f2036deed0e46f2f28cc4a45df97d288326bbf`](https://github.com/poryatlas/devon.nvim/commit/13f2036deed0e46f2f28cc4a45df97d288326bbf)。[合并前](https://github.com/poryatlas/devon.nvim/actions/runs/48958576155)和[合入后](https://github.com/poryatlas/devon.nvim/actions/runs/48960406020)六项检查均通过。已核实合入条文、配套资料和冲突消除情况，宪法 `2.0.0` 生效。B 分支以该提交为基点，祖先检查通过。
- [X] T085 [US6] T084 全部满足后，先在 `tests/test_status_health.lua`、`tests/test_matrix_host.lua` 设置 B 的预期，验证 0.11 固定 A 与升级指引、0.12.0 底线、0.12.6 在目标线内但不属固定样本、0.12.7 和 0.13.0 的矩阵身份。按[判定表](contracts/host.md#健康报告和支持状态)对照 B 栏全部等级，验证最低版预发布、开发版、未知构建及同名任务代次，先记录与 A 实现的差异。
- [X] T086 [US6] 在 `lua/devon/health.lua`、`lua/devon/types.lua`、`doc/devon.txt` 呈现 B 修订的运行底线、目标支持线、样本和迁移说明，明确资格另查交付记录，保留第 1 级接口。复测低版本错误、固定 A 的指引、矩阵外范围提示和未知构建处理，避免将任何未实测构建写成通过。
- [X] T087 [US6] 审核 `lua/devon/style.lua`、`lua/devon/win.lua`、`lua/devon/render.lua` 与 `lua/devon/status.lua` 的旧版适配。仅移除证明确属 0.11 专用的路径，保留 0.12.0 所需的 `buffer`、旧版分屏与目标页测量、命名标记恢复及第 1 级进度行为。对照 `tests/test_entrypoint_theme.lua` 的版本分支。
- [X] T088 [US6] 对照已生效的 `.specify/memory/constitution.md` 和 `AGENTS.md`，将 `.github/PULL_REQUEST_TEMPLATE.md` 与 T075–T079 五组英中资料切换到 B 的验收要求。复核最低版本、支持线、主矩阵、附着条件及进度政策。在双语 README 的 `#readme-platforms` 未发布说明写明 A 的完整提交号与结论链接、如何查找 B 合并请求的通过记录、0.11 固定 A 或升级的路径、0.12.6 抽样变化、第 1 级承诺及正式生效条件。保留 A 和历史规格事实。
- [X] T089 [US6] 将 `.github/workflows/ci.yml` 主矩阵切为 0.12.0、0.12.7、0.13.0，三版全跑 `ui2` 和各自的离线及终端检查。核对发行包摘要、运行时配套、工作流标题、选择条件和实际运行分支。保留 T070 的修订记录与失败判定。
- [X] T090 [US6] 按 `specs/003-neovim-013-compatibility/contracts/qualification.md` 对 A 存档和 B 当前修订逐项复查 T073–T089。运行 `tests/test_status_health.lua` 与 `tests/test_matrix_host.lua`，核对诊断、治理、文档、能力及未来条件的一致性，逐项比对两版 README 未发布说明与支持边界，复查 T065 的未发布和失败场景均指向 A，确认历史结果未改写。

**检查点**　A 的证据、治理生效记录及 B 的候选说明分别可查。B 的最终资格取决于下阶段在同一最终修订取得的结果。

---

## Phase 9: 最终复核与交付证据

**目标**　以同一 B 修订复查静态约束、三版资格和所有成功标准。

- [X] T091 [P] 按 `.github/workflows/ci.yml` 与 `stylua.toml` 运行全量 Lua 格式和加载检查、`tests/run.sh` 及三个 Git 钩子的 `sh -n`、路径和仓库规定的静态检查。按工作流用空树对照整个受验提交检查空白，再核对实际差异及新增文件的 UTF-8、末尾换行和空白。
- [X] T092 [P] 对照 `AGENTS.md`、`.specify/memory/constitution.md` 和 `docs/DESIGN.md` 复核下表六项原则。对 T075–T079 五对文档逐章核对显式锚点、签名、数量、版本和里程碑，验证全部 Markdown 相对链接及标题锚点。
- [X] T093 在 B 候选修订的独立干净检出按 `specs/003-neovim-013-compatibility/quickstart.md` 执行 `DEVON_PHASE=B` 的 15 行命令与手工对照。按[推进规则.B 三版在新修订上重验](data-model.md#4-资格与政策)核对三版各 9/9、六档、原五组画面与新增极窄网格往返、22/22、3/3 加载、新增用例及附着 3/3，复查原样例未改。
- [X] T094 按[托管验证与修订匹配](contracts/qualification.md#托管验证与修订匹配)核实 `.github/workflows/ci.yml` 在 B 合并请求和合入后 `main` 推送的三版结果。最终检出修订变化时重跑 T091–T093。依据 `.github/PULL_REQUEST_TEMPLATE.md` 分列本地 PTY、真实 SSH 与双向字节、模拟宿主与锁定版 azalea.nvim、外部客户端、macOS 校准。两阶段有条件项目均记录实测或缺失原因及所属里程碑。
  - [阶段 B 合并请求 #5](https://github.com/poryatlas/devon.nvim/pull/5) 的[合并前 CI](https://github.com/poryatlas/devon.nvim/actions/runs/48964684783/attempts/1)和[合入后 CI](https://github.com/poryatlas/devon.nvim/actions/runs/48964892776/attempts/1)各通过 4/4 项。已分别核对临时合并提交和最终提交的实际检出。变基后在最终提交重跑 T091–T093，本地矩阵 15/15 通过。
- [X] T095 用 `specs/003-neovim-013-compatibility/spec.md` 和 `specs/003-neovim-013-compatibility/contracts/qualification.md` 对照下表、A 与 B 的四层证据及治理记录，复核 SC-001 至 SC-008。按[推进规则.同步对外发布支持结论、一次记录.结论链接](data-model.md#4-资格与政策)核对两版 README 平台章节的未发布说明，取得授权后按[交付契约](contracts/qualification.md#交付记录与支持生效)在 B 合并请求发布通过记录，列明最终完整提交号、支持范围、迁移与未验项目。仅发布后切换正式支持。未通过或未发布则不勾选，继续指向 A。
  - 2026-12-12，SC-001 至 SC-008 复核通过。已在合并请求讨论区发布并核实[阶段 B 验收结论](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813)，对应 [`30edc9549392b65a5d8a929d266154f3eabe6fd3`](https://github.com/poryatlas/devon.nvim/commit/30edc9549392b65a5d8a929d266154f3eabe6fd3)。正式支持线切换至 `0.12.x` 和 `0.13.x`。本次进度更新仅引用该交付记录。

**检查点**　只在对应阶段的规定检查通过后确认资格。选择新交付提交时独立取证，后续进度记录不改变原交付资格，旧记录按原修订保留。清单不决定发版、标签或发布日期。

## 依赖关系与执行顺序

```text
准备 T001–T003 → 共同基础 T004–T007
                  ├─ US1 T008–T015  确认
                  ├─ US2 T016–T024  按键
                  ├─ US3 T025–T039  窗口
                  ├─ US4 T040–T058  客户端
                  └─ US5 T059–T071  测试助手与资格工具
五路结果齐备 → T072 五版合验 → US6 T073–T080 阶段 A 的声明
  → T081–T082 阶段 A 资格 → T083–T084 独立治理修订生效并验证基点
  → T085–T090 阶段 B 切换 → T091–T095 最终复核
```

- 每个故事内先完成回归组，再按编号推进实现与独立检查。并行组内互不依赖，整组结束后执行下一项。US1–US4 互不依赖产品改动。US5 的 T059–T071 可从共同基础开始，优先排查会干扰后续验证的助手问题。
- 共享文件串行修改。US1 与 US4 共同使用行引擎及确认套件，US2、US3 和 US4 的 T041 共用窗口测试套件，US2–US4 共用 PTY，US3–US5 共用部分基础与宿主测试。T069 触及样式、窗口或窗栏模块时与 US3、US4 串行修改，在 T072 汇合复测。并行前确定文件归属，合并改动后复测所有受影响故事。
- T072 等待 T015、T024、T039、T058 和 T071。T082 通过后才能推进 T083–T084，T084 完成后才能开始 T085。A、治理修订和 B 各用独立合并请求。外部操作遵循当次授权范围。T093、T094 分别取得 B 的本地和托管证据，按实际检出提交核对。

### 并行执行示例

| 范围 | 起点 | 同组可并行的工作 |
| --- | --- | --- |
| 准备 | T001 | T002 核对工具，T003 清点原有测试。 |
| US1 | T007 | T008 对话框，T009 行模型，T010 表格与树。 |
| US2 | T007 | T016 窗口键位，T017 选择上下文，T018 终端输入。 |
| US3 | T007 | T025 目标页，T026 命令界面，T027 退化边框，T028 真实缩放。 |
| US4 | T007 | T040–T047 分别处理主题、渲染和标题、数据视图、日志、提示、进度、宿主及终端。 |
| US5 | T007 | T059–T062 分别处理通知、计时器、首次监听和布局矩阵。 |
| US6 | T072 | T073 版本测试与 T074 声明核对。两项完成后 T075–T079 各负责一组英中资料。 |
| 最终复核 | T090 | T091 自动化静态检查与 T092 设计及文档审查。 |

## 实施策略

**最小可验收增量**　T001–T015。验证直到首个结果事件前都能取消，覆盖最终查询中的双向重入，分发后退订不能翻转结果。有效确认应成功，两个请求不能绕过彼此的失效判定。该增量不改变支持政策。

**逐步交付**　接入按键、窗口、客户端和验证工具，每个故事保留故障前后对照。A 与 B 都按[资格契约](contracts/qualification.md#证据何时有效)单独记录。v0.2.0、候选池、工作台与 v1.0.0 本轮只交付可验证的里程碑要求。

### 成功标准与复核入口

| 成功标准 | 场景与要求 | 主要验收任务 |
| --- | --- | --- |
| SC-001 | US1.1–US1.4，FR-001、FR-002 | T008–T015 |
| SC-002 | US2.1–US2.3，FR-003、FR-004 | T016–T024、T075 |
| SC-003 | US3.1–US3.6，FR-005、FR-006、FR-007 | T025–T039、T062 |
| SC-004 | US4.1–US4.5，FR-008、FR-009、FR-010、FR-011、FR-012、FR-013 | T040–T058、T073–T074 |
| SC-005 | US5.1–US5.2，FR-014、FR-015 | T004–T005、T027、T030、T036、T046、T050、T059–T069、T072 |
| SC-006 | US5.3，FR-016、FR-017、FR-018、FR-019 | T001–T007、T039、T041、T058、T062、T065、T069–T072、T081–T082、T089、T091、T093–T095 |
| SC-007 | US6.1–US6.2，FR-020、FR-021 | T049–T051、T057、T073–T090、T092、T095 |
| SC-008 | US6.3，FR-022、FR-023、FR-024 | T074–T080、T090、T092、T095 |

### 宪法与质量检查

| [宪法](../../.specify/memory/constitution.md) | 执行检查 |
| --- | --- |
| I 原生内核与预算 | T040、T052、T091。零第三方运行时依赖，无顶层 `plugin/`，不新增公开模块。保持 21 个语义高亮、24 上限及稳定版 20 个公共模块预算。惰性主题、局部自动命令 `buffer` 且不与 `pattern` 混用。 |
| II 全局界面与终端隔离 | T016–T024、T028、T047。全局边框、鼠标、剪贴板与输入、选择、通知保持原样。运行时不联网、轮询或启动子进程。 |
| III 真实文本与权属 | T009–T012、T041–T042、T052–T053。增量渲染、业务标识、命名标记和三种权属独立验证。 |
| IV 多分辨率与窗口稳定 | T025–T039、T062。核对显式边框优先级、`zindex < 100`、焦点与双缩放监听，逐项排查[六类反模式](../../docs/DESIGN.md#anti-patterns)。 |
| V 交互和异步安全 | T008–T015、T043–T045、T054–T056。同步构造、撤销时序、粘贴、日志限制及纯状态读取均有对照。 |
| VI 分层与演进 | T012–T014、T031–T035、T074–T090。依赖只向下，保留第 1 级和至少一个完整能力等级的废弃窗口。候选项须有具名消费方承诺。 |

按[贡献指南](../../CONTRIBUTING.md)和[仓库规则](../../AGENTS.md)执行洁净室 MIT 开发。提交前复核作者、提交者和有效邮箱规则，使用 Conventional Commits，禁止强推、改动已发布标签或在主分支或分离 HEAD 上提交。保持日志、会话、临时工具和生成的帮助索引在 Git 之外。

## Phase 10: Convergence

- [X] T096 CRITICAL [US1] 在 `tests/test_prompt_confirm.lua` 增加同步逐次通知的外部来源双请求回归。两个请求绑定同一来源和 ID，删除目标后在首个取消回调中重建同名目标并对第二个请求输入 `l<CR>`，两者都须恰好完成一次且返回 `false`。修复 `lua/devon/confirm.lua` 的外部观察，在交付任一结果前按来源、ID 和隐藏策略使同批受影响的旧请求全部失效。对照正常更新、仅折叠、新请求、不同来源同 ID 与退订顺序，保留内置行引擎的预先失效语义。依据宪法 V、FR-001、FR-002、US1/AC4、SC-001、T011–T014 (contradicts)
- [X] T097 CRITICAL [US2] 在 `lua/devon/actions.lua` 修复同一缓冲区从普通窗经非嵌套自动命令切回订阅窗时首键未按活动窗口分发的问题。在 `tests/test_win_chrome_actions_layout.lua` 用真实附着输入覆盖两个方向。先正常切到普通窗并等待映射挂起，再由非嵌套 `User` 回调切回显式配置 `close_keys = { "q" }` 的借用窗格，首个 `q` 须只关闭一次。未命中、默认借用及卸载后仍保留原生录制、搜索、跟随和用户映射，后续换绑不能覆盖用户修改。依据宪法 IV、FR-003、FR-004、US2/AC3、SC-002、T019–T022 (partial)
- [X] T098 [US3] 修复 `lua/devon/layout.lua` 与 `lua/devon/win.lua` 对已打开双分屏的整组尺寸和内部共享分隔线调整，核对计划与实际内径，避免把错误尺寸记作稳定值。在 `tests/test_win_chrome_actions_layout.lua` 通过真实附着界面将默认双分屏从 120×40 调至 160×40、200×40 再回到 120×40。两窗应由各 36 列恢复至各 36 列，首窗不得缩至 1 列。覆盖 `equalalways` 开关、固定轴、窗口身份、焦点、业务选择和视口。依据 FR-005、FR-006、US3/AC5、SC-003、T034–T035 (partial)
- [X] T099 [US3] 修复 `lua/devon/style.lua` 与 `lua/devon/win.lua` 在 0.12 跨页 `nvim_win_call` 内误把前台 `cmdheight` 当作目标页有效采样的问题。在 `tests/test_win_chrome_actions_layout.lua` 使用 80×24、无两栏、目标页命令行高 1 和前台页高 6，对照直接更新与借目标页普通窗只改浮窗标题，覆盖显式和推断归属。配置高度和切回时实测内径均须为 23 行，不得先缩至 18 行再异步修正，前台焦点保持不变。依据 FR-005、US3/AC3、SC-003、T031、T033 (partial)
- [X] T100 [US4] 在 `lua/devon/render.lua` 和 `lua/devon/chrome.lua` 处理窗口尺寸不变时 `ambiwidth` 与 `setcellwidths()` 改变及还原后的排版失效，合并刷新已挂载的表、树、原生标题与窗栏，无需调用方重发模型或标题，不引入轮询或逐帧回调。在 `tests/test_table_tree.lua` 和 `tests/test_win_chrome_actions_layout.lua` 用 8 格宽及歧义字符 `·` 验证实际格数、截断、恢复、未改行标记和独立视口，未变化时正文零写入。依据 FR-008、US4/AC1、SC-004、T040–T042、T052–T053 (partial)
- [X] T101 [US3] 在 `lua/devon/win.lua` 统一相对浮窗打开和 `WinResized` 过滤时对零值锚窗的解析，跟踪打开时确定的真实窗口。在 `tests/test_win_chrome_actions_layout.lua` 对照 `relative = "win"` 下的 `owner_win = 0`、`anchor = 0`、显式窗口号和省略锚点。以真实分屏调整验证满宽浮窗随锚窗从 80 列变为 40 列再到 70 列，另测高度和无关窗口变化，保持原窗口与焦点。依据 FR-005、US3/AC5、SC-003、T033 (partial)
- [X] T102 [US4] 按 `lua/devon/actions.lua` 的实际行为，在 `lua/devon/types.lua`、`docs/DESIGN.md`、`docs/DESIGN.zh-CN.md` 和 `doc/devon.txt` 同步说明 `DevonActionsHandle:open_help()` 打开成功返回 `DevonWin`，无可用空间时返回 `nil`。在 `tests/test_win_chrome_actions_layout.lua` 和 `tests/test_status_health.lua` 对照可用高度 0 与 6，验证两类返回值、失败清理及帮助签名。依据 FR-013、SC-007、T057、T092 (contradicts)

## Phase 11: Convergence

- [X] T103 CRITICAL [US1] 在 `tests/test_prompt_confirm.lua` 用真实附着输入让同一外部来源的两个请求分别绑定 x、y。一次删除两者并同步逐个通知，在 x 的取消回调中重建两者，给旧 y 输入 `l<CR>`。修复 `lua/devon/confirm.lua`，在交付首个结果前按当次变更核对同源各旧绑定的成员及隐藏策略，避免只使同 ID 请求失效。两个旧请求均须恰好完成一次且返回 `false`，保留退订顺序和首错。对照只删 x、隐藏策略不同、通知次序相反、重建后新请求、不同来源及查询重入。依据宪法 V、FR-001、FR-002、US1/AC4、SC-001、计划实施步骤 3、T011–T014、T096 (contradicts)
- [X] T104 CRITICAL [US2] 在 `tests/test_win_chrome_actions_layout.lua` 让普通窗口与借用代码窗格显示同一缓冲区，仅在代码窗格注册插入模式动作 `j`。切回普通窗并确认动作挂起，用插入映射 `<F4>` 触发非嵌套 `User` 切回代码窗，通过一次真实 `nvim_input` 发送 `i<F4>j<Esc>`。修复 `lua/devon/actions.lua` 在同批输入间没有空闲或光标事件时的首键分发，命中动作一次且不写入正文。对照分批送键、普通切换、反向切出、用户映射与卸载，保留普通模式录制、跟随和搜索。依据宪法 IV、FR-003、FR-004、US2/AC2、US2/AC3、SC-002、T019–T022、T097 (contradicts)
- [X] T105 HIGH [US3] 在 `tests/test_win_chrome_actions_layout.lua` 通过非嵌套 `User` 回调关闭默认双分屏中的一个窗格，另测直接关闭浮动或分屏布局所在标签页。修复 `lua/devon/layout.lua` 与 `lua/devon/win.lua` 在漏收关闭事件时的存活检查，重排前核实窗口、标签页及代次。按普通外部关闭路径只收尾一次并释放监听，后续缩放不得自动重开已关闭的窗格。对照内部折叠、隐藏、重绑、显式重开及新代次，保留前台焦点。依据 FR-006、FR-007、US3/AC5、SC-003、SC-005、T030、T034、T037 (contradicts)
- [X] T106 HIGH [US3] 在 `tests/test_win_chrome_actions_layout.lua` 对照普通关闭和非嵌套回调内的 `nvim_win_close`，分别验证独立浮窗和分屏。修复 `lua/devon/win.lua` 在漏收 `WinClosed` 时的外部关闭回收，确保旧窗口的关闭回调只执行一次，显式再次打开不访问失效窗口号，重开后销毁不遗留旧自动命令组、绑定或待办，也不误关新窗口。依据 FR-007、US3/AC5、SC-005、计划存储与回收约束、T033、T037 (partial)
- [X] T107 HIGH [US2] 在 `lua/devon/actions.lua` 清理因非嵌套回调跳过 `WinClosed` 或 `BufWipeout` 而失效的动作订阅。在 `tests/test_win_chrome_actions_layout.lua` 用共享缓冲区双窗验证关闭唯一订阅窗后，存活窗可用不同 `nowait` 重新绑定同键。另测直接删除缓冲区、仍有其他订阅、用户改键和迟到卸载。最后一个订阅失效后释放全部相关监听，保留其他窗口及用户当前的映射。依据 FR-004、US2/AC2、SC-002、SC-005、计划存储与回收约束、T020–T022 (partial)
- [X] T108 HIGH [US3] 在 `tests/test_win_chrome_actions_layout.lua` 用真实附着界面将右侧默认双分屏从 200×40 缩至 120×40 再恢复，只设邻接宿主的一窗 `winfixwidth=true`。修复 `lua/devon/win.lua` 与 `lua/devon/layout.lua` 的整组及内部边界调整。空间足够时近端保持 60 列，远端应为 60→36→60 列，避免将 1 列或 81 列误记为稳定值。对照远端固定、无固定、上下分屏固定高度和最小尺寸限制，核对身份、焦点、选择、视口和无关窗口。依据 FR-005、FR-006、FR-007、US3/AC5、SC-003、T034–T035、T098 (partial)
- [X] T109 HIGH [US5] 在 `tests/test_testing_grid_preview.lua` 补齐 0.12 两页同时受夹紧的回归。80×24、常显状态栏、无标签栏，两页命令行高均为 4，从第二页调用 `with_size(40, 3, ...)`，分别留在原页、切至第一页、切页后报错和关闭原页。修复 `lua/devon/testing.lua` 的非标签页作用域路径，恢复屏幕和各存活页被自动夹紧的高度，保留调用方最终焦点、可观察的主动改值及首错。对照不夹紧、同值重写、同页嵌套、通知开关及 0.13 的逐页行为。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067 (partial)
- [X] T110 HIGH [US4] 在 `tests/test_table_tree.lua` 通过真实挂载验证字宽重排的完整链路。宿主改写布局窗标题或原生窗的窗栏、页脚后，改变 `ambiwidth` 或 `setcellwidths()` 并让另一实例产生图标诊断。检查 `lua/devon/render.lua`、`lua/devon/layout.lua`、`lua/devon/win.lua` 与 `lua/devon/chrome.lua` 的右栏传递，避免无变化时全量重写或重新接管已被宿主替换的表面。自动测量保持只读。覆盖无隐藏列、隐藏列出现、保持和消失，核对正文、宿主文字、其他实例诊断及卸载回收。依据 FR-008、FR-012、US4/AC1、US4/AC4、SC-004、T052–T053、T100 (partial)
- [X] T111 HIGH [US4] 在 `lua/devon/prompt.lua` 按当前可用宽度与字宽规则重新测量已打开的提示前缀，保留完整截断结果并给输入预留一格。在 `tests/test_prompt_confirm.lua` 用 8 格宽、零内边距、7 个 `·` 和默认输入 `x` 覆盖浮窗与嵌入窗格，分别修改并还原 `ambiwidth`、`setcellwidths()` 和窗口宽度。前缀不得占用 14 格，恢复时无须重发提示，保留输入、光标、补全及提交次数，退出后无迟到绘制。依据 FR-008、FR-009、US4/AC1、US4/AC2、SC-004、T044、T052、T054、T100 (partial)
- [X] T112 HIGH [US4] 在 `lua/devon/log.lua` 处理字宽规则变化时已显示的加载、空态和错误消息，合并刷新并使用只读图标测量。在 `tests/test_log.lua` 用 8 格宽及 8 个 `·` 验证 `ambiwidth` 与 `setcellwidths()` 的双向变化，无须再次调用 `set_state` 即可截断和恢复。核对真实日志行、两位读者的回看和跟随状态、无变化时零正文写入、停止或销毁后无迟到投递及监听残留。依据 FR-008、FR-009、US4/AC1、US4/AC2、SC-004、T043、T052、T054、T100 (partial)
- [X] T113 MEDIUM [US4] 在 `lua/devon/actions.lua` 按实际格宽重新排版已打开的帮助正文。在 `tests/test_win_chrome_actions_layout.lua` 以 8 格宽、零内边距、按键 `k` 和 6 个 `·` 的描述验证 `ambiwidth`、`setcellwidths()` 变更及还原，避免正文占 14 格或还原后仍截断。对照窗口宽度变化、直接打开与动作句柄打开，保留窗口身份、焦点、关闭行为和无空间时的返回值，关闭后释放监听。依据 FR-008、FR-013、US4/AC1、SC-004、T052、T100、T102 (partial)

## Phase 12: Convergence

- [X] T114 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在共享缓冲区中漏收切窗事件时的首键分发。在 `tests/test_win_chrome_actions_layout.lua` 沿用 T104 的普通窗和借用代码窗格，仅为代码窗格绑定插入动作 `j`。用一次真实输入 `i<F4>j<Esc>` 使映射切换 `ignorecase` 并由非嵌套 `OptionSet` 切入代码窗格，另用 `R<F4>j<Esc>` 经非嵌套 `User` 切入。两者须同直接在该窗格输入一样，动作执行一次、正文不变。对照反向切出、分批输入、迟注册、用户映射、卸载及原生录制、跟随和搜索。依据宪法 IV、FR-003、FR-004、US2/AC2、US2/AC3、SC-002、T019–T022、T097、T104 (contradicts)
- [X] T115 CRITICAL [US3] 在 `lua/devon/layout.lua` 的主动关闭、销毁及延后回收实际操作窗口前复核原标签页、窗口与代次，必要时核对 `lua/devon/win.lua` 的释放路径。在 `tests/test_win_chrome_actions_layout.lua` 将借用代码分屏移入另一页并换为用户缓冲区，不等 `SafeState` 立即调用布局的 `close()` 或 `destroy()`。另测先关闭详情窗，再于同轮移走待回收的主窗。旧布局须只收尾一次并释放绑定，保留迁移后的窗口、用户缓冲区、视口与焦点。对照等候空闲再销毁、正常关闭和显式重开。依据宪法 III、FR-006、FR-007、FR-008、US3/AC5、SC-003、T030、T037、T105 (contradicts)
- [X] T116 CRITICAL [US4] 在 `lua/devon/win.lua` 与 `lua/devon/chrome.lua` 让独立分屏响应实际宽高变化，合并刷新仍由自身管理的窗栏。在 `tests/test_win_chrome_actions_layout.lua` 用真实附着界面验证下方分屏的 8 行正文在高度 12→4→12 时只在中间显示溢出计数，右侧分屏的 20 格标题在宽度 30→8→30 时自动截断并恢复，无需手动 `update({})`。覆盖 `WinResized`、`VimResized`、无关窗变化、宿主接管和关闭回收，保留原窗口、焦点及无变化时零正文写入。依据宪法 IV、FR-006、FR-008、US3/AC5、US4/AC1、SC-004、T041、T052、T100 (contradicts)
- [X] T117 HIGH [US1] 在 `lua/devon/confirm.lua` 区分同源核查期间到达的肯定候选与真实撤销。批次核查结束后重新验证请求、展示版本、目标、令牌和所属窗口，再交付一次结果。在 `tests/test_prompt_confirm.lua` 让同一来源的 x、y 共用普通宿主窗，y 居前，通过真实输入 `l<F4><CR>` 在映射中同步通知更新，并在 x 的成员查询内仅一次用 `nvim_feedkeys("", "mx", false)` 处理已到达的回车。正常更新与只删 x 时 y 均须返回真。对照不重入、删后重建 y、显式撤销、更新文案及查询失败，保留失效优先、一次退订、事件顺序与首错。依据 FR-001、FR-002、US1/AC1、US1/AC4、SC-001、计划实施步骤 3、T011–T014、T096、T103 (partial)
- [X] T118 HIGH [US2] 在 `lua/devon/actions.lua` 识别被清空后复用原编号的未命名缓冲区并释放原动作订阅。在 `tests/test_win_chrome_actions_layout.lua` 从只有初始空缓冲区的附着编辑器开始，为当前窗口绑定 `j`，分别直接及在非嵌套 `User` 中调用 `nvim_buf_delete(bufnr, { force = true })`。核实新缓冲区沿用原编号、旧映射消失后不遗留监听，同窗同键可用不同 `nowait` 重新订阅，迟到卸载不得删除新绑定。对照命名缓冲区删除、仅改名、隐藏、用户换键和删除被否决。依据 FR-004、US2/AC2、SC-002、SC-005、计划存储与回收约束、T020–T022、T107 (partial)
- [X] T119 HIGH [US3] 在 `lua/devon/win.lua` 自动重排前复核相对浮窗与锚窗是否仍属同一标签页，避免异步回调访问已迁页的锚点。在 `tests/test_win_chrome_actions_layout.lua` 用 A 页普通分屏作 `relative = "win"` 的锚点，保留 A 页浮窗，将锚窗移到 B 页后用真实附着界面从 120×40 调至 160×40。不得产生异步断言、等待回车、跨页误用尺寸或抢焦点。对照锚窗关闭、移回、无关窗口变化及显式非法配置仍报错。依据 FR-005、FR-006、US3/AC5、SC-003、T027、T033、T101 (partial)
- [X] T120 HIGH [US4] 修复 `lua/devon/layout.lua`、`lua/devon/win.lua` 与 `lua/devon/chrome.lua` 在自动几何更新时重新接管宿主已改写的标题或页脚、清空其他实例图标诊断的问题。在 `tests/test_table_tree.lua` 与 `tests/test_win_chrome_actions_layout.lua` 用 24×10 浮动表格布局和独立浮窗，宿主改写标题或页脚并产生另一实例的图标诊断后，将附着界面从 80×24 放大至 100×24 再恢复。仅位置变化时宿主文字与诊断须保持，实际宽度变化时仍更新自身管理的表面。覆盖单侧接管、隐藏列提示和卸载。依据 FR-008、FR-012、US4/AC1、US4/AC4、SC-004、T052–T053、T100、T110 (partial)
- [X] T121 HIGH [US4] 在 `lua/devon/log.lua` 按最窄可见读者的实际变动重排加载、空态和错误消息，核对 `lua/devon/buf.lua` 的可见性通知。在 `tests/test_log.lua` 让 8 格和 4 格两个无边框浮窗显示同一日志，先隐藏窄窗并设置消息 `abcdefgh`，再显示、隐藏、重显及关闭窄窗。无须重发状态即可在完整文字与 `abc>` 之间切换。覆盖逐窗挂载、直接显示 `log:bufnr()`、缩至 3 格、两位读者各自的回看和跟随、无变化时零正文写入及销毁后无迟到绘制或监听残留。依据 FR-008、FR-009、US4/AC1、US4/AC2、SC-004、T043、T052、T054、T112 (partial)
- [X] T122 HIGH [US4] 在 `lua/devon/win.lua`、`lua/devon/prompt.lua`、`lua/devon/actions.lua`、`lua/devon/render.lua` 和 `lua/devon/log.lua` 按扣除 `getwininfo(winid)[1].textoff` 后的可用正文格数测量并合并刷新。在 `tests/test_prompt_confirm.lua`、`tests/test_win_chrome_actions_layout.lua`、`tests/test_table_tree.lua`、`tests/test_log.lua` 验证物理宽度保持 8 格、宿主开关行号使可用宽度 8→4→8 的往返。嵌入提示的 7 格前缀须缩至最多 3 格并保留一格输入，帮助正文、单列表格和日志状态文字须自行截断并恢复。对照字宽规则变化、独立视口和卸载，保留宿主选项、输入与光标。依据 FR-008、FR-009、US4/AC1、US4/AC2、SC-004、T052–T054、T100、T111–T113 (partial)

## Phase 13: Convergence

- [X] T123 CRITICAL [US2] 在 `tests/test_win_chrome_actions_layout.lua` 以真实附着界面复现插入入口切窗。普通窗与借用代码窗格显示同一缓冲区，仅代码窗格订阅插入动作 `j`。回到普通窗并核实动作挂起，分别由一次性非嵌套 `InsertEnter`、`ModeChanged` 回调切入代码窗格，一次输入 `ij<Esc>`。修复 `lua/devon/actions.lua` 的首键分发，使动作执行一次、正文不变。对照直接切入、分批输入、反向切出、替换模式、用户改键及卸载，保留 T114 的同批输入与宿主 `getcharstr()` 行为，并与 T124 联合复验。依据宪法 II、IV、FR-003、FR-004、US2/AC2、SC-002、T019–T022、T097、T104、T114 (contradicts)
- [X] T124 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在共享缓冲区中预装其他窗口的多键映射、使普通输入等待后续键的问题。在 `tests/test_win_chrome_actions_layout.lua` 仅为另一窗绑定插入动作 `jk`，普通窗设置 `timeout=false`，插入映射 `<F4>` 仅切换 `ignorecase`，不切窗。真实输入 `i<F4>j` 后用附着 RPC 的 `nvim_get_mode` 有界检查，须与无订阅对照一样保持插入模式、`blocking=false`、正文立即出现 `j`，无需补键解锁。另测 `User`、超时开启、原有用户映射、命中窗完整序列和卸载，保留 T123 的首键分发。依据宪法 II、IV、FR-003、FR-004、US2/AC2、SC-002、T019–T021、T104、T114 (contradicts)
- [X] T125 CRITICAL [US2] 在 `lua/devon/layout.lua` 的窗口存活判断、缓冲区重绑、窗格操作和动作分发前复核原标签页、窗口与代次，按需联查 `lua/devon/win.lua` 和 `lua/devon/actions.lua`。在 `tests/test_win_chrome_actions_layout.lua` 用宿主映射将借用代码分屏迁至另一页、换成两行用户缓冲区并切入该窗，一次真实输入 `<F4>j`。首个 `j` 应执行原生下移或用户映射，旧动作计数为 0。另测迁页换缓冲后未到 `SafeState` 就调用旧窗格的 `set_buf()` 与 `focus()`，两者均不得成功。保留用户缓冲区、视口、焦点和新映射，旧布局只回收一次，正常同页换绑仍可用。依据宪法 III、IV、FR-004、FR-006、FR-008、US2/AC2、US3/AC5、SC-002、SC-003、T021–T023、T105、T115 (contradicts)
- [X] T126 CRITICAL [US3] 在 `lua/devon/layout.lua` 的折叠和结构重建路径中，跨越可重入的 `widget.detach` 后、实际调用 `close_native` 关闭窗口前复核原归属与代次，按需调整 `lua/devon/win.lua` 的释放路径。在 `tests/test_win_chrome_actions_layout.lua` 打开 160×40 双分屏，详情为借用代码窗格，宿主保有焦点。分别真实缩至 60×14 和 80×40，在详情首次卸载回调中将其窗口移到另一页并换为用户缓冲区。两条路径都须保留已移交的窗口、用户内容、视图和焦点，清除旧绑定及迟到操作。对照正常折叠、重建、再次缩放和销毁。依据宪法 III、FR-006、FR-007、FR-008、US3/AC5、SC-003、SC-005、T030、T034、T037、T105、T115 (contradicts)
- [X] T127 CRITICAL [US4] 在 `lua/devon/prompt.lua`、`lua/devon/layout.lua`、`lua/devon/win.lua` 和 `lua/devon/chrome.lua` 的嵌入提示接管与归还路径逐侧核对装饰归属。在 `tests/test_prompt_confirm.lua` 用 24×6 单窗格有边框浮动布局，初始标题为 `Base`、页脚为 `footer`。宿主分别在启动提示前和提示期间用原生接口写入 `Host`、`User`，提示不指定标题时，启动及取消、提交后不得恢复成旧默认值。覆盖单侧替换、改位置、主动清空、提示显式设置临时标题和未接管对照。保留原窗口、输入结果、焦点及可归还的原装饰，避免覆盖宿主较新的改动。依据宪法 IV、FR-008、FR-009、US4/AC1、US4/AC2、SC-004、T023、T044、T110、T120 (contradicts)
- [X] T128 HIGH [US3] 修复 `lua/devon/layout.lua` 的 `popup_plan` 与 `lua/devon/win.lua` 自动更新合并尺寸时沿用上一方向分配值的问题。在 `tests/test_win_chrome_actions_layout.lua` 用真实附着界面、`laststatus=2`、单线边框和默认双浮窗，执行 120×40 → 80×24 → 120×40，核对两窗方向、位置、配置及实际内径。横排应从各 58×30 回到各 58×30，当前只恢复到 58×11。反向往返也须与同尺寸首次打开一致，核对纵排 66×9。覆盖显式宽高、反复往返与非分配轴，保留可复用窗口、焦点、业务选择和独立视口。依据 FR-005、FR-006、FR-008、US3/AC5、SC-003、T025、T027、T032–T034、T098、T120 (partial)
- [X] T129 HIGH [US3] 补齐 `lua/devon/style.lua`、`lua/devon/win.lua` 和 `lua/devon/layout.lua` 在 0.12 跨页 `nvim_win_call` 内首次构造时的目标页测量。在 `tests/test_win_chrome_actions_layout.lua` 用 80×24、无状态栏和标签栏、A 页命令行高 1、前台 B 页高 6，借 A 页宿主窗首次打开高 23 的无边框浮窗并只更新标题，另开零回差的自动双浮窗布局。覆盖显式与推断归属。不得基于 B 页高度写入 18 行或误折叠为单窗格，无法取得可信尺寸时按计划延后不可靠的写入。核对切回前后 23 行、竖排详情、原焦点和视口，保留已有窗口及 0.13 逐页读取对照。依据 FR-005、FR-006、US3/AC2、US3/AC3、SC-003、T025、T031–T034、T099 (partial)
- [X] T130 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `with_size` 在 0.12 跨页临时窗口上下文中把前台命令行高度保存为后台页原值的问题。在 `tests/test_testing_grid_preview.lua` 用附着的 80×24 界面、`laststatus=2`、`showtabline=0`，A 页高度 4、B 页高度 6。从 B 页在 `nvim_win_call(A窗, ...)` 中分别执行 40×3 和 50×14 的尺寸往返，不主动写高度。实际切回各页检查，A、B 须分别为 4、6，当前均变成 6。对照空调用、回调报错、通知开关、可观察主动写入、嵌套及 0.13，核对屏幕、最终焦点、通知次数、观察器释放和首错。依据 FR-014、FR-015、US5/AC1、SC-005、计划实施步骤 2、T059、T063、T066–T067、T109 (partial)
- [X] T131 HIGH [US4] 在 `lua/devon/log.lua`、`lua/devon/theme.lua` 和 `lua/devon/health.lua` 核对直接显示日志缓冲区时的活动图标来源。在 `tests/test_status_health.lua` 或 `tests/test_matrix_host.lua` 以无宿主配置、`ambiwidth=double`、`icons="unicode"` 的加载状态 `abc` 打开直接显示 `log:bufnr()` 的 18×3 窗口。已出现 ASCII 回退时，诊断应与同窗显式挂载得到的对应警告一致，当前直接显示为 0 条、挂载为 6 条。覆盖字宽变化、重复查询、多个读者、关闭及销毁，避免重复和过期警告，保留其他实例诊断与查询纯度。依据 FR-010、FR-012、US4/AC4、SC-004、T046、T050–T051、T112、T121 (partial)
- [X] T132 MEDIUM [US4] 在 `lua/devon/buf.lua`、`lua/devon/render.lua` 和 `lua/devon/log.lua` 区分零格与一格正文预算。在 `tests/test_table_tree.lua` 和 `tests/test_log.lua` 用同页两个宽 8 格、零内边距的窗口共享表格、树或日志正文，仅在首窗设置行号，令 `numberwidth` 依次为 7、8、9 再关闭行号。核对 `textoff` 与实际正文可见性。一格可见时保留一格截断，正文完全不可见的窗口不得继续把另一可见读者的 8 格文字压成一格。回到一格和全宽时自动重排，保留宿主选项、独立视口、标记及无变化时零写入。依据 FR-008、FR-009、US4/AC1、US4/AC2、SC-004、T052–T054、T121–T122 (partial)

## Phase 14: Convergence

- [X] T133 CRITICAL [US1] 在 `tests/test_prompt_confirm.lua` 用真实附着界面打开带 `owner_win` 的确认框，保持当前窗口 ID 不变，用原生 `nvim_win_set_config` 将确认窗设为 `hide=true`，再输入 `l<CR>`。当前仍交付 `true`。修复 `lua/devon/confirm.lua` 的按键处理、清理前界面核验和最终所属窗核验，按需联查 `lua/devon/win.lua`。不可见的确认界面不得接受肯定选择。另测按键前和最终令牌查询中隐藏所属浮窗、关闭所属窗、正常可见确认，区分窗口失效与业务目标的折叠策略。失效请求应只按取消、关闭、完成顺序交付一次否定结果，保留首次分发后退订和首错语义。依据宪法 V、FR-001、FR-002、US1/AC1–3、SC-001、T008、T013–T015、T117 (contradicts)
- [X] T134 CRITICAL [US4] 修复 `lua/devon/prompt.lua` 在正文未改变时只等下一次 `SafeState`、导致单独回车无法及时提交的问题。在 `tests/test_prompt_confirm.lua` 分别打开浮动和嵌入提示，默认值为 `draft`，确认已进入插入模式后单独输入 `<CR>`。仅让驱动父进程等待，期间不轮询子进程、不发 RPC 或合成事件。验证无需后续输入即可完成。另一次等 300 毫秒再独立输入 `j`，应恰好提交 `draft`，当前为 `draftj`。核对焦点和后续按键归属，保留同批粘贴、重复回车、补全、取消、文本锁外执行和迟到回调对照。依据宪法 V、FR-009、FR-014、FR-018、US4/AC2、SC-004、T044、T047、T054 (contradicts)
- [X] T135 CRITICAL [US2] 在 `lua/devon/actions.lua` 修复共享缓冲区临时首键映射的安装与归还改变用户映射匹配顺序的问题。在 `tests/test_win_chrome_actions_layout.lua` 用两个分屏显示同一缓冲区，依次设置插入模式局部映射 `j` 到 `SHORT` 且 `nowait=true`、`jk` 到 `LONG`，仅在另一窗订阅 `jl`。普通窗关闭超时，真实分批输入 `i`、`j`、`k<Esc>`，通过有界模式查询和最终正文与无订阅对照。原生等待后得到 `LONG`，当前直接得到 `SHORTk`，进入插入后先卸载也会复现。覆盖超时开启、卸载时机、用户重绑、局部与全局映射和命中窗动作，核实行为与优先级。依据宪法 II、IV、FR-004、US2/AC2、SC-002、T019–T022、T123–T124 (contradicts)
- [X] T136 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在已进入插入模式后经非嵌套回调切窗、未收到进入事件时的同批按键分发。在 `tests/test_win_chrome_actions_layout.lua` 用同缓冲区两分屏，初始行 `a`，仅订阅窗绑定插入动作 `jk`，关闭超时。先输入 `i` 并等待稳定，再由插入映射 `<F4>` 关闭无关浮窗，在一次性 `WinClosed` 回调切入订阅窗。同批 `<F4>jk` 应执行一次且正文不变，当前漏执行并写成 `jka`。反向 `<F4>j` 应立即得到 `ja` 且不阻塞。另测新建缓冲区触发的 `BufAdd` 重定向、无订阅、无切窗、宿主读键、用户映射和卸载，避免依赖重新进入插入模式。依据宪法 II、IV、FR-004、US2/AC2、SC-002、T019–T022、T104、T114、T123–T124 (contradicts)
- [X] T137 CRITICAL [US2] 将 `lua/devon/actions.lua` 的活动窗口分发核验覆盖到命令行模式。在 `tests/test_win_chrome_actions_layout.lua` 以共享缓冲区的两分屏、`timeout=false`、仅一窗绑定 `mode="c"` 的 `jk` 动作和命令行映射 `<F4>` 触发的非嵌套 `User` 切窗复现。普通窗一次输入 `:<F4>jk` 切入订阅窗应执行一次且命令行为空，当前误写 `jk`。反向 `:<F4>j` 应在有界 `nvim_get_mode` 查询中保持命令行模式、`blocking=false`、可读到 `j`。对照直接在订阅窗输入、未挂载、组合模式 `!`、用户改键及卸载，保留原生搜索和插入行为。依据宪法 II、IV、FR-003、FR-004、US2/AC2、SC-002、T019–T022、T104、T124 (contradicts)
- [X] T138 CRITICAL [US4] 在 `lua/devon/render.lua` 和 `lua/devon/chrome.lua` 核对隐藏列提示改变窗栏与逐窗恢复视口的时序，修复正文从一格变为零格再恢复时首窗滚动偏移丢失。在 `tests/test_table_tree.lua` 用两个 8×8 无边框原生浮窗挂载同一张零内边距、无表头的双列表格，列最小宽度 3、2，30 行单元格为 `abc`、`de`。两窗分别设光标行和顶行为 10、8 及 20、18。首窗行号宽度依次为 7、8、9、7，再关闭行号。恢复后首窗顶行应回到 8，当前仍为 10。核对两窗的选择、偏移、标记、隐藏列提示归还和无变化零写入，保留单列、有边框、树及宿主自定义窗栏对照。依据宪法 III、IV、FR-008、US4/AC1、SC-004、T042、T053、T100、T110、T122、T132 (contradicts)
- [X] T139 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `with_size` 在 0.12 两页原始命令行高度相同时，借页内主动写值后遗漏前台高度恢复的问题。在 `tests/test_testing_grid_preview.lua` 以附着 80×24、`laststatus=2`、`showtabline=0`、A 和 B 页高度均为 4，从 B 页借 `nvim_win_call(A窗, ...)` 调用 `with_size(40, 3, ...)`，回调可观察地重写夹紧后的同值 1。返回 B 后不切页立即核验高度应为 4，打开请求 23 行的无边框浮窗应得 19 行，当前读到 1 并开成 22 行。实际切回后 A、B 各为 1、4。覆盖空调用、未写入、不同初值、嵌套、抛错、通知开关和 0.13 对照，保留焦点、首错和观察器清理。依据 FR-005、FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T109、T130 (partial)
- [X] T140 HIGH [US4] 修复 `lua/devon/log.lua` 在直接显示与显式挂载并存时，最后一个挂载窗关闭就让仍可见的直接读者停止更新、丢失诊断的问题。在 `tests/test_log.lua` 和 `tests/test_status_health.lua` 以无宿主配置、`ambiwidth=double`、`icons="unicode"`、`flush_ms=0` 建立独立日志，以 18 格和 8 格无边框窗口显示同一 `log:bufnr()`，只挂载窄窗。加载文字 `abcdefgh` 在窄窗关闭后应从 `... abc>` 恢复到 `... abcdefgh`，后续更新为大写应立即可见，回退警告应保持与同版显式挂载对照一致，当前停在旧文且告警从 6 条降至 0 条。覆盖换缓冲区、两窗均直接、均挂载、显式卸载及销毁，保护出借缓冲区和接任写入者，禁止迟到投递。依据 FR-008、FR-009、FR-012、US4/AC1–2、US4/AC4、SC-004、T043、T046、T050–T054、T121、T131–T132 (partial)
- [X] T141 MEDIUM [US4] 在 `lua/devon/layout.lua`、`lua/devon/prompt.lua` 和 `lua/devon/chrome.lua` 复核方向变化时临时标题的归属。在 `tests/test_prompt_confirm.lua` 用单线边框、自动方向双浮窗，在标题 `Base` 的首窗嵌入标题 `Filter`、默认输入 `draft` 的提示，进入插入后从 120×40 调至 80×24 再返回。提示仍打开且窗口 ID 不变时，临时标题应保持 `Filter`，当前首次切为竖排即退回 `Base`。对照同向 132×42、反向往返、主动更新提示标题、宿主替换或清空单侧装饰、取消和提交，归还时保留最新有效内容、输入结果和焦点。依据 FR-006、FR-008、FR-009、US3/AC5、US4/AC1–2、SC-004、T044、T120、T127–T128 (partial)

## Phase 15: Convergence

- [X] T142 CRITICAL [US1] 修复 `lua/devon/confirm.lua` 中所属窗短暂失效后仍能通过最终授权的问题。在 `tests/test_prompt_confirm.lua` 用真实附着界面、可见的 `owner_win` 浮窗、绑定来源和撤销令牌输入 `l<CR>`。在 `finishing` 阶段让成员查询隐藏所属窗并返回仍在且可见，后续令牌查询重新显示该窗并返回未撤销。当前交付 `true`。在界面清理、焦点恢复和各可重入查询返回时核实所属窗，一经观察到失效，后续恢复可见也不得重新授权。仅按取消、关闭、完成顺序交付一次否定结果，保留退订顺序与首错。对照持续可见、持续隐藏和按约定允许折叠的业务目标。依据宪法 V、FR-001、FR-002、US1/AC1–4、SC-001、T008、T013–T015、T117、T133 (contradicts)
- [X] T143 CRITICAL [US4] 修复 `lua/devon/prompt.lua` 和 `lua/devon/win.lua` 在提示窗隐藏但仍持有输入焦点时的取消与模式恢复。在 `tests/test_prompt_confirm.lua` 从普通模式的两行宿主 `line1`、`line2` 行首打开默认值为 `draft` 的浮动提示，待进入插入模式后保持当前窗口 ID 不变，用 `nvim_win_set_config` 设 `hide=true`。单独输入 `<CR>` 并等待取消，再输入 `j` 应原生移至下一行，当前宿主仍处于插入模式并写成 `jline1`。另测隐藏后输入再显示，不得提交隐藏期间的输入。核对浮动与嵌入提示、宿主初始普通与插入模式、取消仅一次、正常粘贴提交及宿主已转移焦点时不抢回输入。依据宪法 II、IV、V、FR-009、FR-014、US4/AC2、SC-004、T023、T044、T047、T054、T134 (contradicts)
- [X] T144 CRITICAL [US2] 修复 `lua/devon/actions.lua` 归还普通模式及带特殊键的局部映射时改变匹配优先级的问题。在 `tests/test_win_chrome_actions_layout.lua` 用共享缓冲区的两分屏、`timeout=false`，按顺序设置 `j` 短映射回调且 `nowait=true`、`jk` 长映射回调，仅在另一窗订阅普通模式 `j`，切入再切回并卸载。分批输入 `j` 和 `k`，对照无订阅时等待并执行长映射，当前立即执行短映射。另在插入及命令行模式改用长映射 `j<F6>`，核实特殊键不会落入正文或命令行。用有界模式查询核对等待状态，覆盖反向注册、仍挂载、重绑和卸载，保留原生回调、同前缀其他映射及生效顺序。依据宪法 II、IV、FR-004、US2/AC2、SC-002、T019–T022、T135、T137 (contradicts)
- [X] T145 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在非嵌套缓冲区删除回调切窗后同批按键仍按原窗分发的问题。在 `tests/test_win_chrome_actions_layout.lua` 用同缓冲区两分屏、初始行 `a`、`timeout=false`，仅一窗订阅 `mode="!"` 的 `jk`。待 `i` 或 `:` 稳定后让 `<F4>` 删除无关的未显示缓冲区，在一次性 `BufDelete` 或 `BufWipeout` 回调中切窗。切入订阅窗的 `<F4>jk` 应命中一次且正文与命令行不变，当前漏执行并写入 `jka` 或命令行 `jk`。反向 `<F4>j` 应立即交还给宿主，当前阻塞。核对实际收键窗口，覆盖 `i`、`c`、`!`、无切窗、宿主读键及卸载，保留 `User`、`BufAdd` 和 `WinClosed` 对照。依据宪法 II、IV、FR-004、US2/AC2、SC-002、T019–T022、T104、T124、T136–T137 (contradicts)
- [X] T146 CRITICAL [US2] 在 `lua/devon/actions.lua` 的选择来源、标识和条目查询返回后，继续调用外部代码前重新核实原动作订阅、映射、窗口与缓冲区归属。在 `tests/test_win_chrome_actions_layout.lua` 用共享缓冲区分屏挂载 `zI`，让 `id_at` 关闭当前动作窗后返回有效标识 `a`。当前仍调用 `item_at` 并向业务回调交付失效的 `ctx.winid`。分别在 `selection_source`、`id_at` 和 `item_at` 中切窗、换缓冲区、卸载或替换订阅，失效时停止后续查询与动作，不把旧按键转交接任者，正常路径只执行一次。依据宪法 IV、FR-004、US2/AC2、SC-002、T017、T019–T022、T125 (contradicts)
- [X] T147 CRITICAL [US4] 修复 `lua/devon/buf.lua`、`lua/devon/log.lua` 和 `lua/devon/render.lua` 中前任实例清理时删除接任者缓冲区的问题。在 `tests/test_log.lua`、`tests/test_table_tree.lua` 和 `tests/test_matrix_host.lua` 让客户端 A 创建自有显示缓冲区并卸载但不销毁，客户端 B 以该 `bufnr` 挂载到原生浮窗并写入新内容。当前已记录 B 为写入者，但 `close_all({client="A"})` 仍使 B 的窗口和缓冲区失效。已接受的接管须保留 B 的内容、后续更新与清理能力，无法安全接管时须在改变宿主前拒绝。覆盖日志、表格、树、正常出借、重复清理和无接任者时的资源回收。依据宪法 III、FR-008、FR-009、FR-010、US4/AC2、US4/AC5、SC-004、T042–T043、T048、T053–T054、T056、T140 (contradicts)
- [X] T148 CRITICAL [US4] 在 `lua/devon/log.lua` 将仅接收未换行片段的日志纳入按客户端清理的生命周期。在 `tests/test_log.lua` 用内容为 `HOST` 的出借缓冲区和未分配缓冲区的独立日志，均设 `flush_ms=0`，先追加 `beg`，立即按客户端 `close_all`，再迟到追加 `end\n`。当前会覆盖宿主为 `begend` 并为另一日志创建缓冲区。验证关闭后不再写入、分配或启动计时器，无需提前创建显示资源。对照首段含换行、跨片段 UTF-8 和 ANSI 序列、主循环与快速事件、其他客户端及首次刷新前关闭。依据宪法 V、FR-009、FR-010、FR-014、US4/AC2、US4/AC5、SC-004、SC-005、T043、T048、T054、T056、T060 (contradicts)
- [X] T149 HIGH [US1] 修复 `lua/devon/confirm.lua` 在确认界面因隐藏而取消时遗漏宿主输入模式恢复的问题。在 `tests/test_prompt_confirm.lua` 从宿主 `line1` 行首进入插入模式，打开带 `owner_win` 的确认框，等进入普通模式后分别隐藏确认浮窗或所属浮窗。当前完成结果为 `false` 且返回原宿主，却仍在普通模式，随后 `x` 把正文改为 `ine1`。与正常 `q` 取消对照，焦点仍由该交互持有且原窗口与缓冲区仍有效时应回到插入模式并得到 `xline1`。覆盖原宿主已关闭、换缓冲区或主动转移焦点，避免抢回输入，保持否定结果和清理各一次。依据 FR-001、FR-002、FR-014、US1/AC2、SC-001、T008、T015、T133 (partial)
- [X] T150 HIGH [US5] 修复 `lua/devon/testing.lua` 在 0.12 借用的标签页并非上次访问页或没有上次访问页时，同高度前台页恢复错误的问题。在 `tests/test_testing_grid_preview.lua` 用附着 80×24、`laststatus=2`、`showtabline=0`，依次建立命令行高度均为 4 的 A、B、C 页。从 C 回 A，借 `nvim_win_call(B窗, ...)` 调用 `with_size(40, 3, ...)`，回调主动重写夹紧后的同值 1。返回 A 后不切页立即核对高度与请求 23 行的无边框浮窗，应为 4 和 19，当前为 1 和 22。再切 B、C、A 应分别为 1、4、4。另测先关闭 C 后由 B 借 A、同页主动写入、无写入、嵌套、抛错、通知开关及 0.13 对照，保留焦点、首错和观察器清理。依据 FR-005、FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T109、T130、T139 (partial)
- [X] T151 MEDIUM [US5] 修复 `lua/devon/testing.lua` 在 0.12 恢复受控尺寸时意外改变上次访问标签页的问题。在 `tests/test_testing_grid_preview.lua` 从 80×24、三页命令行高度均为 4 的第三页，在 `with_size(40, 14, ...)` 回调中关闭第三页，与直接关闭对照。两者应留在第二页，`tabpagenr("#")` 为 0 且 `:tabnext #` 失败并保持原页，当前返回 1 且跳到第一页。另测关闭后再调用空回调、原有有效上次访问页、夹紧高度、异常退出、通知开关及 0.13 对照，核对焦点和各页高度。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T109、T130 (partial)
- [X] T152 MEDIUM [US4] 在 `lua/devon/render.lua`、`lua/devon/theme.lua` 和 `lua/devon/health.lua` 修复表格与树的最后一个可见读者消失后仍报告图标回退的问题。在 `tests/test_status_health.lua` 中不调用 `setup()`，设 `ambiwidth=double`、`icons="unicode"`，以 18×5 原生无边框浮窗挂载加载文字为 `abc` 的表格或树。核对实际 ASCII 回退、原生 `hide=true` 后处理完待执行事件及重新显示时的 `unicode_width_fallback` 数量。当前为 6、6、6，应与同条件日志的 6、0、6 一致。覆盖宿主换缓冲区、仍有其他读者、独立实例、重复查询与销毁，避免重复或过期警告，保持查询无副作用。依据 FR-010、FR-012、US4/AC4、SC-004、T046、T050–T051、T110、T131、T140 (partial)

## Phase 16: Convergence

- [X] T153 CRITICAL [US1] 修复 `lua/devon/confirm.lua` 在销毁确认窗到归还焦点之间遗漏所属窗短暂失效的问题，按需联查 `lua/devon/win.lua`。在 `tests/test_prompt_confirm.lua` 用真实附着界面聚焦一个浮窗，从该窗打开带 `owner_win` 的确认框。让匹配确认窗 ID 的 `WinClosed` 回调隐藏所属窗，在 `BufWinLeave` 记录其仍隐藏，`WinEnter` 再重显。输入 `l<CR>` 当前仍交付 `true`。在可观察的清理和焦点切换边界保持失效记录，重显后仍只按取消、关闭、完成顺序交付一次否定结果。对照始终可见、持续隐藏、稍后在 `BufWipeout` 重显，保留首次分发后退订和首错语义。依据宪法 V、FR-001、FR-002、FR-014、US1/AC1–4、SC-001、T008、T014、T133、T142 (contradicts)
- [X] T154 CRITICAL [US1] 修复 `lua/devon/confirm.lua` 允许同一批按键重新激活已失效确认请求的问题。在 `tests/test_prompt_confirm.lua` 给带可见所属窗的确认框设置普通模式局部键 `<F4>` 和 `<F5>`，分别经 `nvim_win_set_config` 隐藏、重显确认窗，另测隐藏、重显所属窗。两次都记录 `handle:is_open()`，一次输入 `l<F4><F5><CR>`，当前先读到 `false` 再读到 `true`，随后交付肯定结果。已观察到的界面失效须永久否决本次请求。覆盖同批与分批输入、正常可见确认、无操作的查询和业务目标允许折叠的对照，避免误取消新请求。依据宪法 V、FR-001、FR-002、FR-014、US1/AC1–4、SC-001、T013–T015、T133、T142 (contradicts)
- [X] T155 CRITICAL [US4] 修复 `lua/devon/prompt.lua` 对同批隐藏、输入及重显的处理。在 `tests/test_prompt_confirm.lua` 打开默认值为 `draft` 的浮动或嵌入提示，进入插入模式后，由缓冲区局部映射 `<F4>` 隐藏提示窗、`<F5>` 重显，各自记录 `is_open()` 和正文。一次输入 `<F4>j<F5><CR>`，中间不等待或轮询。当前先读到关闭及 `draft`，再读到打开及 `draftj`，最终提交 `draftj`。隐藏期间的输入不得提交，应仅取消一次。核对宿主原普通及插入模式、后续键归属、焦点已转移时不抢回、正常同批粘贴和补全。依据宪法 V、FR-009、FR-014、FR-018、US4/AC2、SC-004、T044、T054、T134、T143 (contradicts)
- [X] T156 CRITICAL [US2] 修复 `lua/devon/actions.lua` 同时归还多个同前缀动作时反转用户映射顺序的问题。在 `tests/test_win_chrome_actions_layout.lua` 用同一缓冲区两分屏，关闭超时，在普通窗依次注册普通模式局部 `jk` 长映射、`j` 短映射，仅短映射设 `nowait=true`。一次 `actions.attach` 按 `jk`、`j` 顺序给另一窗绑定两个普通模式动作，切到订阅窗卸载后返回普通窗，分批输入 `j`、`k`。无订阅时立即执行短映射，当前可变为阻塞并执行长映射。用有界模式查询及实际回调对照两种注册和卸载顺序、组合原生模式、切窗挂起、不同订阅和途中重绑，保留未被接管的同前缀映射。依据宪法 II、IV、FR-004、FR-014、US2/AC2、SC-002、T019–T022、T135、T144 (contradicts)
- [X] T157 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在非嵌套目录变更回调切窗后丢失或阻塞同批按键的问题。在 `tests/test_win_chrome_actions_layout.lua` 用共享缓冲区分屏，正文 `a`、关闭超时、仅订阅窗绑定 `mode="!"` 的 `jk`。先输入 `i` 或 `:` 并稳定，再由局部映射 `<F4>` 执行 `lcd ..`，让一次性 `DirChanged` 回调切窗。切入时同批 `<F4>jk` 应命中一次且正文及命令行不变，当前写成 `jka` 或命令行 `jk`。反向 `<F4>j` 应立即交还宿主，当前 `nvim_get_mode().blocking` 为真。按实际接收窗口核验，覆盖 `i`、`c`、`!`、无切窗、宿主读键和重绑、卸载，保留 `User`、缓冲区事件和 `WinClosed` 对照。依据宪法 II、IV、FR-004、FR-014、US2/AC2、SC-002、T019–T022、T104、T136–T137、T145 (contradicts)
- [X] T158 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在可重入选择查询返回后只复核主键、遗漏实际输入等价键已被重绑的问题。在 `tests/test_win_chrome_actions_layout.lua` 给当前窗订阅普通模式 `<C-i>`，真实输入 `<Tab>`，在 `id_at` 中重绑缓冲区局部 `<Tab>`，确认 `maparg` 已指向新回调再返回有效标识。当前继续执行 `item_at` 和原动作。首次按键应停在失效查询，第二次仅调用新映射。覆盖 `selection_source`、`id_at`、`item_at` 三处，另测 `<C-j>` 与 `<NL>`、`<C-m>` 与 `<CR>`、直接重绑主键、原生独立映射及无改动对照，卸载不得还原已被替换的键。依据宪法 IV、FR-004、FR-014、US2/AC2、SC-002、T019–T022、T125、T144、T146 (contradicts)
- [X] T159 CRITICAL [US4] 修复 `lua/devon/buf.lua`、`lua/devon/layout.lua` 和 `lua/devon/win.lua` 清理原创建者时删除接任客户端正在使用的显示缓冲区的问题。在 `tests/test_log.lua` 和 `tests/test_matrix_host.lua` 让 A 的布局窗格、独立浮窗或分屏自动创建显示缓冲区，打开后取编号并关闭。B 以该编号将日志挂载到另一个 25×4 无边框原生浮窗，确认已取得写入权并写出 `successor`，再仅清理 A。当前 B 的窗口及缓冲区均失效。已接受的接管须允许 B 继续显示、更新与最终清理，不能安全接管时须在改动宿主前拒绝。覆盖日志、表格、树、未接管、重复清理及正常出借。依据宪法 III、FR-008–FR-010、FR-014、US4/AC2、US4/AC5、SC-004、T048、T053、T056、T147 (contradicts)
- [X] T160 CRITICAL [US4] 修复 `lua/devon/layout.lua` 的 `Pane:set_buf` 与 `lua/devon/win.lua` 的外部显示缓冲区绑定未同步持有关系的问题，联查 `lua/devon/buf.lua`。在 `tests/test_matrix_host.lua` 和 `tests/test_win_chrome_actions_layout.lua` 让 A 用独立日志分配缓冲区后卸载。B 打开未预设缓冲区的日志或树窗格，调用 `pane:set_buf(b,{attachment="owned_display"})` 并成功写入。当前清理 A 报活动写入者错误，若先关闭 B 再清理 A，重开 B 则报缓冲区无效。另测 B 的独立浮窗和分屏通过 `bufnr=b` 直接显示时被一并关闭。已接受的绑定须跨关闭和重开保留，换绑成功、失败回滚、再次换走和销毁时按实际归属释放，保留布局构造时指定缓冲区及借用代码对照。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、T048、T053、T056、T125、T147 (contradicts)
- [X] T161 CRITICAL [US4] 修复 `lua/devon/log.lua` 的首次 `clear()`、`set_state()` 尚未登记就排队绘制、越过客户端清理写入的问题。在 `tests/test_log.lua` 让新日志使用内容为 `HOST` 的出借缓冲区，在真实 `vim.uv.new_async` 回调中先排队 `close_all({client="A"})`，再首次调用 `clear()` 或 `set_state("loading","abc")`。当前清理后正文变成空行或 `... abc`。清理须取消已接受的绘制和迟到追加，保留宿主文本及修改计数，未分配缓冲区的实例不得事后分配。覆盖快速事件、文本锁延后、主循环、另一客户端及首次 `append("beg")` 对照，检查无重复注册或待处理资源。依据宪法 V、FR-009、FR-010、FR-014、US4/AC2、US4/AC5、SC-004、SC-005、T043、T048、T054、T056、T148 (contradicts)
- [X] T162 HIGH [US4] 修复 `lua/devon/log.lua` 在 `Log:attach` 被拒绝或同步退出时没有撤回新增持有记录的问题。在 `tests/test_log.lua` 沿用 `tests/test_table_tree.lua` 的挂载中止对照。A 的独立日志创建显示缓冲区后卸载，B 日志指定该缓冲区，以 `owned_display` 挂载时让 `on_dispose` 抛错或立即调用传入的释放函数。核对原错误和写入权归还，只清理 A 后立即检查回收。当前仍保留无写入者的缓冲区，必须额外清理 B 才释放。回滚本次新增的持有和无用登记，保留已有读者、B 原有待处理内容、成功接任及清理遭拒后重试的能力。依据 FR-008、FR-010、FR-014、US4/AC5、SC-004、SC-005、T043、T048、T054、T056、T147 (partial)
- [X] T163 HIGH [US5] 修复 `lua/devon/testing.lua` 在 0.12 前台页与其他页原高度相同且借用上一页时，恢复通知的新选择被错误页遮盖的问题。在 `tests/test_testing_grid_preview.lua` 以真实附着 80×24、`laststatus=2`、`showtabline=0` 依次建立高度均为 4 的 A、B、C 页，停在 C，上一页 B。经 `nvim_win_call(B窗, ...)` 调用 `with_size(40,3,...)`，正文回调主动写 1。恢复通知中切到 C 写 5 再切回 B。返回 C 后立即读取应为 5，当前为 4，真实窗高为 18，切走再回才读到 5。按实际前台页核验各页有效高度与上一页记录，覆盖借用非上一页、不同初值、关闭原页、通知开关、抛错和 0.13 对照。依据 FR-005、FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T109、T130、T139、T150–T151 (partial)
- [X] T164 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `reload_after_call` 在 `with_size` 已返回后用旧快照覆盖宿主新写入的问题。在 `tests/test_testing_grid_preview.lua` 以附着 80×24、`laststatus=2`、`showtabline=0` 建立高度均为 4 的 A、B、C 页，从 C 回 A。借 B 调用静默 `with_size(40,3,...)`，回调写 1。助手返回后仍在借窗调用内，切到 A 主动写 5，确认当场读到 5。外层借窗结束后 0.12 当前改回 4，切走再回仍为 4，原生对照及 0.13 都保留 5。核对宿主写入、实际窗高 18、B 页高度 1、原有调试钩子及观察器清理，覆盖正常返回、抛错、连续借窗和协程，避免延后操作覆盖新的选择。依据 FR-014、FR-015、US5/AC1–2、SC-005、T059、T063、T066–T067、T130、T139、T150 (partial)
- [X] T165 HIGH [US5] 修复 `lua/devon/testing.lua` 在 0.13 借窗回调临时访问前台页后屏幕尺寸已恢复、前台普通窗口仍留在极小高度的问题。在 `tests/test_testing_grid_preview.lua` 用附着 80×24、`laststatus=2`、`showtabline=0` 建立命令行高度均为 4 的 A、B、C 页。停在 C，经 `nvim_win_call(B窗, ...)` 调用 `with_size(40,3,...)`，回调只切到 C 再回 B。返回后立即、强制重绘后及下一次界面请求中核对 C 的 `nvim_win_get_height`，应恢复 19，当前均为 1，尽管 `lines` 为 24 且 `cmdheight` 为 4。保留原窗口、焦点、视口、首错及通知次数，覆盖静默、开启通知、抛错、有无显式写值、不缩放和 0.12 对照。依据 FR-005、FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T130、T139、T150 (partial)

## Phase 17: Convergence

- [X] T166 CRITICAL [US1] 修复 `lua/devon/confirm.lua` 从外部订阅到首次结果分发前遗漏的所属窗失效。在 `tests/test_prompt_confirm.lua` 以附着界面聚焦 40×8 无边框浮窗，用它作为 `owner_win` 打开确认框并输入 `l<CR>`。在确认缓冲区的 `BufUnload` 隐藏所属窗，`BufWipeout` 读到仍隐藏后再重显，当前仍交付 `true`。另测 `on_cancel` 订阅时隐藏、首次 `is_cancelled` 重显，以及销毁确认窗后的最终查询中隐藏、切到普通窗使 `WinEnter` 可见该失效、重显再返回 `false`。任一可观察失效均须永久否决本次请求，取消、关闭、完成各一次且结论一致，分发后退订一次并保留首错。对照始终可见、持续隐藏和允许折叠的业务目标。依据宪法 V、FR-001、FR-002、FR-014、US1/AC1–4、SC-001、T008、T013–T015、T133、T142、T153–T154 (contradicts)
- [X] T167 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在非嵌套回调中切窗后按旧窗口处理同批输入的问题。在 `tests/test_win_chrome_actions_layout.lua` 以附着界面共享缓冲区分屏，正文 `a`，关闭超时，仅订阅窗绑定 `mode="!"` 的 `jk`。稳定进入插入或命令行模式后，由局部键 `<F4>` 执行 `colorscheme default` 或触发 `VimResized`，让相应的一次性非嵌套回调切窗。切入时 `<F4>jk` 当前零命中且正文变为 `jka` 或命令行为 `jk`，应只命中一次并保持原文。切出时 `<F4>j` 当前阻塞，应立即交还宿主。按实际接收窗验证，覆盖 `i`、`c`、`!`、无切窗、宿主直接读键、重绑及卸载，保留 `User` 和 `DirChanged` 对照。依据宪法 II、IV、FR-004、FR-014、US2/AC2、SC-002、T019–T022、T104、T124、T136–T137、T145、T157 (contradicts)
- [X] T168 CRITICAL [US2] 修复 `lua/devon/actions.lua` 卸载动作时误判宿主组合模式重绑的优先级。在 `tests/test_win_chrome_actions_layout.lua` 用共享缓冲区两分屏，关闭超时，普通窗依次以空串组合模式注册局部 `j`、`jk`，只有 `j` 设 `nowait=true`。给另一窗一次按 `jk`、`j` 顺序绑定普通模式动作，切入后仍用空串模式把 `j` 重绑到新回调并保留 `nowait=true`，卸载后回普通窗分批输入 `j`、`k`。无订阅时先等待再执行 `jk`，当前 `j` 抢先执行新回调。核对映射顺序、有界阻塞状态和实际触发结果，区分原组合模式重绑和仅以 `n` 重绑的原生行为，覆盖只订阅长键、合并与分开订阅、不同卸载顺序，保留用户新映射。依据宪法 II、IV、FR-004、FR-014、US2/AC2、SC-002、T019–T022、T135、T144、T156 (contradicts)
- [X] T169 CRITICAL [US4] 修复 `lua/devon/log.lua` 在快速事件中转入就绪状态时同步访问编辑器的问题。在 `tests/test_log.lua` 给出借缓冲区和未分配缓冲区的独立日志设置 `flush_ms=0`，主循环先 `set_state("loading","working")`，同一真实 `vim.uv.new_async` 回调内依次 `append("done\n")`、`set_state("ready")`。当前队列已清空，检查或创建缓冲区报 `E5560`，日志仍在加载。将受限操作移到安全时机，按顺序显示与主循环对照一致的 `done`。覆盖文本锁、已有刷新计时器、重入及调度后先清理，关闭后不得创建资源、重复投递或写入接任者。依据宪法 V、FR-009、FR-010、FR-014、US4/AC2、US4/AC5、SC-004、SC-005、T043、T054、T056、T148、T161 (contradicts)
- [X] T170 CRITICAL [US4] 修复 `lua/devon/render.lua` 的表格和树在首次挂载中被清理后继续取得写入权和绘制的问题。在 `tests/test_table_tree.lua`、`tests/test_matrix_host.lua` 让 B 以 `lent_display` 使用宿主出借的缓冲区，初始内容为 `HOST`，预设 `set_state("loading","late")`，挂载到原先显示其他缓冲区的 25×5 原生无边框浮窗。目标缓冲区一次性 `BufWinEnter` 调用 `close_all({client="B"})`，当前清理成功后仍显示加载文字，修改计数增加且保留写入者。另测直接 `attach(ctx)` 的 `on_dispose` 同步清理 B 再返回退订函数。核验中止后宿主内容、修改计数及原有归属不变，释放本次写入权和订阅各一次，不覆盖接任者。对照成功挂载、拒绝挂载和其他客户端。依据宪法 III、V、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T042、T048、T053、T056、T161 (contradicts)
- [X] T171 CRITICAL [US4] 修复 `lua/devon/win.lua`、`lua/devon/layout.lua` 与 `lua/devon/buf.lua` 在 `set_buf` 触发宿主清理时丢失接任窗口的问题。在 `tests/test_win_chrome_actions_layout.lua` 和 `tests/test_matrix_host.lua` 让 A 用独立日志分配缓冲区 `b` 后卸载，B 打开未指定缓冲区的浮窗或分屏，分别测试独立窗口与单窗格布局。记录 B 的原窗口和缓冲区，在 `b` 的一次性 `BufWinEnter` 调用 `close_all({client="A"})`。当前 `set_buf(b,{attachment="owned_display"})` 返回 `false`，清理成功却删除了 B 的窗口和 `b`。覆盖整个可重入换绑过程，成功时保留接任者可见、可写和可清理，失败时保全原绑定，不覆盖宿主主动重定向。核验重试、再次换走、无接管与重复清理。依据宪法 III、IV、FR-007–FR-010、FR-014、US3/AC5、US4/AC5、SC-003、SC-004、T125、T147、T159–T160 (contradicts)
- [X] T172 HIGH [US4] 补齐 `lua/devon/log.lua`、`lua/devon/render.lua` 与 `lua/devon/buf.lua` 中直接调用 `attach(ctx)` 时的缓冲区持有和释放。在 `tests/test_log.lua` 和 `tests/test_table_tree.lua` 让 A 的日志分配 `b` 后卸载，原生 25×5 浮窗显示 `b`。B 构造日志、表格或树时省略 `bufnr`，直接传入含 `bufnr=b`、窗口、窗格、代次、`attachment="owned_display"` 和 `on_dispose` 的上下文，成功写出 `successor` 后只清理 A。当前报活动写入者错误，清理 B 后还需再次清理 A。与构造时指定 `b` 对照，已接受的直接挂载应允许独立清理和最终回收，无法接管时须在改动宿主前拒绝。覆盖中止、释放、销毁及由布局管理的挂载，保留底层写入冲突保护。依据 FR-008、FR-010、FR-014、US4/AC5、SC-004、T042–T043、T048、T053、T056、T147、T159–T162 (partial)
- [X] T173 HIGH [US4] 修复 `lua/devon/prompt.lua` 在未收到 `ModeChanged` 时无法结束提示的问题。在 `tests/test_prompt_confirm.lua` 用真实附着界面打开默认值为 `draft` 的浮动或嵌入提示，进入插入模式后让宿主临时将 `ModeChanged` 加入 `eventignore`，分别输入 `<CR>` 和 `<Esc>`。当前已回到普通模式且 `is_open()` 为假，提示仍停在 `finishing`，完成回调零次，恢复事件后按客户端 `close_all` 仍遗留临时缓冲区。按实际模式在安全时机完成提交或取消各一次，及时清理，不修改宿主选项、不轮询、不抢回已转移的焦点。对照正常事件、同批粘贴、补全、迟到事件和主动清理。依据 FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、T044、T054、T056、T134、T143、T155 (partial)
- [X] T174 HIGH [US3] 修复 `lua/devon/style.lua`、`lua/devon/win.lua` 和 `lua/devon/layout.lua` 在 0.12 跨协程借窗时首次采信前台页命令行高度的问题。在 `tests/test_win_chrome_actions_layout.lua` 用附着 80×24，隐藏状态栏和标签栏，A 页 `cmdheight=1`，前台 B 页为 6。经 `nvim_win_call` 借 A 窗，在回调内用 `coroutine.resume` 首次打开 24×23 无边框浮窗、仅更新标题并打开回差为 0 的自动双窗格浮动布局，另测在 `coroutine.wrap` 内发起借窗。当前 0.12 得到 18 行和单窗格。须使用 A 页实际空间，无法核实时按既有规则干净延后，恢复可测后应为 23 行和`vertical` 双窗格。对照直接调用、显式和推断目标页及 0.13，核对前台焦点、选择和视口。依据 FR-005、FR-006、FR-014、US3/AC2–3、SC-003、T025、T031–T034、T099、T129 (partial)
- [X] T175 HIGH [US3] 修复 `lua/devon/win.lua` 和 `lua/devon/layout.lua` 在可用区高度不变但起始行改变时未重排的问题。在 `tests/test_win_chrome_actions_layout.lua` 用附着 80×22、`laststatus=2`、`showtabline=0`、`cmdheight=1`，打开不聚焦的 24×23 无边框浮窗和回差为 0 的自动双窗格浮动布局。稳定后在非嵌套 `User` 回调内改成 `laststatus=0`、`showtabline=2`。当前重绘后普通窗首行为 1，浮窗和主窗格仍在 0，反向切换则仍在 1。对照直接写选项，在无嵌套 `OptionSet` 和无 `WinResized` 时也须按完整可用矩形自动更新。核对实际位置、配置和 20 行高度，保留窗口编号、焦点、视口，避免无关变动触发重复刷新。依据 FR-005、FR-006、FR-014、US3/AC1、US3/AC5、SC-003、T025、T031–T034 (partial)
- [X] T176 HIGH [US5] 修复 `lua/devon/testing.lua` 在 0.12 经协程包装借窗后未恢复前台页有效命令行高度的问题。在 `tests/test_testing_grid_preview.lua` 用附着 80×24、`laststatus=2`、`showtabline=0`，依次建立 `cmdheight=4` 的 A、B、C 页并停在 C。用 `coroutine.wrap` 包住 `nvim_win_call` 借 B 窗，静默执行 `with_size(40,3,...)` 并在回调中主动重写夹紧值 1。借窗刚返回时在协程内外立即读取 C，当前均为 1，普通窗高 19，但请求 23 行的无边框浮窗得到 22 行。应读到 4 并得到 19 行，切页核对 A、B、C 各为 4、1、4。对照直接调用、单层和嵌套 `coroutine.resume`、异常退出、后续宿主写入和 0.13，保留调试钩子、上次访问页、首错及观察器清理。依据 FR-005、FR-014、FR-015、US5/AC1–2、SC-005、T059、T063、T066–T067、T130、T139、T150、T164 (partial)
- [X] T177 HIGH [US5] 修复 `lua/devon/testing.lua` 在 0.13 缩放通知内切页或从借用的前台窗离开时遗漏普通窗尺寸恢复的问题。在 `tests/test_testing_grid_preview.lua` 用附着 80×24、`laststatus=2`、`showtabline=0` 建立命令行高度均为 4 的 A、B、C 页并停在 C。借 B 窗以开启通知的 `with_size(40,3,...)` 执行空回调，非嵌套 `VimResized` 仅在 3 行时切到 C 再回 B。另测借 C 自身并在静默回调中切到 B。当前返回后 C 的命令行高度为 4，但普通窗仍是 40×1，重绘和下一次界面请求后高度仍为 1。核验实际恢复为 80×19，覆盖借窗内主动改写 C 的高度、正文直接切页、异常退出、分屏和 0.12 对照，保留视口、焦点、上次访问页、首错及静默 0 次或开启 2 次完整通知。依据 FR-005、FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T130、T139、T163–T165 (partial)

## Phase 18: Convergence

- [X] T178 CRITICAL [US1] 修复 `lua/devon/confirm.lua` 的选择监听器返回后漏记窗口失效的问题，联查 `lua/devon/guard.lua`。在 `tests/test_prompt_confirm.lua` 用真实附着界面聚焦 40×8 无边框浮窗，将它作为 `owner_win` 打开确认框。唯一的 `select` 监听器隐藏所属窗后返回，确认缓冲区的局部 `<F4>` 读到仍隐藏再重显，两处均不调用 `is_open()`。同批输入 `l<F4><CR>`，当前收到肯定结果，只追加一个空监听器反而取消。对所属窗和确认窗分别核验，最后一个监听器正常返回或抛错时均须锁存可观察的失效，不能因重显放行。对照始终可见、多个监听器及重入，确保取消、关闭、完成各一次、分发后退订并保留首错。依据宪法 V、FR-001、FR-002、FR-014、US1/AC1–4、SC-001、T008、T013–T015、T133、T142、T154、T166 (contradicts)
- [X] T179 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在宿主非嵌套回调切窗、进入事件缺失时仍按旧窗口处理同批输入的问题。在 `tests/test_win_chrome_actions_layout.lua` 以同缓冲双分屏、正文 `a`、关闭超时、仅订阅窗绑定 `mode="!"` 的 `jk`，稳定进入插入或命令行模式。让局部 `<F4>` 分别调用 `nvim_create_buf(false,true)`、`:cgetexpr []` 和 `vim.diagnostic.set`，由对应一次性 `BufNew`、`QuickFixCmdPost`、`DiagnosticChanged` 回调切窗。核实实际已切入后，`<F4>jk` 当前零命中，正文变 `jka` 或命令行变 `jk`，应只命中一次并保持原文。切出时 `<F4>j` 当前阻塞，应立即交还宿主。覆盖 `i`、`c`、`!`、无重定向、直接读键、重绑及卸载，保留 T167 对照，不接管全局输入。依据宪法 II、IV、FR-004、FR-014、US2/AC2–3、SC-002、T019–T022、T104、T124、T136–T137、T145、T157、T167 (contradicts)
- [X] T180 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在组合订阅的操作符等待和命令行模式中直接重绑后颠倒短键优先级的问题。在 `tests/test_win_chrome_actions_layout.lua` 以共享缓冲区双窗、关闭超时，宿主按 `o` 或 `c` 依次映射 `j`、`jk`，仅 `j` 设置 `nowait=true`。另一窗按同顺序以空串或 `!` 订阅两键，切入后不删除旧键，直接按同一组合模式给 `j` 绑定新回调，再卸载并切回普通窗。分批输入 `dj` 或 `:j` 再输入 `k`，原生等待并命中 `jk`，当前提前命中新 `j`。按两键各自的原始模式、订阅范围和重绑范围各选单模式或组合模式，交叉两种订阅顺序、两种宿主顺序、两种重绑目标及整批、分开顺逆序、切窗、重复切窗五种路径，两模式目前各有 70/640 组顺序不符。验证原生阻塞状态、实际命中和新映射，覆盖同组其他模式，禁止依赖恰好先恢复某一模式。依据宪法 II、IV、FR-004、FR-014、US2/AC2–3、SC-002、T019–T022、T135、T144、T156、T168 (contradicts)
- [X] T181 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在宿主先删除单模式映射再扩大到整组时沿用旧优先级的问题。在 `tests/test_win_chrome_actions_layout.lua` 延用 T180 的共享双窗和组合遍历，宿主按 `n` 或 `i` 依次注册 `j`、`jk`，仅短键 `nowait=true`。另一窗使用空串或 `!` 订阅两键，切入后先删单模式 `j`，立即以整组模式重建新 `j`，卸载后切回宿主分批输入。原生立即执行新 `j`，当前却等待并执行 `jk`。每版两模式合计 80/1280 组顺序不符。直接整组重绑与先删再建在当前接管方式下可留下相同的卸载前映射表，须同时核对两条路径和同模式重建，不以统一提升短键、覆盖用户回调或替换全局映射接口规避。覆盖 `x`、`s`、`o`、`c`、两种按键顺序、不同卸载顺序及重复切窗，每组隔离兄弟模式映射。依据宪法 II、IV、FR-004、FR-014、US2/AC2–3、SC-002、T019–T022、T135、T144、T156、T168、T180 (contradicts)
- [X] T182 CRITICAL [US4] 修复 `lua/devon/prompt.lua` 在进入插入模式途中取消提示导致后续按键误写宿主正文的问题。在 `tests/test_prompt_confirm.lua` 用真实附着界面，从普通模式两行 `line1`、`line2` 的首行第 0 列打开浮动或嵌入提示，打开前注册一次性 `InsertEnter` 回调调用 `close_all({client="draft"})`，另测直接 `cancel()`。回调内仍读到普通模式，当前提示已取消并释放，但宿主随后进入插入模式，单独输入 `j` 将首行改为 `line1j`。应与稳定进入插入模式后取消的对照一致，宿主保持普通模式，`j` 仅下移至第二行。核对原本处于插入模式、宿主已转移焦点、同批按键、取消一次及清理无残留。依据宪法 II、IV、V、FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、T044、T054、T056、T143、T155、T173 (contradicts)
- [X] T183 CRITICAL [US4] 修复 `lua/devon/prompt.lua` 的提交只依靠 `SafeState`、把下一批输入并入本次结果的问题。在 `tests/test_prompt_confirm.lua` 用真实附着界面分别打开默认值为 `draft` 的浮动及嵌入提示，稳定进入插入模式后由宿主临时屏蔽 `SafeState`。单独输入 `<CR>`，仅父驱动等待 300 毫秒，不向子进程轮询，再独立输入 `j`。当前仍为 `commit_requested`、回调零次，恢复事件后提交 `draftj`。应在同批输入排空后于文本锁外及时交付 `draft` 一次，独立按键归还宿主。保留同批粘贴、补全、重复回车、撤销及焦点转移对照，不修改宿主选项或引入轮询。依据宪法 V、FR-009、FR-014、FR-018、US4/AC2、SC-004、T044、T054、T134、T173 (contradicts)
- [X] T184 CRITICAL [US4] 修复 `lua/devon/log.lua` 首次创建临时缓冲区时尚未登记、越过客户端清理仍接受写入的问题。在 `tests/test_log.lua` 新建 `client="A"`、`flush_ms=0` 且未预写的日志，分别首次调用 `log:bufnr()` 和 `log:mount(w)`，其中 `w` 是显示宿主内容的 25×5 原生无边框浮窗。在一次性 `BufNew` 回调内仅清理 A，随后尝试 `append("late\n")`。当前清理成功后仍返回有效缓冲区或换走原窗口内容，且写出 `late`。保证已开始的分配可被清理，中止后恢复原绑定并回收本次写入权、登记和待处理资源。对照预先设加载态、正常挂载、失败重试、重复清理和其他客户端。依据宪法 V、FR-009、FR-010、FR-014、US4/AC2、US4/AC5、SC-004、SC-005、T043、T048、T054、T056、T148、T161、T169–T170 (contradicts)
- [X] T185 CRITICAL [US4] 修复 `lua/devon/buf.lua`、`lua/devon/win.lua` 和 `lua/devon/layout.lua` 在设置文件类型的重入期间遗漏接任者持有关系的问题。在 `tests/test_matrix_host.lua` 和 `tests/test_log.lua` 让 A 构造自动分配缓冲区且 `filetype="devoncase"` 的独立浮窗、分屏或单窗格布局。一次性 `FileType` 回调取 `b=ev.buf`，让 B 以 `bufnr=b`、`attachment="owned_display"` 打开另一浮窗，另测 B 的日志挂载到原生浮窗并写出 `successor`。构造返回后确认 B 已显示该缓冲区，仅清理 A。当前会一并删除 B 的窗口和缓冲区，日志路径则报仍有活动写入者。已接受的接管应允许 B 继续使用，无法安全接管时在改动宿主前拒绝。覆盖正常接管、失败回滚、独立清理、最后一次释放及底层写入冲突保护。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T048、T053、T056、T147、T159–T160、T171–T172 (contradicts)
- [X] T186 HIGH [US4] 修复 `lua/devon/prompt.lua` 在未收到 `ModeChanged` 且同批按键重新进入插入模式时无法完成取消的问题。在 `tests/test_prompt_confirm.lua` 以默认值 `draft` 打开浮动或嵌入提示，稳定进入插入模式后临时屏蔽 `ModeChanged`，一次输入 `<Esc>iX`。当前停在 `finishing`，草稿变为 `drafXt`，回调零次，恢复事件并按客户端清理仍遗留临时缓冲区。应正确识别本次退出，取消且只完成一次，归还输入和焦点，释放临时资源。对照正常事件、单独退出、迟到事件、焦点已转移及重复清理，不强改宿主选项或轮询。依据 FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、SC-005、T044、T054、T056、T143、T155、T173 (partial)
- [X] T187 HIGH [US4] 修复 `lua/devon/win.lua` 和 `lua/devon/guard.lua` 在独立窗口关闭过程中重入客户端清理、未销毁就撤销登记的问题。在 `tests/test_win_chrome_actions_layout.lua` 和 `tests/test_matrix_host.lua` 为 A 打开独立浮窗或分屏，记录窗口和自有缓冲区，在匹配窗口编号的一次性 `WinClosed` 回调里调用 `close_all({client="A"})`，再主动 `close()` 触发它。等待事件收尾后重复清理，当前两次均成功但缓冲区仍有效，句柄处于 `closed` 且可重开同一缓冲区。应完成销毁，清理遭拒时保留错误与重试能力。对照普通关闭可重开、单窗格布局、另一持有者仍在及重复销毁，保证关闭回调和最终释放均不重复。依据 FR-007、FR-008、FR-010、FR-014、US3/AC5、US4/AC5、SC-004、SC-005、T048、T056、T115、T159–T160 (partial)
- [X] T188 HIGH [US4] 修复 `lua/devon/log.lua` 显式传入缓冲区时最后一个挂载窗关闭后仍可见的直接读者不再更新的问题。在 `tests/test_log.lua` 和 `tests/test_status_health.lua` 分别以 `lent_display` 和 `buf.create_scratch()` 创建的 `owned_display` 作为日志构造参数，使用 `ambiwidth=double`、`icons="unicode"`、`flush_ms=0`。先设加载文字 `abcdefgh` 并确认已有独立写入权，再用 18 格和 8 格无边框窗显示同一缓冲区，只挂载窄窗。关闭窄窗并等待稳定后改为大写，当前失去写入权且宽窗停在 `... abc>`。应与自动分配对照一致，依次显示 `... abcdefgh` 和 `... ABCDEFGH`，诊断对应当前可见读者。核对换缓冲区、显式卸载、最后读者离开、宿主出借与接任写入者，禁止重新夺取已失效的写入权。依据 FR-008、FR-009、FR-012、FR-014、US4/AC1–2、US4/AC4、SC-004、T043、T046、T050–T054、T121、T131、T140、T172 (partial)
- [X] T189 HIGH [US3] 修复 `lua/devon/style.lua`、`lua/devon/win.lua` 和 `lua/devon/layout.lua` 在 0.12 经 `vim.fn.win_execute` 借用后台窗口首次打开时取错命令行高度的问题。在 `tests/test_win_chrome_actions_layout.lua` 用附着 80×24，隐藏状态栏及标签栏，A 页 `cmdheight=1`、前台 B 页为 6。用 `vim.fn.win_execute(A窗, "lua open()")` 在 A 首次打开不聚焦的 24×23 无边框浮窗及回差为 0 的自动双窗格浮动布局。当前 0.12 成功打开却只有 18 行和单窗格。同条件 `nvim_win_call` 可干净延后，0.13 两条路径均为 23 行和 `vertical`。应按所属页实际空间计算，无法核实时干净延后，恢复可测后验证实际内径、方向和详情窗口。覆盖仅改标题、显式及推断目标页、重新展示、前台焦点与视口。依据 FR-005、FR-006、FR-014、US3/AC2–3、SC-003、T025、T031–T034、T099、T129、T174 (partial)
- [X] T190 HIGH [US5] 修复 `lua/devon/testing.lua` 和 `lua/devon/style.lua` 在 0.12 跨协程嵌套借窗和 `win_execute` 返回后未恢复真实前台有效高度的问题。在 `tests/test_testing_grid_preview.lua` 用附着 80×24、`laststatus=2`、`showtabline=0`，A、B、C 页命令行高分别为 6、4、4 并停在 C。用 `nvim_win_call` 借 A，在回调中以 `coroutine.wrap` 或 `coroutine.resume` 再借 B，静默执行 `with_size(40,3,function() end,{notify=false})`。另测 `vim.fn.win_execute` 直接借 A 执行该往返。当前回到 C 立即读到 6，普通窗高 19，但请求 23 行的无边框浮窗只得 17 行，应为 4、19、19。验证最外层返回时机、内页主动写 1、后续宿主写入、通知开关、异常首错、调试钩子、上次访问页及观察器释放。保留空借窗、同线程嵌套与 0.13 对照。依据 FR-005、FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T130、T139、T164、T176 (partial)
- [X] T191 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `with_size` 在普通前台页往返后污染分屏和视口的问题。在 `tests/test_testing_grid_preview.lua` 用单页附着 80×24、`laststatus=2`、`showtabline=0`、`cmdheight=4`，填入 100 行，记原窗 W，执行 `:split` 和 `:resize 6` 后切回 W。两窗的光标行和首行分别设为 20/18、40/38，重绘后直接调用 `with_size(40,8,function() end,{notify=false})` 再重绘。当前四版高度由 12/6 变成 17/1，首行从 18/38 变成 17/40。另测 `:vsplit`、`:vertical resize 21` 后 40×3 往返。对未主动调整的窗口恢复真实尺寸、分隔线和独立视口，保留宿主主动修改、结构变化、窗口身份、焦点和首错，覆盖正常、异常、嵌套及静默 0 次或开启 2 次完整通知。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T165、T177 (partial)

## Phase 19: Convergence

- [X] T192 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在录制事件内切窗后漏派同批按键的问题。在 `tests/test_win_chrome_actions_layout.lua` 扩展 `host_redirect`，附着双窗共享内容 `a`，关闭超时，仅另一窗订阅 `mode="!"`、`key="jk"`、`help_key=false`。宿主稳定进入插入或命令行模式后一次输入 `<F4>jk`，由 `<F4>` 执行 `normal! qaq`，分别在非嵌套的 `RecordingEnter`、`RecordingLeave` 中切入订阅窗，确认映射返回前已切窗。当前动作零次，正文变为 `jka` 或命令行出现 `jk`。应只命中一次并保留原文及空命令行。另列显式触发 `WinScrolled` 的对照，覆盖反向切出、未切窗、`User`、`BufNew`、后续输入及卸载，不全局拦截输入。依据宪法 II、IV、FR-003、FR-004、FR-014、FR-018、US2/AC2–3、SC-002、T019–T022、T097、T136–T137、T167、T179 (contradicts)
- [X] T193 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在动作立即响应、增加同前缀动作或使用特殊键时卸载后改变宿主优先级的问题。在 `tests/test_win_chrome_actions_layout.lua` 扩展 `remap_matrix` 和 `remap_input`。沿用 T181 宿主先设 `j` 再设 `jk`、仅短键立即响应，另一窗整组订阅两键并均设 `nowait=true`。切入后删单模式 `j` 再整组重建立即响应的 `j`，卸载回宿主分批输入。原生立即执行新 `j`，当前等到 `jk`，四版各有 240/3840 组顺序不符。默认动作另测先订阅原未映射的 `jz` 或将长键换为 `j<Tab>`。核对 `n/i/x/s/o/c`、直接整组重绑、同模式重建、兄弟模式和真实输入，保留用户新回调及原生等待语义。依据宪法 II、IV、FR-004、FR-014、US2/AC2–3、SC-002、T019–T022、T144、T156、T168、T180–T181 (contradicts)
- [X] T194 CRITICAL [US4] 修复 `lua/devon/prompt.lua` 在回车后同批执行返回空串的表达式映射时吞入下一批按键的问题。在 `tests/test_prompt_confirm.lua` 扩展 `prompt_commit_without_safe_state`，宿主两行文字，浮动及嵌入提示默认 `draft`，插入模式缓冲区映射 `<F3>` 以 `expr=true` 执行 `vim.wait(10)` 后返回空串。正常事件下同批输入 `<CR><F3>`，仅父驱动等待 300 毫秒，再独立输入 `j`。当前交付 `draftj` 且宿主仍在首行，应在锁外交付 `draft` 一次并让宿主移到第二行。交叉检查屏蔽 `SafeState` 的单映射正常对照及两种事件配置下的 `<CR><F3><CR>`、`<CR><F3><F3>`，保留同批粘贴、补全和取消，清除观察器且不干扰后续输入。依据宪法 V、FR-009、FR-014、FR-018、US4/AC2、SC-004、SC-005、T044、T054、T134、T183 (contradicts)
- [X] T195 CRITICAL [US4] 修复 `lua/devon/buf.lua`、`lua/devon/log.lua` 和 `lua/devon/render.lua` 在命名临时缓冲区期间丢失另一客户端持有权的问题。在 `tests/test_log.lua`、`tests/test_table_tree.lua` 和 `tests/test_matrix_host.lua` 让 A 首次调用 `log:bufnr()`，或把未指定缓冲区的日志、表格、树挂载到 25×5 无边框窗。在早于 `FileType` 的一次性 `BufFilePost` 内由 B 调用 `devon.win.new("float",{client="B",enter=false,bufnr=ev.buf,attachment="owned_display"}):open()`。当前 `close_all({client="A"})` 删除 B 已打开的窗口和缓冲区，重开报缓冲区无效。应在命名前保护持有关系，无法安全接纳时在改动宿主前拒绝。覆盖失败回滚、B 先释放与最后持有者回收，保证成功接纳的 B 独立可用。依据宪法 III、FR-008–FR-010、FR-014、US4/AC2、US4/AC5、SC-004、SC-005、T147、T159、T170、T172、T184–T185 (contradicts)
- [X] T196 CRITICAL [US1] 修复 `lua/devon/guard.lua`、`lua/devon/confirm.lua` 和 `lua/devon/prompt.lua` 在文本锁下取消或清理遇到 `E565` 后只等 `SafeState` 的问题。在 `tests/test_prompt_confirm.lua` 用附着界面暂时屏蔽 `SafeState`，为确认接入可计数退订的 `cancel_on`，以 `l<F3>` 在普通模式表达式映射内调用 `h:cancel()` 或同步撤销并通知，返回空串。父驱动等待 500 毫秒后当前 `is_open()` 为假但阶段仍为 `open`，临时窗占焦点，结果与退订均零次。另测浮动及嵌入提示在插入表达式映射中调用按客户端 `close_all`，当前成功返回后在锁外重试仍未关闭。应保留待清理对象直到锁外完成，按序仅交付一次取消、关闭、完成并退订，覆盖正常事件、首错、迟到输入与新实例隔离。依据 FR-001、FR-002、FR-009、FR-010、FR-014、US1/AC2、US1/AC4、US4/AC5、SC-001、SC-004、SC-005、T008、T013–T015、T054、T056、T154、T187 (contradicts)
- [X] T197 HIGH [US3] 修复 `lua/devon/style.lua`、`lua/devon/win.lua`、`lua/devon/layout.lua` 与 `lua/devon/testing.lua` 仅识别部分 `win_execute` 借窗入口的问题。在 `tests/test_win_chrome_actions_layout.lua` 和 `tests/test_testing_grid_preview.lua` 复用 T189、T190 的附着场景，将直接调用分别换成 `vim.api.nvim_call_function("win_execute",{w,cmd})`、`vim.fn.call("win_execute",{w,cmd})` 及 Vimscript `call win_execute(...)`。0.12 三版在 A/B 命令行高 1/6 时首次打开仍得 18 行和单窗格，应为 23 行和 `vertical` 或无法测量时干净延后。另测 A/B/C 高 6/4/4，借 A 静默往返 40×3，回 C 立即读到命令行、普通窗、浮窗为 6/19/17，应为 4/19/19。保留 `vim.fn.win_execute`、`nvim_win_call`、普通函数和 0.13 正常对照，覆盖嵌套、异常、宿主写入和调试钩子恢复。依据 FR-005、FR-006、FR-014、FR-015、US3/AC2–3、US5/AC1、SC-003、SC-005、T129、T174、T189–T190 (partial)
- [X] T198 HIGH [US4] 修复 `lua/devon/prompt.lua` 同时缺少退出事件时同批重新进入插入模式导致取消悬挂的问题。在 `tests/test_prompt_confirm.lua` 扩展 T186，附着界面分别打开默认 `draft` 的浮动和嵌入提示，稳定进入插入模式后临时设 `eventignore=ModeChanged,InsertLeave` 或 `all`，一次输入 `<Esc>iX`。等待 100 毫秒后当前仍在临时缓冲区插入，阶段为 `finishing`，文字变为 `drafXt`，回调零次，恢复事件后按客户端清理仍无法释放。应完成一次取消，释放临时对象并归还后续输入，已转移焦点时不抢回。保留仅屏蔽 `ModeChanged`、正常退出、迟到事件及重复清理对照，不改宿主选项或引入轮询。依据 FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、SC-005、T044、T054、T056、T173、T186 (partial)
- [X] T199 HIGH [US4] 修复 `lua/devon/win.lua`、`lua/devon/layout.lua` 和 `lua/devon/guard.lua` 对正在分配缓冲区的窗口和布局漏做按客户端清理的问题。在 `tests/test_matrix_host.lua` 和 `tests/test_win_chrome_actions_layout.lua` 让 A 构造自动分配且 `filetype="devoncase"` 的独立浮窗、分屏及单窗格布局，分别在一次性 `BufNew` 或 `FileType` 回调内执行 `devon.close_all({client="A"})`。当前清理成功返回但 `ev.buf` 依旧有效且返回的句柄仍可打开。使已开始的分配可中止，回滚登记和未共享资源，避免迟到打开。验证宿主窗口和缓冲区不变、B 仍可用，覆盖普通构造、清理失败重试及重复销毁。依据 FR-007、FR-008、FR-010、FR-014、US4/AC5、SC-004、SC-005、T048、T056、T184–T185、T187 (partial)
- [X] T200 HIGH [US4] 修复 `lua/devon/render.lua` 与 `lua/devon/guard.lua` 在表格和树首次分配自有临时缓冲区时漏掉无参数清理的问题。在 `tests/test_table_tree.lua` 和 `tests/test_matrix_host.lua` 让 A 将未指定缓冲区的表格或树挂载到显示宿主内容的 25×5 原生无边框窗。在一次性 `BufNew` 回调中执行 `devon.close_all()`，随后调用 `set_state("loading","late")`。当前清理后仍替换宿主内容并显示 `... late`，显式指定客户端清理和日志对照均会中止。应识别在建的自有临时对象，撤销挂载并释放相应登记、持有和写入权，保留出借缓冲区与无关对象，验证清理失败重试和正常挂载。依据 FR-009、FR-010、FR-014、US4/AC5、SC-004、SC-005、T170、T184 (partial)
- [X] T201 HIGH [US4] 修复 `lua/devon/log.lua` 混用布局和直接挂载时提前释放独立写入权的问题。在 `tests/test_log.lua` 和 `tests/test_status_health.lua` 沿用 T188 的显式出借或自有缓冲区 `b`、18 格及 8 格读窗和加载文字 `abcdefgh`。先打开 `devon.layout.new({client="pane",panes={{name="p",bufnr=b,attachment="lent_display",widget=log}}})` 创建的布局，再 `log:mount(narrow)`，依次关闭布局和窄窗。当前宽窗停在 `... abc>`，改为大写后仍不更新，图标回退诊断也消失。另测直接 `attach(ctx)` 的 12 格窗先调用 `on_dispose` 登记的释放函数、相反释放顺序及自动分配，保留纯原生窗对照。应按可见读者重算宽度和诊断，继续显示完整新内容，显式卸载、撤销或接任后不得夺回写入权。依据 FR-008、FR-009、FR-012、FR-014、US4/AC1–2、US4/AC4、SC-004、SC-005、T121、T131、T140、T172、T188 (partial)
- [X] T202 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `with_size` 在跨页往返后改变后台分屏尺寸和视口的问题。在 `tests/test_testing_grid_preview.lua` 沿用 T191 的附着 80×24、`laststatus=2`、`showtabline=0`，A、B 两页 `cmdheight=4`。A 页用 `:split` 和 `:resize 6` 得到 12/6 行，光标行 20/40、首行 18/38，转到 B 执行 `with_size(40,8,function() end,{notify=false})` 后返回 A 并重绘。0.12 三版高度变为 17/1、首行变为 17/40，0.13 空回调正常。改为回调内切到 A 或访问 A 后回 B，四版均复现。恢复未主动改变的原有页面、分屏和各窗视口，保留宿主主动写入、结构变化及焦点，覆盖异常、嵌套和两种通知设置。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T165、T177、T191 (partial)
- [X] T203 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `with_size` 将非嵌套事件内切窗造成的自动扩宽误当成宿主主动调整的问题。在 `tests/test_testing_grid_preview.lua` 沿用 T191 的 80×24 竖分屏，执行 `:vertical resize 21` 后回原窗 W，确认宽度 58/21。以 `with_size(40,3,function() end,{notify=true})` 往返，在一次性非嵌套 `VimResized` 中切到另一窗再切回 W。当前恢复为 60/19，静默模式在回调中触发非嵌套 `User` 做相同切换也复现，直接在回调内切换则保持 58/21。应区分 `winwidth` 自动调整与显式改宽至 14 列，保留主动改宽、窗口身份、焦点与独立视口，验证异常首错及静默零次、开启两次完整通知。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T165、T177、T191 (partial)

## Phase 20: Convergence

- [X] T204 CRITICAL [US1] 修复 `lua/devon/confirm.lua` 在活动请求的外部成员查询返回后只核对所属窗、遗漏确认窗自身失效的问题。在 `tests/test_prompt_confirm.lua` 从可见的 40×8 无边框浮窗打开确认，绑定外部来源的 `x`，记录模型通知和退订。同批输入 `l<F4><F5><CR>`，由局部 `<F4>` 触发一次模型通知，仅本次 `_membership` 在返回 `true,true` 前隐藏确认窗，`<F5>` 读到仍隐藏再重显，两键均不调用 `is_open()`。四版仍交付肯定答复。应在查询返回时记住已观察到的失效，依次取消、关闭、完成为否，再退订一次。对照隐藏所属窗、始终可见、重入及查询报错，区分正常销毁界面后的最终授权查询。依据宪法 V、FR-001、FR-002、FR-014、US1/AC1–2、US1/AC4、SC-001、T008、T011–T015、T133、T154、T166、T178 (contradicts)
- [X] T205 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在宿主映射内临时进入普通模式、非嵌套回调切窗后遗漏外层输入归属的问题。在 `tests/test_win_chrome_actions_layout.lua` 扩展 `host_redirect`，双窗共享正文 `a`，关闭超时，仅另一窗订阅 `mode="!"`、`key="jk"`、`help_key=false`。稳定进入插入或命令行模式后输入 `<F4>jk`，由局部 `<F4>` 执行 `normal! vv`，在一次性非嵌套 `ModeChanged` 中切入订阅窗，核实映射返回前已切窗。四版动作零次，正文变为 `jka` 或命令行出现 `jk`，反向切出时 `<F4>j` 阻塞。应按实际接收窗命中一次或立即交还宿主。交叉验证显式触发 `FocusGained`、原有录制与 `User`、未切窗、原生读键、重绑及卸载，不全局拦截输入。依据宪法 II、IV、FR-003、FR-004、FR-014、FR-018、US2/AC2–3、SC-002、T019–T022、T104、T136–T137、T167、T179、T192 (contradicts)
- [X] T206 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在跨模式共享前缀并重绑长键后改变宿主短键优先级的问题。在 `tests/test_win_chrome_actions_layout.lua` 扩展 `remap_input` 和 `remap_matrix`，共享双窗并关闭超时，依次设置局部插入模式 `jk`、`jkl` 及命令行模式 `j`、`jk`，除 `jkl` 外均设 `nowait=true`。另一窗用 `!` 依次订阅 `jk`、`jkl`，切入后直接用 `!` 重绑 `jkl`，卸载再切回宿主。进入命令行后分批输入 `j`、`k`、`l`。原生首键等待，命中命令行 `jk` 并留下 `l`，四版当前立即命中 `j` 并留下 `kl`。保留新回调及未改键的原生等待次序，覆盖不重绑、先删再建、兄弟模式、分开卸载与切窗顺序，核对实际输入和阻塞状态。依据宪法 II、IV、FR-004、FR-014、US2/AC2–3、SC-002、T019–T022、T144、T156、T168、T180–T181、T193 (contradicts)
- [X] T207 CRITICAL [US4] 修复 `lua/devon/buf.lua` 在 `nvim_create_buf` 返回前漏记其他客户端持有权及失败回滚误删已有显示的问题，联查 `lua/devon/win.lua`、`lua/devon/log.lua` 和 `lua/devon/render.lua`。在 `tests/test_log.lua`、`tests/test_table_tree.lua` 和 `tests/test_matrix_host.lua` 将 T195 的接管时机提前至一次性 `BufNew`。A 首调未指定缓冲区日志的 `log:bufnr()`，B 在回调内用 `win.new("float",{client="B",enter=false,bufnr=ev.buf,attachment="owned_display"}):open()` 成功打开。四版清理 A 后 B 的窗和缓冲区均失效。另让 B 将该缓冲区作为日志显示，挂载原生窗并写入加载文字，当前 A 构造报错后回滚也删除 B。须保留已接纳的 B 及其写入权，无法安全接纳时在改动宿主前拒绝。覆盖双方释放顺序、失败重试、最后持有者回收及 `BufFilePost` 对照。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T147、T159、T184–T185、T195、T199 (contradicts)
- [X] T208 CRITICAL [US4] 修复 `lua/devon/log.lua`、`lua/devon/render.lua` 和 `lua/devon/buf.lua` 在归还原生窗口受阻时丢失宿主分屏或重试信息的问题。在 `tests/test_log.lua`、`tests/test_table_tree.lua` 和 `tests/test_matrix_host.lua` 让 A 的日志、表格或树直接挂载到显示 `HOST` 的 25 列原生右分屏，写入加载文字后由宿主开启该窗 `winfixbuf`，执行 `close_all({client="A"})`。四版首报 `E1513`，自有临时缓冲区被删并连带关闭宿主窗口。改用出借显示缓冲区时窗口尚在，解除限制后重试却不恢复原缓冲区。应保留首错、原生窗口、宿主选项及待恢复关系，解除限制后重试恢复原缓冲区和视口，最后回收自有资源。覆盖原生浮窗、正常清理、重复清理、宿主改绑及其他写入者接任。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T042、T048、T053–T056、T170、T184、T200 (contradicts)
- [X] T209 HIGH [US3] 修复 `lua/devon/style.lua`、`lua/devon/win.lua`、`lua/devon/layout.lua` 和 `lua/devon/testing.lua` 对纯 Vimscript 经 `v:lua` 或 `luaeval()` 借窗入口的识别与恢复。在 `tests/test_win_chrome_actions_layout.lua` 的 `first_open_in_temporary_tab` 和 `tests/test_testing_grid_preview.lua` 的 `native_command_borrow` 中，由附着驱动直接通过 `nvim_exec2` 执行 `call win_execute(A窗, "call v:lua.go()")` 或 `call win_execute(A窗, "call luaeval('go()')")`，接着在同一脚本读取 `&cmdheight`。0.12 三版在 80×24 无两栏、A/B 高 1/6 时首次浮窗为 18 行且布局为单窗格，应为 23 行和竖排或干净延后。常显状态栏、A/B/C 高 6/4/4 时借 A 静默往返 40×3，回 C 仍读到 6。同高 4/4/4 且回调把 A 写成 1 时仍读到 1。两者等待后下一次请求均未恢复至 4。保留 A 的主动写入，核对后续实际几何、焦点和调试钩子。区分已记录的 `:lua` 同高短暂读值，保留普通调用、异常、嵌套及 0.13 对照。依据 FR-005、FR-006、FR-014、FR-015、US3/AC2–3、US5/AC1、SC-003、SC-005、T174、T189–T190、T197 (partial)
- [X] T210 HIGH [US3] 修复 `lua/devon/win.lua` 和 `lua/devon/layout.lua` 在 0.13 缺少选项和窗口缩放通知时漏掉命令行高度持久变化的问题。在 `tests/test_win_chrome_actions_layout.lua` 附着 80×22，设 `laststatus=0`、`showtabline=0`、`cmdheight=1`，打开不聚焦的 24×23 无边框浮窗及回差为 0 的自动双浮布局。稳定后仅屏蔽 `WinResized`，在非嵌套 `User` 中将命令行增至 4，等 100 毫秒，恢复事件后重绘再等 100 毫秒。0.13.0 仍为 21 行和竖排，应自动变为 18 行和单窗格，调回 1 后恢复。覆盖 0.12 三版、正常事件、后台页及无变化时零重复刷新，保持宿主事件配置、窗口身份、视口与焦点。依据 FR-005、FR-006、FR-014、US3/AC1–2、SC-003、T025、T031–T034、T175 (partial)
- [X] T211 HIGH [US4] 修复 `lua/devon/prompt.lua` 在嵌套等待耗尽一次性唤醒且退出事件受限时取消悬挂的问题。在 `tests/test_prompt_confirm.lua` 用附着界面从宿主两行正文首行打开默认值 `draft` 的浮动和嵌入提示。第一组屏蔽 `SafeState,ModeChanged`，在一次性 `InsertEnter` 中按客户端调用 `close_all` 再 `vim.wait(10)`。第二组在稳定插入后屏蔽 `SafeState,ModeChanged,InsertLeave`，同一次请求内清理再 `vim.wait(20)`。四版父驱动静候 300 毫秒后仍分别为 `open`、`finishing`，回调零次，临时缓冲区有效。再输入 `j` 分别变为 `draftj` 或吞掉宿主移动。须在不依赖下一键或主动恢复事件的情况下仅取消一次并释放资源，后续 `j` 使宿主进入第二行。保留正常事件、重入、焦点已转移及重复清理对照，不改宿主选项或引入轮询。依据 FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、SC-005、T044、T054、T056、T173、T182、T186、T196、T198 (partial)
- [X] T212 HIGH [US4] 修复 `lua/devon/log.lua` 在首次写入晚于挂载时提前停止直接读者更新的问题。在 `tests/test_log.lua` 的 `mixed_readers` 和 `tests/test_status_health.lua` 沿用 T188 的显式 `lent_display` 或 `buf.create_scratch()` 自有显示、双宽歧义字符、Unicode 图标和零刷新延迟。先取 `log:bufnr()` 让 18 格与 8 格无边框窗直接显示，只挂载窄窗，再首次设置加载文字 `abcdefgh`。关闭窄窗并等待后改为大写。四版宽窗停在 `... abc>`，六条回退诊断归零。应依次显示 `... abcdefgh` 和 `... ABCDEFGH`，诊断对应仍可见的读者。覆盖自动分配、先写后挂、换缓冲区、最后读者离开及布局混用，显式卸载、撤销或接任后不得重新夺权。依据 FR-008、FR-009、FR-012、FR-014、US4/AC1–2、US4/AC4、SC-004、SC-005、T121、T131、T140、T172、T188、T201 (partial)
- [X] T213 HIGH [US4] 在 `tests/test_matrix_host.lua` 的 `health_report` 从启动本次检查前按单调时钟计算总时限，等待和接受完整报告时均复核截止时间。扩展 `check_report_reader`，复用已有 `health://` 窗与完整样本，在启动函数中安排 `vim.schedule(function() vim.wait(2110) write(sample,true) end)`。0.13.0 使用默认 2000 毫秒限制仍在约 2110 毫秒后报成功，0.12 三版正确超时。另以 50 毫秒限制在启动函数同步等 120 毫秒再写，四版均误判成功。超时须可识别且保留最后观察值，覆盖即时、限时内异步、过期、旧报告、窗口或缓冲区失效、内容不符和原报告保留，避免放宽时限。依据 FR-012、FR-014、US4/AC4、SC-004、SC-005、T046、T050、T062 (partial)
- [X] T214 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `with_size` 在可用宽度小于 `winwidth` 或切焦往返时误判宿主主动改宽的问题。在 `tests/test_testing_grid_preview.lua` 的 `split_roundtrip` 复用 T203 的附着 80×24、常显状态栏、无标签栏、命令行高 4，竖分屏后设新窗宽 21 再回原窗 W。临时改为 20×3，在回调内直接切至新窗再回 W，另测非嵌套 `User` 及开启通知时一次性 `VimResized` 内切换。四版重绘后 58/21 列变成 78/1。初始改为 67/12 列、临时 40×3 时又变为 60/19。须恢复未主动调整的各窗尺寸与独立视口，保留显式改宽 14 列、结构变化、焦点及首错。覆盖未切焦、原 40×3 对照和两种通知次数。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T191、T202–T203 (partial)
- [X] T215 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `with_size` 在非默认 `splitkeep` 下把自动挪动的光标当成主动移动的问题。在 `tests/test_testing_grid_preview.lua` 扩展 `split_roundtrip`，附着 80×24、`laststatus=2`、`showtabline=0`、`cmdheight=4`，先设 `splitkeep=topline` 或 `screen`。沿用 T191 的 100 行、横分屏 12/6 行，原窗与新窗的光标行和首行分别为 20/18、40/38。回原窗重绘，静默往返 40×8，空回调后重绘。四版原窗光标分别变为第 18 或 21 行。另测单窗及竖分屏 58/21 列往返 40×3。未主动修改时须恢复各窗光标、首行和焦点，保留宿主主动移动、滚动、正文更改及原选项，覆盖默认 `cursor`、后台页、异常和通知开关。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T191、T202 (partial)

## Phase 21: Convergence

- [X] T216 CRITICAL [US1] 在 `lua/devon/confirm.lua` 的 `_attempt` 和 `open` 中，确认窗已创建但请求仍处于 `opening` 时也要记住界面失效。在 `tests/test_prompt_confirm.lua` 以可见的 40×8 无边框浮窗为所属窗，绑定外部来源和撤销令牌。第二次 `_membership` 在返回 `true,true` 前隐藏刚创建的确认窗，紧接着的 `is_cancelled` 读到隐藏、重显窗口并返回 `false`。四版均返回仍可操作的句柄，输入 `l<CR>` 后完成为真。应在查询返回时永久否决该请求，只完成一次且结果为否，两个订阅各释放一次。对照同样隐藏所属窗、始终可见、尚未建窗的首次查询和正常拆窗后的最终授权。依据宪法 V、FR-001、FR-002、FR-014、US1/AC1–2、US1/AC4、SC-001、T013–T015、T166、T204 (contradicts)
- [X] T217 CRITICAL [US1] 修复 `lua/devon/confirm.lua` 的 `_model_changed` 批量核查只记录当前被查询请求的界面失效。在 `tests/test_prompt_confirm.lua` 让同源请求 x、y 依次打开，共用可见的 40×8 浮动所属窗，y 居前。输入 `l<F4><CR>`，由 y 的局部 `<F4>` 同步依序通知两个订阅。仅在本批 `_membership(x)` 中隐藏所属窗并返回 `true,true`，`_membership(y)` 读到隐藏后重显并返回 `true,true`。四版均为 x 取消、y 肯定。只隐藏 y 的确认窗也误放行。每个可重入查询返回时须记录本批已存在且实际受影响的请求，不能由下一次查询恢复授权。验证按顺序取消、关闭、完成为否再退订，保留始终可见、无关请求、重入新建及首错对照。依据宪法 V、FR-001、FR-002、FR-014、US1/AC1–2、US1/AC4、SC-001、T096、T103、T117、T154、T178、T204 (contradicts)
- [X] T218 CRITICAL [US2] 修复 `lua/devon/actions.lua` 的 `watch_focus` 在命令行内容变化回调切窗后遗漏同批输入归属。在 `tests/test_win_chrome_actions_layout.lua` 的 `actions_host_redirect` 让双分屏共享正文 `a`，关闭超时，仅另一窗订阅 `mode="!"`、`key="jk"`、`help_key=false`。从宿主输入冒号，命令行稳定后注册一次性非嵌套 `CmdlineChanged` 切入订阅窗，同批输入 `ajk`。四版已切窗却命中零次并留下 `ajk`，直接在订阅窗则命中一次且只留 `a`。反向切出输入 `aj`，90 毫秒后仍阻塞。按实际接收窗分发或立即归还宿主，覆盖未切窗、无订阅、原生读键、重绑和卸载，另测 `<F4>` 触发非嵌套 `FocusLost` 的插入与命令行切窗，不全局接管输入。依据宪法 II、IV、FR-003、FR-004、FR-014、FR-018、US2/AC2–3、SC-002、T019–T022、T136–T137、T179、T192、T205 (contradicts)
- [X] T219 CRITICAL [US2] 修复 `lua/devon/actions.lua` 的 `arrange_separate_modes` 遇到立即响应动作时跳过跨模式优先级保护。在 `tests/test_win_chrome_actions_layout.lua` 扩展 `actions_sibling_prefix_restore`，沿用 T206 的双窗、关闭超时及宿主插入模式 `jk`、`jkl` 和命令行 `j`、`jk` 的注册顺序，仅把两个 `!` 动作都设为 `nowait=true`。切入后直接用 `!` 重绑 `jkl`，卸载返回，再在命令行分批输入 `j`、`k`、`l`。四版原生首键等待后执行命令行 `jk` 并留 `l`，当前立即执行 `j` 并留 `kl`。互换命令行两键注册顺序并改为重绑 `jk`，插入模式又会执行旧 `jkl`。保留新回调、原生等待和未改键排序，覆盖直接重绑、先删再建、不重绑、不同卸载顺序、切窗和默认动作。依据宪法 II、IV、FR-004、FR-014、US2/AC2–3、SC-002、T019–T022、T168、T180–T181、T193、T206 (contradicts)
- [X] T220 CRITICAL [US4] 修复 `lua/devon/buf.lua`、`lua/devon/win.lua` 与 `lua/devon/layout.lua` 清理自动分配的 `owned_editable` 时删除其他客户端草稿的问题。在 `tests/test_win_chrome_actions_layout.lua` 的 `window_shared_owned_editable_attachment` 和 `tests/test_matrix_host.lua` 让 A 以 `attachment="owned_editable"` 自动分配并打开浮窗、分屏或单窗格布局。B 通过 `win.new("float",{client="B",bufnr=b,enter=false})` 打开同一缓冲区并写入草稿。四版 `close_all({client="A"})` 成功返回后，B 的窗口、缓冲区及正文均消失。须保留已接纳的编辑窗、内容与可编辑状态，无法安全支持的绑定在接纳前拒绝。覆盖两种释放顺序、最后编辑窗关闭后锁定、最后持有者回收、调用者预建缓冲区及 `owned_display` 对照。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T048、T053、T056、T159、T185、T207 (contradicts)
- [X] T221 CRITICAL [US4] 在 `lua/devon/buf.lua`、`lua/devon/log.lua`、`lua/devon/render.lua` 中保留同一原生窗口连续接管时的原始宿主缓冲区和视口。在 `tests/test_matrix_host.lua` 沿用 T208 的 25 列右分屏及 `HOST` 正文，关闭 `winfixbuf`，让 A、B 的日志、表格或树均不指定缓冲区，依次 `mount(w)` 并写入加载文字。两者显示缓冲区不同，四版先清理 A 时 B 仍正常，随后清理 B 却关闭宿主分屏。立即先清 B 再清 A 可恢复，接任后触发 `SafeState` 并等 25 毫秒则两种顺序都会关窗。须在自然卸载和主动清理间保留恢复关系，保护现任写入者，最后归还原窗并回收自有显示。覆盖混合组件、宿主改绑、接任失败和原有受阻重试。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T042、T048、T053–T056、T184、T200、T208 (contradicts)
- [X] T222 HIGH [US3] 修复 `lua/devon/win.lua` 的 `_watch_geometry` 在 `laststatus=1` 且普通窗数量改变时漏测实际状态栏占行的问题，联查 `lua/devon/style.lua` 和 `lua/devon/layout.lua`。在 `tests/test_win_chrome_actions_layout.lua` 附着 80×21，设 `showtabline=0`、`cmdheight=1`，打开不聚焦的 24×22 无边框浮窗与回差为 0 的自动双浮布局。仅屏蔽 `WinResized`，在非嵌套 `User` 回调中从原宿主向右打开普通分屏，等 100 毫秒，恢复事件并重绘再等 100 毫秒。四版宿主已由 20 行减至 19 行，浮窗仍为 20 行且布局仍竖排，直接分屏则为 19 行和单窗格。须在状态栏出现及消失后自动恢复正确高度与方向，覆盖正常事件、后台页、无变化时零重复刷新，保留窗口身份、视口、焦点与宿主选项。依据 FR-005、FR-006、FR-014、US3/AC1–2、US3/AC5、SC-003、T025、T031–T034、T175、T210 (partial)
- [X] T223 HIGH [US4] 修复 `lua/devon/prompt.lua` 的 `ignored` 和 `_begin_finish` 仅依据全局事件屏蔽判断退出时机的问题。在 `tests/test_prompt_confirm.lua` 以附着界面打开默认值 `draft` 的浮动和嵌入提示，稳定插入后设 `vim.o.eventignore="ModeChanged"` 和提示窗 `vim.wo.eventignorewin="InsertLeave"`。同批输入 `<Esc>iX`，静候 300 毫秒，四版仍为 `finishing`，临时正文变成 `drafXt`。全局改为 `ModeChanged,SafeState`，局部仍屏蔽 `InsertLeave`，只输入 `<CR>` 也不交付，临时缓冲区仍有效。按实际可触发的事件完成一次取消或提交，保留后续输入归属，释放临时资源，不依赖再按键、轮询或改动两级选项。覆盖全局统一屏蔽、正常事件、客户端清理与焦点转移。依据 FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、SC-005、T044、T054、T056、T173、T186、T198、T211 (partial)
- [X] T224 HIGH [US4] 修复 `lua/devon/log.lua` 在显式显示缓冲区挂载后才打开直接读者时停止更新的问题。在 `tests/test_log.lua` 和 `tests/test_status_health.lua` 的 `mixed_readers` 沿用 T212 的 `lent_display` 和调用者用 `buf.create_scratch()` 创建的 `owned_display`，双宽歧义字符、Unicode 图标、零刷新延迟。先挂载 8×3 无边框窄窗，再用 `log:bufnr()` 打开 18×3 直接读者，首次写入加载文字 `abcdefgh`。关闭窄窗、触发 `SafeState` 并等待后改为大写。四版宽窗一直停在 `... abc>`，回退诊断从 6 条降到 0 条。应像自动分配和先开宽窗的对照一样，依次显示 `... abcdefgh` 和 `... ABCDEFGH`，保留有效诊断。覆盖换缓冲区、最后读者离开、显式卸载、撤销和接任，失去写入权后不得重夺。依据 FR-008、FR-009、FR-012、FR-014、US4/AC1–2、US4/AC4、SC-004、T121、T131、T140、T188、T201、T212 (partial)
- [X] T225 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `keep_frame_changes` 在命令行高度变化时把宿主主动滚动当成自动滚动的问题。在 `tests/test_testing_grid_preview.lua` 扩展 `split_roundtrip`，使用附着 80×24、`laststatus=2`、`showtabline=0`、`cmdheight=4`、`splitkeep=cursor`、100 行正文及 T191 的横、竖分屏。原窗 W 的光标行和首行为 20/18。在 `with_size(40,20,...)` 回调里先将命令行高度设为 2，再对 W 调用 `winrestview({lnum=20,topline=15})` 并重绘。四版两种通知设置下回调内均为 20/15，退出重绘后高度正确为 2，首行却回到 18。仅滚动时能保留 15。保留可区别于自动变化的主动滚动，覆盖仅改高度、仅滚动、调分隔线、独立视口、焦点、异常首错和通知次数。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T191、T202、T214–T215 (partial)

## Phase 22: Convergence

- [X] T226 CRITICAL [US1] 在 `lua/devon/confirm.lua` 的 `_observe` 处理窗口事件时记住已创建的确认窗失效。在 `tests/test_prompt_confirm.lua` 保留底层普通窗，以可见的 40×8 无边框浮窗为所属窗。给确认窗绑定局部 `<F4>`，依次隐藏确认窗、切到底层窗、重显确认窗并切回。一次性 `WinEnter` 记录已隐藏，全程不调用 `is_open()`。同批输入 `l<F4><CR>`，四版均确认、关闭并完成为真。应如隐藏所属窗一样取消、关闭、完成为否且各退订一次。对照两窗始终可见的正常切换、建窗前和主动拆窗后的最终授权。依据宪法 V、FR-001、FR-002、FR-014、US1/AC1–2、US1/AC4、SC-001、T133、T153–T154、T166、T178、T204、T216–T217 (contradicts)
- [X] T227 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在 `CmdlineChanged` 期间使同批已解析的映射失效的问题。在 `tests/test_win_chrome_actions_layout.lua` 扩展 `actions_host_redirect`，双窗共享正文 `a`、关闭超时，仅订阅窗绑定 `!` 或 `c` 的 `jk` 并禁用帮助键。在订阅窗输入冒号，稳定 40 毫秒后一次输入 `ajk`。四版均只留 `a` 但动作零次，分批输入则命中一次。若首个变化回调切回普通窗，须保留 `ajk`。另在订阅前给普通窗所在缓冲区绑定立即响应的命令行 `jk` 或 `j`，四版普通窗也漏调，0.13.0 可报 `E5117`。匹配原生回调次数和剩余正文，覆盖双向切换、原地不动、重绑和卸载，不向新订阅误发旧动作。依据宪法 II、IV、FR-003、FR-004、FR-014、FR-018、US2/AC2–3、SC-002、T019–T022、T146、T218 (contradicts)
- [X] T228 CRITICAL [US2] 修复 `lua/devon/actions.lua` 的 `watch_focus` 在宿主惰性加载命令并切窗后遗漏同批输入归属。在 `tests/test_win_chrome_actions_layout.lua` 的 `actions_host_redirect` 沿用双窗、正文 `a`、关闭超时和单窗订阅 `!` 的 `jk`。插入或命令行稳定后让局部 `<F4>` 执行未定义的 `HostResolve`，一次性非嵌套 `CmdUndefined` 回调定义该命令并切入订阅窗。四版 `<F4>jk` 均已执行命令且切窗，却零命中并留下 `jka` 或命令行 `jk`。反向切出输入 `<F4>j`，90 毫秒后仍阻塞。须按实际接收窗命中一次或立即归还宿主，覆盖 `FocusLost`、宿主重放 `BufWritePost`、未切窗、原生读键、重绑与卸载，不全局接管输入。依据宪法 II、IV、FR-003、FR-004、FR-014、FR-018、US2/AC2–3、SC-002、T136–T137、T179、T192、T205、T218 (contradicts)
- [X] T229 CRITICAL [US2] 修复 `lua/devon/actions.lua` 在输入模式内重绑、退出再卸载时恢复旧映射优先级的问题。在 `tests/test_win_chrome_actions_layout.lua` 扩展 `actions_sibling_prefix_restore`，双窗关闭超时，宿主依次绑定局部 `i:jk`、`i:jkl`、`c:jk`、`c:j`，除 `jkl` 外均立即响应。另一窗订阅立即响应的 `!:jk` 与 `!:jkl`。切入后输入 `i`，稳定 25 毫秒再以 `!` 重绑 `jk` 为立即响应的新回调。退出、卸载、切回宿主并关闭订阅窗。宿主插入模式间隔 35 毫秒输入 `j`、`k`、`l`，原生在 `k` 执行新回调并留下 `l`，四版实际等到 `l` 执行旧 `i:jkl`。保留原生等待、回调和未改键排序，对照退出后重绑、命令行内重绑、交换注册顺序、先删再建及乱序卸载。依据宪法 II、IV、FR-003、FR-004、FR-014、US2/AC2–3、SC-002、T180–T181、T193、T206、T219 (contradicts)
- [X] T230 CRITICAL [US4] 修复 `lua/devon/buf.lua` 的 `destroy` 隐去记录后仍由 `_hold_display` 接纳新窗口并继续删除草稿的问题，联查 `lua/devon/win.lua` 和 `lua/devon/layout.lua`。在 `tests/test_win_chrome_actions_layout.lua` 和 `tests/test_matrix_host.lua` 让 A 自动分配 `owned_editable` 并打开浮窗、分屏或单窗格布局，取缓冲区 b，先 `A:close()` 保留锁定草稿。注册一次性 `OptionSet` 监听 `modifiable`，回调中让 B 用 `win.new("float",{client="B",bufnr=b,enter=false})` 打开 b。四版清理 A 时 B 打开成功却不可编辑，返回后窗口和 b 均失效。须保护已接纳的窗口、正文和编辑权，不能安全绑定时在接纳前拒绝。对照不先关闭、显式和推断的绑定、失败重试与最终回收。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T159、T207、T220 (contradicts)
- [X] T231 CRITICAL [US4] 修复 `lua/devon/prompt.lua` 和 `lua/devon/layout.lua` 释放提示时锁定或销毁另一客户端编辑中草稿的问题，核对 `lua/devon/buf.lua` 的持有关系。在 `tests/test_prompt_confirm.lua` 和 `tests/test_matrix_host.lua` 让 A 打开浮动或嵌入提示，默认值为 `draft`，稳定插入后由 B 以 `win.new("float",{client="B",bufnr=b,enter=false})` 打开提示缓冲区并写入 `B-DRAFT`。四版清理 A 后仅取消一次，但 140 毫秒后 B 的窗口和正文都消失。应在接纳前拒绝不安全的绑定，或保留已接纳的编辑窗、正文及编辑权并移除提示专属映射。覆盖先清 B、清无关客户端、正常提交与取消、嵌入窗格归还和最后回收。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T053、T056、T185、T207、T220 (contradicts)
- [X] T232 CRITICAL [US4] 在 `lua/devon/log.lua`、`lua/devon/render.lua` 与 `lua/devon/buf.lua` 区分跨窗接管写入权和接管原宿主窗口。在 `tests/test_matrix_host.lua` 让两个 25 列原生分屏 W1、W2 分别显示 `HOST`、`HOST2`，W1 有 120 行，光标行与首行为 44/40。A 自动分配显示缓冲区并挂载 W1，写入加载文字后用 `buf.detach(b,buf.record(b).writer_token)` 撤销。B 指定 b 在 W2 挂载并写入。清理 A 后 W1 仍显示 b，清理 B 后仅 W2 恢复，W1 被关闭。四版日志、表格、树的 36 组组合均复现。须独立归还原窗和视口，保护现任写入与最终回收。对照同窗接任、`winfixbuf` 受阻后异窗接任、自然卸载、主动清理与宿主改绑。依据宪法 III、FR-008–FR-010、FR-014、US4/AC5、SC-004、SC-005、T042、T048、T053–T056、T184、T200、T208、T221 (contradicts)
- [X] T233 HIGH [US3] 修复 `lua/devon/win.lua` 的 `_watch_geometry` 和 `watch_float` 在缺少 `WinResized` 时遗漏相对浮窗锚点尺寸变化的问题。在 `tests/test_win_chrome_actions_layout.lua` 扩展 `relative_popup_tracks_original_anchor` 与 `quiet_status_change`，附着 80×24，设 `laststatus=0`、`showtabline=0`、`cmdheight=1`、`equalalways=false`。以唯一普通窗为锚点，打开不聚焦、无边框、宽高比例均为 1 的 `relative="win"` 浮窗。仅屏蔽 `WinResized`，向右打开不聚焦的 25 列分屏，等 100 毫秒，恢复事件并重绘再等 100 毫秒。四版锚窗已为 54×23，浮窗仍为 80×23。应随原锚窗自动缩至 54×23，关闭分屏后恢复 80×23。覆盖直接分屏、非嵌套 `User` 回调和正常通知，保持窗口身份、视口及焦点，无关或未变尺寸不重复刷新。依据 FR-005、FR-006、FR-014、US3/AC5、SC-003、T025、T030、T033–T034、T101、T119、T210、T222 (partial)
- [X] T234 HIGH [US4] 修复 `lua/devon/prompt.lua` 的 `_begin_finish` 仅在请求退出插入模式前判断事件屏蔽的问题。在 `tests/test_prompt_confirm.lua` 让浮动和嵌入提示以 `draft` 稳定插入，全局屏蔽 `ModeChanged`，由一次性 `InsertLeavePre` 回调在提示窗局部屏蔽 `InsertLeave`。同批输入 `<Esc>iX` 后等 300 毫秒，四版仍为 `finishing`，回调零次，临时正文变为 `drafXt`。另从无屏蔽开始，在该回调中全局屏蔽 `ModeChanged,InsertLeave,SafeState`，单按 `<CR>` 也不交付。须正确取消或提交一次，归还焦点和后续输入并释放临时资源，不依赖补键、轮询或改写宿主选项。覆盖直接取消后立即屏蔽、客户端清理、预先屏蔽、正常退出、重入及迟到事件。依据 FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、SC-005、T173、T186、T198、T211、T223 (partial)
- [X] T235 HIGH [US4] 在 `lua/devon/log.lua` 首次挂载失败回滚时保留已有直接读者。在 `tests/test_log.lua` 和 `tests/test_status_health.lua` 的 `mixed_readers` 使用显式 `lent_display` 与调用者预建的 `owned_display`、双宽歧义字符、Unicode 图标和零刷新延迟。首次写入前通过 `log:bufnr()` 打开 18×3 宽窗。一次性 `BufWinEnter` 回调在 8×3 窄窗挂载时将其换成第三个缓冲区，使首次挂载失败。不再调用 `bufnr()`，直接重试成功后写入加载文字 `abcdefgh`，关闭窄窗、触发 `SafeState`、等 10 毫秒再改为大写。四版宽窗停在 `... abc>`，诊断从 6 条降至 0 条。应依次显示 `... abcdefgh` 和 `... ABCDEFGH` 并保留 6 条有效诊断。覆盖 `attach` 注册清理回调时报错、`winfixbuf` 提前拒绝、首次成功、最后读者离开及撤销或接任后不重夺写入权。依据 FR-008、FR-009、FR-012、FR-014、US4/AC1–2、US4/AC4、SC-004、SC-005、T121、T131、T140、T162、T188、T201、T212、T224 (partial)
- [X] T236 HIGH [US5] 修复 `lua/devon/testing.lua` 在 `OptionSet` 观察 `cmdheight` 变化时覆盖此前主动滚动记录的问题。在 `tests/test_testing_grid_preview.lua` 扩展 `split_roundtrip`，沿用 T225 的 80×24、命令行高 4、100 行正文与横竖分屏。原窗和另一窗的光标行与首行分别为 20/18、40/38。在 `with_size(40,20,...)` 内把命令行高改为 3，对原窗执行 `winrestview({lnum=20,topline=15})` 并重绘，再改高度为 2 并重绘。四版两种通知设置下竖分屏回调末为 20/15，退出重绘后高度仍为 2，视口却退回 20/18。横分屏末为 20/14 也退回 20/18。保留可辨别的主动滚动，避免固化原生自动平移。对照滚动后仅改一次高度、先改高度再滚动、单独滚动或改高，复核独立视口、焦点、异常首错与通知次数。依据 FR-014、FR-015、US5/AC1、SC-005、T059、T063、T066–T067、T191、T202、T214–T215、T225 (partial)

## Phase 23: Convergence

- [X] T237 CRITICAL [US2] 在 `lua/devon/actions.lua` 的 `prepare_input`、`observe_input` 和焦点处理路径中，按实际接收输入的窗口复核已有宿主前缀，覆盖没有嵌套进入事件的切窗。在 `tests/test_win_chrome_actions_layout.lua` 的 `native_prefix_redirect` 中加入 `BufWritePre` 以及不触发自动命令的切窗。正文为 `a`，同缓冲双窗，关闭超时，普通窗有立即响应的插入或命令行局部映射 `j` 或 `jk`，仅另一窗订阅 `!` 模式的 `jk`。稳定输入后同批键入 `<F4>jk`，由首键触发非嵌套回调切入订阅窗。四版均已切窗却执行宿主回调，短键还使正文变为 `ka` 或在命令行留下 `k`。应只命中接收窗一次，不改正文与命令行。保留反向切出、不切窗、无宿主映射、`BufWritePost`、原生读键、重绑及卸载顺序对照。依据宪法 II、IV、FR-003、FR-004、FR-014、US2/AC2、SC-002、T019–T021、T136–T137、T227–T229 (contradicts)
- [X] T238 CRITICAL [US4] 修复 `lua/devon/log.lua` 中 `rollback_claim` 在首次挂载期间显式卸载后重新授予旧日志写入权的问题。在 `tests/test_log.lua` 扩展直接读者回滚用例，覆盖 `lent_display` 与预建 `owned_display`、已有或尚无首写、`mount` 与 `attach`。18×3 宽窗显示 A 的缓冲区，刷新延迟为零。在 8×3 窄窗挂载的一次性 `BufWinEnter` 或 `ctx.on_dispose` 注册回调中调用 `A:detach()`，让 B 在同一缓冲区写入加载文字 `next` 再销毁 B，注册路径随后抛错。四版挂载失败后，已有首写时回滚会重画 `start`，两种首写状态下 A 再写 `late` 都会改掉 `next`。须保留显式卸载，正文、changedtick 和现任写入权不受旧实例影响。对照普通卸载、接任者仍在、无显式卸载的失败重试及独立读者诊断。依据宪法 III、FR-008、FR-009、FR-014、US4/AC2、SC-004、T147、T162、T212、T224、T235 (contradicts)
- [X] T239 CRITICAL [US1] 在 `lua/devon/guard.lua` 的 `_after_input`、`_outside_textlock` 及 `lua/devon/confirm.lua`、`lua/devon/prompt.lua` 的调用处，确保宿主读取待处理按键后仍能在文本锁外完成请求。在 `tests/test_prompt_confirm.lua` 的 `modal_cancel_in_expression` 和 `prompt_commit_without_safe_state` 中让表达式映射在 `vim.wait(10)` 后执行 `vim.fn.getchar(0)` 再返回空串。0.13.0 上确认直接取消、令牌撤销及浮动或嵌入提示清理，正常或屏蔽 `SafeState` 时静候 500 毫秒均仍为 `open`，回调为零，临时缓冲区和监听仍在。另测 `<CR><F3>` 后静候 300 毫秒再输入 `j`，正常事件下收到 `draftj`，屏蔽时仍为 `commit_requested`。三个 0.12 样本正常。应在下一批输入前按序交付并退订一次，提交只含 `draft`，宿主收到完整的 `j`。对照不读键、`getchar(1)`、嵌套等待、同批粘贴、迟到唤醒及接任请求，不引入轮询。依据宪法 V、FR-001、FR-002、FR-009、FR-014、FR-018、US1/AC2、US1/AC4、US4/AC2、SC-001、SC-004、SC-005、T194、T196、T211 (contradicts)
- [X] T240 CRITICAL [US4] 修复 `lua/devon/prompt.lua` 的 `_begin_finish` 在 `finishing` 时因重复取消或客户端清理提前执行 `_settle` 的问题。在 `tests/test_prompt_confirm.lua` 以正文 `HOST` 为宿主，浮动或嵌入提示默认值为 `draft`。为草稿注册一次性 `InsertLeave`，在回调中通过 `vim.schedule` 按客户端调用 `close_all`，再 `vim.wait(15)`，记录当前缓冲区并用 `nvim_set_current_line("PREFILTER")` 模拟宿主对草稿的处理。分别按 `<Esc>` 和 `<CR>`，四版均在回调返回前完成并切回宿主，回调余下操作将宿主正文改为 `PREFILTER`。直接在回调中再次 `h:cancel()` 也能复现。应及时记住取消，待退出回调结束后才归还窗口与焦点、完成一次并释放观察器，宿主正文不变。对照无重入、`InsertLeavePre` 中嵌套普通命令、已转移焦点与重复清理。依据 FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、SC-005、T044、T054、T182、T211、T234 (contradicts)
- [X] T241 HIGH [US4] 在 `lua/devon/prompt.lua` 统一核对进入和退出插入模式期间的待清理状态，修复嵌套等待耗尽延后检查且宿主屏蔽后续事件时的悬挂。在 `tests/test_prompt_confirm.lua` 扩展 `prompt_cancel_during_insert_enter` 与 `prompt_exit_mask_changed_after_request` 的浮动、嵌入对照。第一组在一次性 `InsertEnter` 中先按客户端清理，再全局屏蔽 `SafeState,ModeChanged` 并 `vim.wait(10)`。第二组在稳定插入后屏蔽 `SafeState,ModeChanged,InsertLeave`，同一请求内清理、`vim.wait(20)`、`vim.fn.getchar(0)`，另以 `InsertLeavePre` 中等待并读键对照回车和退出。四版静候 300 毫秒后分别为 `open`、`finishing`，回调零次，草稿仍在，后者多一个按键监听且吞掉下一键。补测 0.13.0 进入前已屏蔽、清理后等待并读键。须无需下一键即完成一次，释放临时资源并归还输入。保留正常事件、只等待、只读键、焦点转移及迟到事件对照，不轮询或修改宿主选项。依据 FR-009、FR-010、FR-014、FR-018、US4/AC2、US4/AC5、SC-004、SC-005、T173、T182、T198、T211、T223、T234 (partial)
- [X] T242 HIGH [US5] 修复 `lua/devon/testing.lua` 的 `height_scroll` 仅按绝对位移与高度差比较、遗漏方向可辨的主动滚动。在 `tests/test_testing_grid_preview.lua` 扩展 `split_roundtrip` 的 T236 竖分屏，沿用 80×24、命令行高 4、`splitkeep=cursor`、新窗宽 21、两窗光标和首行 20/18 与 40/38。进入 `with_size(40,20,...)` 后改高 3，将原窗首行设为 19 再改高 2，或将首行设为 15 再改高 6，每步重绘。四版两种通知设置下回调末分别为 20/19 和 20/16，退出后均错误恢复为 20/18。两组去掉主动滚动后，回调末分别为 20/18 和 20/19，退出应仍恢复 20/18。保留可辨别的主动滚动，对照原有 4→3→2 且首行 15、纯自动重排、独立视口、焦点、异常和通知次数。依据 FR-014、FR-015、US5/AC1、SC-005、T191、T214–T215、T225、T236 (partial)
