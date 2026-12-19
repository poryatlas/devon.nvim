# 004 · 基线核对与方案取舍

[规格](spec.md) · [技术方案](plan.md) · [接口提案](contracts/level2.md)

**阶段 0 · 第二版**　2026-12-19，`feat/v0.2-planning`。按[五项澄清](spec.md#clarifications)复核 002、003、主线代码和测试，核对 Neovim 的进度消息协议。下文区分已有证据、建议采用的设计和待实测的结果。本页记录实施前的调查。后续开发验证和外部联调缺口见[任务进度](tasks.md#local-checks)。

## R1 · 以哪一版为基准

| 证据 | 用途 |
| --- | --- |
| `78bba658f044a5e92e723da65f62178da1071ff2`，[002 的四层契约](../002-v01-base-ui/contracts/qualification-matrix.md) | Base UI 已合入。用此修订核对第 1 级夹具。原测试版本只说明历史。 |
| `13f2036deed0e46f2f28cc4a45df97d288326bbf`，[宪法 2.0.0](../../.specify/memory/constitution.md#governance) | 支持线按治理和验收记录生效。保留第 1 级进度，禁止随上游发布自动滚动。 |
| `30edc9549392b65a5d8a929d266154f3eabe6fd3`，[003 T094、T095](../003-neovim-013-compatibility/tasks.md) 引用的 [B 通过记录](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813) | 正式底线 0.12.0，支持 0.12.x、0.13.x。按 B 三版取证，不重启 A 或治理切换。 |
| `edddb3b8d8ca78729a8a92ef063f3004d76e8c21` | 本次 `HEAD` 与本地 `origin/main` 一致，含 B 及后续兼容修复。以此审查实现和测试。历史验收不转移给此提交或 004。 |

[003 宿主契约](../003-neovim-013-compatibility/contracts/host.md)及[交互契约](../003-neovim-013-compatibility/contracts/interaction.md)补充了 002。主线后续测试还覆盖同缓冲输入重定向、多个客户端接续挂载、受阻后重试、共享草稿、后台几何和测试助手自身恢复。抽样重放旧夹具不能替代这些用例。夹具与 Base UI 的 `git diff --exit-code` 比对无差异，当前 Git blob 为 `dbbee4744013db881638daa376ff8dc1ccc12cb1`。

## R2 · 先交付双窗格跟随

[002 窗格与行引擎](../002-v01-base-ui/contracts/substrate-freeze.md)已有挂载上下文、写入凭据和重绘恢复。[网格套件](../../tests/test_testing_grid_preview.lua)的 `preview_widget_buffer_round_trip` 用自定义控件验证占位、借用、滚动和归还。当前没有 `lua/devon/preview.lua`。因此可沿用两窗格，先对真实选择变化、异步请求和借用权属做完整验证。单独交付格式化器虽小，却无法验证确认预览要复用的这些边界。

[render.lua](../../lua/devon/render.lua) 的 `_accept` 同步替换模型、递增输入版本、标记丢失目标再发通知。`_paint` 成功才有新投影，失败会清空映射，同一输入版本和挂载代次至多自动恢复一次。`_deliver_cursor` 按活动窗口和 ID 去重。`select_by_id` 还可能在一轮内连续切换。只监听光标或从 `:get(id)` 直接读会错过同 ID 更新，甚至把新内容配给旧画面。拟增加可选的选择观察协议，接受时同步失效，成功提交并恢复视口后再读。旧光标回调维持原频率。

| 决策 | 依据 | 比较过的做法 |
| --- | --- | --- |
| 逻辑来源和可见挂载分开。单窗切换后，用原来源凭据重新读，窗口号留空。 | [layout.lua](../../lua/devon/layout.lua) 的挂载代次随显隐改变。两个读者即使看到同一 ID 也可能操作不同视图。 | 缓存窗口号会命中接任者。只按 ID 回查也无法证明来源未变。 |
| 选择连续时留存首个可见行，改变选择立即丢弃。按已提交版本发起跟随，零防抖的有效结果在本次安全交付点显示。 | [US1](spec.md#us1) 要求 50 → 1 → 1，并在第 4 轮开始前看到详情。 | 按 ID 永久记忆会恢复离开前的旧位置。等待整树静止会令高频探测下的有效结果一直无法显示。 |
| 纯文本先规范化。带样式的行以最终字节为准，拒绝含歧义的位移。 | [text.normalize](../../lua/devon/text.lua) 可改变字节长度，[render.apply](../../lua/devon/render.lua) 依赖准确的区间。 | 只检查终点小于行长，仍可能把颜色应用到邻字。 |

## R3 · 预演结果必须能关联请求

[confirm.lua](../../lua/devon/confirm.lua) 的 `validate_presentation` 按键存在拒绝五项预留字段。`update` 区分请求的文案与已绘制文案。`_settle` 保持授权观察到最终查询结束，先分发结果，再解除外部订阅。以 003 的生效点为准，不能照搬 [002 控件契约](../002-v01-base-ui/contracts/layer2-widgets.md)中提前退订的旧描述。

[类型文件](../../lua/devon/types.lua)预留了 `on_regenerate(handle, token)`、`mark_stale?` 和 `DevonPreviewSpec`。仅凭 `enabled=true` 无法识别过期回包。拟用同一句柄的 `update(patch, token)` 回传，构造后同步更换预演也须带当前令牌。普通单参数文案更新保持兼容。显示成功和延时结束都要检查代次，不能把一个布尔值当成执行许可。

**决策**　把原目标和业务版本随预演一并提交，确认框自行复制。通过 [`handle:approved()`](contracts/preview-confirm.md#confirm) 在首次肯定分发起读回冻结副本。原 `done(boolean)` 与事件顺序不变。等待从目标名称、当前预演首屏和选择同时可读时开始。滚动与授权分离，主动禁用同时废止在途刷新。

**依据与取舍**　[003 的撤销边界](../003-neovim-013-compatibility/contracts/interaction.md#确认结果的生效点)和[确认测试](../../tests/test_prompt_confirm.lua)要求清理期间继续观察。当前光标或客户端最近一次回包不一定对应已批准的 A。给 `done` 加参数会改变旧回调的实参数量。句柄内从 1 重新计数无法拒绝跨框和重开误投，采用进程内不复用的刷新令牌。强制滚到底也不能证明用户已阅读。

## R4 · 树的局部更新与异步展开

[tree.lua](../../lua/devon/tree.lua) 只为非空子列表画可展开符号，已有 `format_node` 的宽度和图标上下文。[表格](../../lua/devon/table.lua)已使用列分配器。[行引擎](../../lua/devon/render.lua)的 `_replace_row` 限平表，直接调用 `:render` 会回到 ready。树补丁需同时更新祖先的子列表和索引，保留覆盖状态，再走统一接受与绘制流程。验收限定正文写入范围，不承诺整条计算链为常数时间。

展开偏好按 ID 保留，不能证明一次网络请求仍有效。每个分支分别记录节点实例和本次请求，避免展开 Y 取消 X。复用 [表树测试](../../tests/test_table_tree.lua)的折叠、隐藏、重复 ID、500 行与两窗断言。客户端持有的 `data` 是不透明引用，变更时应重新提交新引用，不能靠原地修改触发刷新。

**决策**　沿用 `on_expand(id, done)`，在完整输入中用可选 `load_key` 标明来源及分支版本。定义[节点连续性和显式失效](contracts/telemetry-layout.md#tree)。折叠撤销未完成请求，已加载结果含空列表继续有效。保留期内的补丁直接修改同一棵已接受的树，按最终投影差异写入。

**依据与取舍**　同 ID 也可能换父或换源。单用 ID 会串用旧结果，按整树版本或 Lua 表引用又会取消未变分支。客户端在同 ID 原位替换分支时最清楚何时换键。已有 `:render` 足以表达替换，避免再加一套失效方法。`format_node` 能读取后代，故用整树重算作校验对照，只有定宽独立标签才要求单行写入。

## R5 · 摘要和日志

[text.lua](../../lua/devon/text.lua)已有规范化、按格裁剪及字节跨度生成。[theme.lua](../../lua/devon/theme.lua)已有 `DevonStale`、`DevonUnknown`、`DevonEstimated`。在纯格式化层先留出徽标宽度即可，额外的控件、高亮令牌与可写缓冲都没有必要。

[log.lua](../../lua/devon/log.lua) 已按块解析、记录序号并限制待刷队列。`_schedule_flush` 有待调度回调和一次性计时器，`set_state("ready")` 还能直接合并队列。只关跟随仍会改写正文，只停计时器也会漏掉恢复路径。拟在入队至合并间暂停，沿用队列与序号计数，避免再存一份无界历史。以[日志测试](../../tests/test_log.lua)和[共享显示生命周期测试助手](../../tests/helpers/display_lifecycle.lua)对照混合读者、写权和清理。

**决策与取舍**　按规范化后的完整徽标文字识别三种内置状态。自定义徽标不足一整个时用统一裁剪符，保留前缀会令 `[ok]` 和 `[down]` 同样显示成 `[`。同一日志缓冲只有一份正文，暂停和恢复归实例，读者位置归窗口。解析器在完成行入队前传递仍有效的截断位，回车实际覆盖则重置。只看暂停时的队列长度会漏掉跨暂停的半行，直接把显示环淘汰数当成未读丢失又会多报已读旧行。

## R6 · 三窗不能只放开数量检查

[layout.lua](../../lua/devon/layout.lua) 在 `validate_spec` 中拒绝 `root`，仅接纳一至两个窗格。`resolve_orientation`、`popup_plan`、`split_plan`、`preflight` 和 `left_chrome` 都有双窗假设。拟先把叶窗格名、可用矩形与方向计算分开，再复用现有绑定和关闭路径。并排启动多个布局会重复测量、安装监听并互相抢焦点。保留 [003 窗口契约](../003-neovim-013-compatibility/contracts/windows.md)和[真实附着用例](../../tests/test_win_chrome_actions_layout.lua)。

**决策与取舍**　`root.direction` 表示局部首选，布局级 `orientation` 才能固定整体方向。主动还原先用零回差测试原多窗方向，避免从 `single` 出发错误要求 100 列。自动增宽仍需四格回差，见 [US6 边界对照](spec.md#us6)。[当前重排](../../lua/devon/layout.lua)的失败关闭路径需要拆开。新开失败释放本次分配，内部重排失败保留仍归布局所有的可用视图。外部关闭替代窗或显式关闭布局时，沿用 [`layout_failed_split_relayout_closes_atomically`](../../tests/test_win_chrome_actions_layout.lua) 的整体关闭规则。将两种失败合并会丢失原视图或意外重开用户刚关闭的窗口。

## R7 · 原生进度只负责显示

[status.lua](../../lua/devon/status.lua) 在入口同步更新最近发布顺序，主循环只投递仍是当前代次的快照。[003 研究 R8](../003-neovim-013-compatibility/research.md)记录过各版原生摘要对缺省百分比及运行中 100% 的显示差异。验收分别看业务快照、原生调用参数与实际显示。原生摘要不能用来重建业务状态。

同键终态若在快速事件内被重启覆盖，接收方可能根本没见过这次终态。时间戳还可能相同。故在入库时区分连续任务和单次发布的代次，私有地关联消息标识。保留[原有单参数接收方](../002-v01-base-ui/contracts/layer3-host-and-docs.md#status-api)，不给快照增加内部字段。

**原生约束**　[`nvim_echo`](https://neovim.io/doc/user/api/#nvim_echo%28%29) 允许全局命名的字符串消息 ID，未显示时可返回 `-1`。其四种状态没有中性的「结束、结果未知」，`cancel` 表达取消请求。[进度消息说明](https://neovim.io/doc/user/message/#progress-message)要求用非运行状态收尾。仅让某版状态栏看不见消息不能证明已结束。参照 [0.12.0](https://raw.githubusercontent.com/neovim/neovim/v0.12.0/runtime/doc/api.txt) 与 [0.13.0](https://raw.githubusercontent.com/neovim/neovim/v0.13.0/runtime/doc/api.txt) 的接口说明，三版实测仍是独立门槛。

**来源与重入**　现有业务层允许任意字符串来源。[0.12.0](https://github.com/neovim/neovim/blob/v0.12.0/src/nvim/api/vim.c#L828)、[0.12.7](https://github.com/neovim/neovim/blob/v0.12.7/src/nvim/api/vim.c#L826) 和 [0.13.0](https://github.com/neovim/neovim/blob/v0.13.0/src/nvim/api/vim.c#L836-L841) 均要求非空来源，最后一版另拒绝 `nvim`。拟统一在适配器内映射，业务值不变。0.13.0 的 [Progress 分发](https://github.com/neovim/neovim/blob/v0.13.0/src/nvim/message.c#L1139-L1142)可能在原调用返回前触发宿主代码，[状态栏缓存](https://github.com/neovim/neovim/blob/v0.13.0/runtime/lua/vim/ui.lua#L327-L345)按到达顺序更新。同一键若嵌套发送撤下消息，外层运行中事件可能最后覆盖它。拟串行投递，在三版分别用两种监听顺序验证。

| 决策 | 依据与替代方案 |
| --- | --- |
| 拟由适配器预分配仅属于显示的字符串 ID，保留最后确认的回执与未证实的投递。 | 出错可能发生在原生显示之后。先等返回才记 ID 或失败即删记录，均可能丢失收尾依据。不得复用异常返回的 ID。 |
| 无明确结果时保留业务终态，只有先前存在或可能存在显示时才请求撤下该显示。限定在私有 ID，携带显示范围与原因，详见[接口 N](contracts/level2.md#native)。 | 缺省映射为成功或失败都会虚报。仅用 `running` 加 100% 不能通知所有消费者结束。`cancel` 可能被其他监听者解释成业务取消，必须先验证隔离、文案与残留。 |
| 先以直调、适配器、关闭组三组验证，再允许整级候选。 | 没有 37% 正向画面时，完全没有显示也可能通过去重断言。若任一固定版本无法可靠撤下或误示业务结果，阻断整级开放，保留 Level 1。 |

## R8 · 客户端夹具与版本断言分开保护

[入口](../../lua/devon/init.lua) 当前为 1，14 个稳定键和 2 个实验键。[健康报告](../../lua/devon/health.lua)按实际表排序输出。当前 [LuaCATS](../../lua/devon/types.lua) 也含未来字段，类型存在不能证明支持。

| 现有断言 | 未来迁移要求 |
| --- | --- |
| [入口](../../tests/test_entrypoint_theme.lua)、[网格](../../tests/test_testing_grid_preview.lua)、[状态健康](../../tests/test_status_health.lua)、[宿主](../../tests/test_matrix_host.lua)、[CI 冒烟](../../.github/workflows/ci.yml) | 有精确的等级、完整稳定表、键数、健康文字或拒绝 API 2 的断言。分项验收期间保留第 1 级预期，按[方案 A](contracts/level2.md#features)为整级候选另备完整预期。禁止从被测表生成期望值。 |
| [确认](../../tests/test_prompt_confirm.lua)、[窗口](../../tests/test_win_chrome_actions_layout.lua)、状态健康 | 保留基线的保留字段拒绝。开放后用合法新输入和无效形状、越权更新等反例成对验证。 |
| [旧客户端](../../tests/fixture_level1_console.lua)、[PTY](../../tests/fixture_pty.lua) | 第 1 级客户端原样重放。保留既有终端场景，新场景另计数。第 2 级另建客户端，不能把第 1 级夹具改成按版本绕开断言。 |

**决策与取舍**　采用已确认的[方案 A](contracts/level2.md#features)。逐项提前开放会让等级 1 的同一查询、合法输入或实例方法随修订变化。内部套件通过私有构造路径验证新行为，公开面持续对照第 1 级。只在测试替身构造等级足够但缺项的情况。真实候选从公开入口复验，禁止在生产表上开关单项能力。

**集成依赖**　Hoopa 负责路由实例、子树来源、授权撤销与执行，azalea.nvim 负责主题、全局设置与唯一进度出口。用独立夹具先证明接口，再按实际修订联调。真实下游排期不影响接口定义。阶段 0 已为全部设计问题选定可验证方案，未决的是[实施证据与接入条件](plan.md#decisions)。
