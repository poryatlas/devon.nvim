[English](DESIGN.md) · **简体中文** · [返回 README](../README.zh-CN.md) · [产品需求](PRD.zh-CN.md) · [路线图](ROADMAP.zh-CN.md)

<a name="design"></a>

# Devon.nvim 架构设计与公共接口契约

本文档定义 `poryatlas/devon.nvim`（`require("devon")`）的架构模型、工程模式、禁止反模式、目标仓库目录布局（`v1.0.0` 公共模块上限 **<= 20 个**）、LuaCATS 公共类型契约、视觉/主题/图标/多分辨率适配规范、Layer 0–3 模块接口，以及宿主与独立客户端集成约定。

**阶段 B** 要求 Neovim `0.12.0` 或更高版本，目标支持线为 `0.12.x` 和 `0.13.x` 的正式版。对 `0.12.0`、`0.12.7` 和 `0.13.0` 逐版验证普通附着界面下的按键与缩放（`plain`），另测实际附着的 `ui2` 与 `cmdheight = 0`。`0.12.6` 仍在目标线内，退出固定抽样。

[治理修订](../.specify/memory/constitution.md#governance)和[阶段 B 验收记录](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813)确定了正式支持范围。该记录只覆盖受验的阶段 B 修订。第 2 级的每个发布提交须单独验收。`0.11` 用户可[固定到 A 或升级](../README.zh-CN.md#readme-platforms)。

仅退役已证实只服务于 `0.11` 的适配。保留 `0.12.0` 所需的分屏调整和目标标签页测量路径，继续恢复命名标记。缓冲区局部自动命令须使用 `buffer`（绝不使用 `buf`），不得同时传入 `pattern`。第 1 级进度在进程内按最近更新优先排序，返回独立快照，按完整业务键及代次过期。可选原生进度适配器保留这套存储。

<a name="motivation"></a>

## 1. 建设动机与设计驱动

编辑器宿主（`poryatlas/azalea.nvim`）与独立 Neovim 前端工具客户端（如 `poryatlas/Hoopa` 的 `hoopa-ring.nvim`），共同需要一个专为真实 SSH 终端与克制缓冲隔离打造的小而稳、带版本契约的原生 Lua UI 内核：

1. **上游维护停滞与缺少版本化公共契约：** 低频维护的传统包装库（如 [`MunifTanjim/nui.nvim`](https://github.com/MunifTanjim/nui.nvim) 的树行号回归 [`#421`](https://github.com/MunifTanjim/nui.nvim/issues/421) / 修复 [`#422`](https://github.com/MunifTanjim/nui.nvim/pull/422) 长期未合入）会锁死下游版本；而面向终端用户的 QoL 套件（如 `snacks.nvim`）不提供通用稳定 ID 表格/树原语，也不向第三方插件依赖承诺版本化的 `api_level` 稳定契约。
2. **真实终端正确性、视觉质感与多分辨率适配：** 朴素宽度计算会导致 CJK、`ambiwidth=double` 符号、制表符与 emoji 错位；整缓冲 `nvim_buf_set_lines` 替换会偏移或清除无关标记；`on_lines` 文本锁内同步调用 `on_change` 触发 `E565`（参见 [`nui.nvim` `input/init.lua`](https://github.com/MunifTanjim/nui.nvim/blob/f535005e6ad1016383f24e39559833759453564e/lua/nui/input/init.lua#L82-L93) 与 Neovim [textlock 文档](https://github.com/neovim/neovim/blob/v0.12.0/runtime/doc/api.txt#L352-L362)）；同步 `<CR>` 提交在真实 PTY 下丢失同批括号粘贴；无上限比例在 4K 超宽屏上过度拉伸，而僵硬断点又会压扁窄高 tmux 窗格。
3. **体量克制的宿主无关单例：** Devon 定位为进程级插件依赖（不可内联多份拷贝），以清晰的 Layer 0–3 底座、统一的 `DevonStyle` 外观定制和明确的停止线，随 Neovim `0.12+` 核心演进保持轻巧、沉静与高速。

<a name="engineering-patterns"></a>

## 2. 采纳的 8 条工程模式

综合社区久经考验的原生 Neovim UI 实现（包括 [`esmuellert/codediff.nvim` PR #260](https://github.com/esmuellert/codediff.nvim/pull/260) 以及 `lazy.nvim`、`mason.nvim`、`snacks.nvim`、`trouble.nvim` v3、`diffview.nvim`、`neogit`、`grug-far.nvim`、`kubectl.nvim`、`overseer.nvim`、`mini.nvim`、`nvim-dap-ui` 与 `neotest`），Devon.nvim 以 MIT 洁净室方式固化 **8 条工程模式**：

| 编号 | 工程模式 | 开源参考 | Devon.nvim 要求 |
| --- | --- | --- | --- |
| **P1** | **共享文档编译为真实文本行 + 最小增量补丁** | [`lazy.nvim` `view/text.lua`](https://github.com/folke/lazy.nvim/blob/306a05526ada86a7b30af95c5cc81ffba93fef97/lua/lazy/view/text.lua#L63-L113) · [`mason.nvim` `ui/display.lua`](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason-core/ui/display.lua#L29-L43) · [`overseer.nvim` `render.lua`](https://github.com/stevearc/overseer.nvim/blob/a93d9f6d6defdac4bcd6d2c8ba988650e42e0a0e/lua/overseer/render.lua#L5-L48) | 先规范化控制字节/制表符并在运行态 `ambiwidth` 下测量图标槽位，再经 `strdisplaywidth()` 编译为强类型 `DevonDoc` 与 UTF-8 字节区间 `[start_byte, end_byte)`，通过 Layer 0 `render.apply` 最小补丁写入（无变更 0 写入；局部/变更段写入与 `nvim_buf_set_text` 保护无关标记与折叠）。虚拟文本仅作装饰。 |
| **P2** | **逻辑身份独立于屏幕行号** | [`mason.nvim` 光标恢复](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason-core/ui/display.lua#L294-L319) · [`codediff.nvim` `ui/lib/tree.lua`](https://github.com/esmuellert/codediff.nvim/blob/d72a1ece94826ca3e46744b5d76b44306038ff7c/lua/codediff/ui/lib/tree.lua#L189-L269) · [`trouble.nvim` v3](https://github.com/folke/trouble.nvim) · [反例：`nui.nvim#421`](https://github.com/MunifTanjim/nui.nvim/issues/421) | 表格与树以唯一稳定 `id` 持久化选中与展开态；变更缓冲前先校验 ID 并原子构建下一代 `id -> row` 与 `row -> id` 索引，在每个关联窗口内经 `winsaveview()` 恢复选中项与视口偏移。 |
| **P3** | **三元所有权分离与 `DevonWidget` 挂载协议** | [`snacks.nvim` `win.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/win.lua#L541-L581) · [`trouble.nvim` `preview.lua`](https://github.com/folke/trouble.nvim/blob/main/lua/trouble/view/preview.lua) · [`diffview.nvim`](https://github.com/sindrets/diffview.nvim) | 严格区分（1）自有 scratch 缓冲（展示 vs 打开态可编辑的 `prompt`/`composer`）、（2）调用方出借的独占展示缓冲与（3）借入 `role = "code"` 缓冲（绝不改写文本、`modifiable`、`filetype`、`undolevels`、`winfixbuf`、基线 UI `win_opts` 或焦点 `winhighlight`）。通过强类型 `DevonWidget` + `DevonAttachmentContext` 挂载控件。 |
| **P4** | **请求令牌、取消链与 fast-event 安全** | [`grug-far.nvim` `tasks.lua`](https://github.com/MagicDuck/grug-far.nvim/blob/91b7e58b6ffc6ddad5acb7a7c1df21257724449e/lua/grug-far/tasks.lua#L84-L123) | 句柄构造函数在主循环同步执行；异步任务启动时捕获单调请求令牌（`guard:next()`）并在应用结果时校验 `guard:is_current(token)`。fast-event 投递经 `vim.schedule` 排队，高频刷新按事件循环 tick 合并。 |
| **P5** | **多维有界流式日志与按窗口阅读位置保护** | [`grug-far.nvim` 更新队列](https://github.com/MagicDuck/grug-far.nvim/blob/91b7e58b6ffc6ddad5acb7a7c1df21257724449e/lua/grug-far/actions/search.lua#L133-L158) · [`kubectl.nvim` 日志会话](https://github.com/ramilito/kubectl.nvim/blob/e60cadd8845cced40b9feb1f996faf576a5f6ea8/lua/kubectl/views/logs/session.lua#L139-L185) | 自有日志首次写入前设局部 `undolevels = -1`；同时限制显示 `max_lines`、待刷字节数与未换行半行长度；剥离 ANSI/`\r`；顶部裁剪按窗口同步修正读者光标与 `topline`；仅在 `follow` 开启且窗口位于末尾时自动滚底。 |
| **P6** | **钳制多分辨率方向切换、窗口稳定与模态焦点栈** | [`snacks.nvim` `layout.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/layout.lua#L112-L164) · [`diffview.nvim`](https://github.com/sindrets/diffview.nvim) | 用 `min`/`max` 钳制跨分辨率尺寸；按实际容纳能力 + 迟滞防抖驱动 `horizontal -> vertical -> single` 方向链；同时监听 `VimResized` 与 `WinResized`；缩放与隐藏尽量保 `winid`；仅在 Devon 主动关闭唯一标签页最后一窗时避免 `E444`；嵌套模态框按 `(tabpage, winid)` 逐层还原焦点。 |
| **P7** | **防粘贴竞态、防文本锁的提示框提交路径** | [`snacks.nvim` `input.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/input.lua#L122-L135) · [反例：`nui.nvim` `input`](https://github.com/MunifTanjim/nui.nvim/blob/f535005e6ad1016383f24e39559833759453564e/lua/nui/input/init.lua#L82-L93) | 在文本锁外合并派发 `TextChangedI`/`TextChanged`/`TextChangedP`；将 `<CR>` 视为提交请求，保持缓冲/焦点/插入态直至待处理终端输入（含同批括号粘贴）应用完毕，再读取实时行、合并换行且不 trim 空白、作废待发 `on_change`、关闭、恢复有效焦点并单次回调 `done`。显式映射 `i_<C-c>`。 |
| **P8** | **单一装饰栏归属（L0–L5 降级梯）+ 解耦动作分发 + `g?` 速查** | [`snacks.nvim` 页脚生成](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/win.lua#L843-L861) · [`mason.nvim` 头部组件](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason/ui/components/header.lua#L23-L31) | 所有 `winbar`/浮窗 `title`/`footer` 统一由 Layer 1 `chrome` 输出（`chrome.fit` L0–L5 降级梯 + 适配救援；绝不占缓冲首行；零每帧 Lua 回调）。动作（默认 `nowait = false`）经 Layer 0 `DevonSelectionSource` 解析，共享缓冲按活跃窗口分发，解除挂载时仅还原 Devon 仍持有的映射与 `winbar`，并由 `g?` 呼出速查。 |

<a name="anti-patterns"></a>

## 3. 明确禁止的 6 类反模式

1. **禁止用虚拟文本覆盖空行承载主数据内容**（破坏 `/`、`yy` 与 Visual 选择）。
2. **禁止在 `on_lines` 回调中同步调用 `on_change`，或不等同批括号粘贴应用即同步关闭输入框**（触发 textlock `E565` 或丢失/错投粘贴内容）。
3. **禁止用 `on_change` 缓存值充当 `<CR>` 提交值**（SSH 粘包与快打合并必然丢字）。
4. **禁止在分屏提示栏中修改缓冲首行，或在仅改一行/高亮时盲目重写整个缓冲**（污染搜索、复制、行号映射并破坏无关行的 extmark 与命名标记）。
5. **禁止对借入的 `role = "code"` 缓冲施加基线 UI `win_opts`、焦点 `winhighlight`、`winfixbuf = true`、`modifiable = false`、`undolevels = -1` 或 `filetype` 修改，也禁止将浮窗专用字段（`border`、`title`、`footer`）传入分屏配置**。
6. **禁止创建全屏遮罩窗（backdrop）、设置 `winblend`、运行动画/旋转加载定时器、派生滚动条浮窗、插入垂直空行填充或在 `winbar`/`statuscolumn` 中挂载每帧求值的 Lua 表达式（`%{%v:lua...%}`）**（浪费 SSH 字节、破坏非真彩终端观感并违背零空闲重绘原则）。

<a name="architecture"></a>

## 4. 四层模块架构

下图对应 `v0.2.0`（`api_level = 2`）。架构层级表示依赖方向，API 等级表示客户端可用的累积能力。

```mermaid
flowchart TB
  subgraph L3["Layer 3 · 宿主配置、反馈、能力协商与实验测试辅助"]
    SETUP["setup(opts?) · api_level · features · has() · require() · close_all(opts?) · :checkhealth devon"]
    FEEDBACK["notify() / status() / status_items() / progress_sink · testing（实验） · native progress"]
  end

  subgraph L2["Layer 2 · 交互控件层"]
    DATA["数据视图：table · tree（共享行引擎）· log · tree.update_node · tree.columns · tree.on_expand · log.pause"]
    INPUT["交互控件：prompt · confirm（默认选中取消） · confirm.preview"]
  end

  subgraph L1["Layer 1 · 窗口、多分辨率布局、装饰栏与动作层"]
    WIN["win（核心 + popup/split 门面）· layout（DevonSize / 方向链 / DevonPane） · layout.root · layout.toggle_zoom"]
    CHROME["chrome（L0–L5 winbar/footer + 焦点提示）· actions（映射 + g? 帮助）"]
    PREVIEW["preview.follow · 文档或借用文件"]
  end

  subgraph L0["Layer 0 · 渲染、主题、所有权与生命周期内核"]
    THEME["theme · 21 个 Devon* 令牌（上限 24）、3 种高亮形式、ascii/unicode/nerd 预设、ColorScheme"]
    STYLE["style · DevonStyle、DevonSize 钳制、只读 winborder 链、role='code'、zindex<100"]
    TEXT["text · 纯编译 / fit · render · DevonDoc 增量补丁 + DevonSelectionSource · kv.format"]
    BUF["buf · 三元缓冲所有权、命名空间隔离与 yank()"]
    GUARD["guard · 请求令牌、取消令牌、tick 合并与 fast-event 调度"]
  end

  L3 --> L0
  L2 --> L1
  L2 --> L0
  L1 --> L0
```

依赖严格单向向下（`L3 -> L0`、`L2 -> L1 -> L0`），入口惰性加载 Layer 1 与 Layer 2 门面。Layer 1 仅通过 Layer 0 接口（`DevonSelectionSource`、`DevonDoc`、`DevonWidget`、`DevonCancelToken`）与 Layer 2 控件协作。

<a name="module-layout"></a>

## 5. 目标仓库目录结构（不含 `plugin/`，体量上限 <= 20 个公共模块）

`v0.2.0` 包含 **19 个核心模块**（含 `preview.lua`），另有仅提供类型的 `types.lua` 和实验性 `testing.lua`。**`v1.0.0` 公共模块上限仍为 20 个**。`devon.popup`、`devon.split`、`devon.help.attach` 和 `devon.kv.format` 均由入口导出，无需独立模块。

```text
devon.nvim/
├── lua/devon/
│   ├── init.lua          # L3：setup / api_level / features / has / require / close_all / 惰性门面导出
│   ├── health.lua        # L3：:checkhealth devon（版本、隔离、cterm、ambiwidth 与宿主配置诊断）
│   ├── status.lua        # L3：MRU 进度存储、宿主 progress_sink 钩子、纯读取接口、User DevonStatus · native progress
│   ├── testing.lua       # L3（实验态）：无头快照、grid()、extmark 断言与 fast-event 夹具
│   ├── types.lua         # 完整 LuaCATS ---@class 公共类型定义
│   ├── theme.lua         # L0：21 个 Devon* 令牌（上限 24）、3 种高亮形式、ascii/unicode/nerd 预设、惰性 ColorScheme
│   ├── style.lua         # L0：DevonStyle、DevonSize 钳制、只读 winborder 链、role="code"、zindex<100
│   ├── text.lua          # L0：纯规范化、strdisplaywidth/ambiwidth、text.compile、text.fit · kv.format
│   ├── render.lua        # L0：DevonDoc 构建、增量行/区间补丁器、自适应列分配器、DevonSelectionSource · DevonObservedSource
│   ├── buf.lua           # L0：三元缓冲所有权卫生、命名空间隔离与 yank()
│   ├── guard.lua         # L0：请求令牌、取消令牌、tick 合并与 in_fast_event 调度
│   ├── win.lua           # L1：统一窗口引擎（支撑 devon.popup 与 devon.split；保 winid、winfixbuf、焦点栈）
│   ├── layout.lua        # L1：响应式 float/split 布局、方向链+迟滞防抖、WinResized/VimResized、DevonPane · root / toggle_zoom
│   ├── chrome.lua        # L1：单一 winbar/footer/title 组合器（L0–L5 降级梯、适配救援、焦点提示、%l/%L）
│   ├── actions.lua       # L1：解耦动作注册表、活跃窗口分发、按归属安全还原、g? 速查（devon.help）
│   ├── preview.lua       # L1：选择跟随、文档校验、文件借用与远程滚动
│   ├── table.lua         # L2：基于共享行列引擎的多语言稳定 ID 表格门面
│   ├── tree.lua          # L2：基于共享行引擎的稳定 ID 折叠树 · update_node / columns / on_expand
│   ├── log.lua           # L2：多维有界流式日志（行数+字节+半行上限、ANSI 剥离） · pause / resume
│   ├── prompt.lua        # L2：防粘贴竞态与文本锁的实时过滤框（浮窗 + 嵌入式窗格）
│   └── confirm.lua       # L2：默认取消确认，支持 cancel_on 与 bind · preview / mark_stale / approved
├── doc/devon.txt         # Neovim :help 文档（含 have_nerd_font 接线、文件图标片段、blend() 与 :tabnew 配方）
└── tests/run.sh          # 离线可复现无头测试入口（含 6 档多分辨率矩阵）
```

候选模块（`tabs.lua`、`select.lua`、`composer.lua`、`decor.lua`）须由具名消费方提交议题并承诺接入后才启动。必要时将相关能力并入 `chrome`、`buf` 或共享控件引擎，确保 **`v1.0.0` 公共模块不超过 20 个**。

<a name="types"></a>

## 6. 公共 LuaCATS 类型契约

下文用 `ui` 表示 `require("devon")`。[LuaCATS 声明](../lua/devon/types.lua)覆盖第 2 级，并保留 `match`、`section`、`col_id` 和 `ids` 等[候选字段](#future-acceptance)。使用前按能力键判断是否可用。`DevonSpan` 使用从 0 开始、终点不含的 UTF-8 字节偏移。候选 `ids_in_range(l1, l2)` 使用从 1 开始、两端均含的行号。

```lua
---@alias DevonHl string | string[]
---@alias DevonFragment string | { [1]: string, [2]?: DevonHl, id?: string, action?: string }
---@alias DevonTitle string | DevonFragment[]
---@alias DevonPos "left" | "center" | "right"
---@alias DevonSize number | "auto" | { ratio?: number, cells?: integer, min?: integer, max?: integer }
---@alias DevonHlSpec string | vim.api.keyset.highlight -- 字符串表示链接目标
---@alias DevonHighlights table<string, DevonHlSpec> | fun(ctx: DevonThemeCtx): table<string, DevonHlSpec>
---@alias DevonIconsSpec "ascii" | "unicode" | "nerd" | (table<string, string> & { preset?: "ascii" | "unicode" | "nerd" })
---@alias DevonCellSpec string | { text: string, hl?: DevonHl, align?: "left" | "right", match?: integer[] }
---@alias DevonStateKind "ready" | "loading" | "empty" | "error"
---@alias DevonAttachmentMode "owned_display" | "owned_editable" | "lent_display" | "borrowed_readonly"
---@alias DevonPaneRef { layout: DevonLayout, pane: string }
---@alias DevonAnchor integer | DevonPaneRef
---@alias DevonProgressSink fun(item: DevonStatusItem)
---@alias DevonProgressReceiver DevonProgressSink | "native" | false

---@class DevonSetupOpts
---@field border? string | table
---@field help_key? string | false
---@field zindex_base? integer
---@field icons? DevonIconsSpec
---@field highlights? DevonHighlights
---@field notify_sink? fun(text: string, level?: integer, opts?: table)
---@field progress_sink? DevonProgressReceiver
---@field on_status_change? fun()

---@class DevonThemeCtx
---@field get fun(name: string): vim.api.keyset.get_hl_info -- nvim_get_hl(0, { name = name, link = false })
---@field truecolor boolean                                 -- vim.o.termguicolors
---@field background "dark" | "light"
---@field colors_name? string

---@class DevonStyle -- 窗口、布局、窗格与模态控件统一接受的外观与尺寸混入
---@field title? DevonTitle
---@field title_pos? DevonPos               -- 模态框默认 "center"；面板默认 "left"
---@field border? string | table            -- 优先级：单实例 > setup() > 只读 vim.o.winborder > "rounded"
---@field padding? integer                  -- 仅水平留白；浮窗默认 1，分屏默认 0
---@field width? DevonSize
---@field height? DevonSize
---@field icons? DevonIconsSpec             -- 在宿主图标基础上的局部合并
---@field highlights? table<string, string> -- 仅单实例令牌名称重映射（不改全局高亮组）
---@field zindex_base? integer

---@class DevonSpan
---@field [1] integer       -- 0-based start_byte（含）
---@field [2] integer       -- 0-based end_byte（不含）
---@field hl DevonHl
---@field priority? integer

---@class DevonLine
---@field text string
---@field spans DevonSpan[]
---@field id? string        -- 映射到本行的可选稳定后端 ID
---@field depth? integer
---@field meta? table       -- 可选行元数据

---@class DevonDoc
---@field lines DevonLine[]

---@class DevonSelectionSource
---@field id_at fun(row: integer): string | nil
---@field item_at? fun(row: integer): any
---@field col_at? fun(row: integer, byte_col: integer): string | nil -- 候选
---@field ids_in_range? fun(l1: integer, l2: integer): string[] -- 候选，1-based 闭区间
---@field marked_ids? fun(): string[] -- 候选

---@class DevonSelectionSnapshot
---@field id string
---@field item any
---@field binding table
---@field content integer
---@field selection integer
---@field generation integer
---@field winid? integer
---@field bufnr integer

---@class DevonObservedSource: DevonSelectionSource
---@field snapshot fun(winid?: integer, prior?: DevonSelectionSnapshot): DevonSelectionSnapshot?
---@field observe fun(fn: fun(event: "invalidate"|"read"|"destroy")): fun()

---@class DevonAttachmentContext
---@field pane string
---@field bufnr integer
---@field winid? integer          -- 窗格隐藏时为 nil
---@field generation integer
---@field attachment? DevonAttachmentMode
---@field role? string
---@field _set_right_chrome? fun(fragments: DevonFragment[] | nil) -- 布局内部钩子
---@field on_dispose fun(fn: fun()): fun()

---@class DevonWidget -- 内置与调用方自定义窗格控件的稳定挂载协议
---@field attach fun(self: DevonWidget, ctx: DevonAttachmentContext)
---@field detach fun(self: DevonWidget, ctx?: DevonAttachmentContext)
---@field on_resize? fun(self: DevonWidget, ctx: DevonAttachmentContext)
---@field selection_source? fun(self: DevonWidget): DevonSelectionSource | nil
---@field destroy fun(self: DevonWidget)

---@class DevonCancelToken
---@field cancel fun(self: DevonCancelToken)
---@field is_cancelled fun(self: DevonCancelToken): boolean
---@field on_cancel fun(self: DevonCancelToken, fn: fun()): fun() -- 返回退订函数

---@class DevonGuard
---@field next fun(self: DevonGuard, scope?: string): integer
---@field is_current fun(self: DevonGuard, token: integer, scope?: string): boolean
---@field cancel fun(self: DevonGuard, scope?: string)

---@class DevonHandle
---@field cancel fun(self: DevonHandle)
---@field close fun(self: DevonHandle)
---@field is_open fun(self: DevonHandle): boolean
---@field on DevonPromptOn
---@field update fun(self: DevonHandle, patch: DevonPromptUpdatePatch)

---@alias DevonPromptOn
---| fun(self: DevonHandle, event: "change" | "submit", fn: fun(value: string)): fun()
---| fun(self: DevonHandle, event: "cancel", fn: fun()): fun()
---| fun(self: DevonHandle, event: "close", fn: fun(value: string | nil)): fun()

---@alias DevonConfirmOn
---| fun(self: DevonConfirmHandle, event: "select", fn: fun(choice: "cancel" | "confirm")): fun()
---| fun(self: DevonConfirmHandle, event: "confirm" | "cancel", fn: fun()): fun()
---| fun(self: DevonConfirmHandle, event: "close", fn: fun(confirmed: boolean)): fun()

---@class DevonConfirmHandle: DevonHandle
---@field on DevonConfirmOn
---@field update fun(self: DevonConfirmHandle, patch: DevonConfirmUpdatePatch, token?: integer)
---@field mark_stale fun(self: DevonConfirmHandle, reason?: string): integer?
---@field approved fun(self: DevonConfirmHandle): DevonReview?

---@class DevonPromptAPI
---@overload fun(opts: DevonPromptOpts, done: fun(value: string | nil)): DevonHandle
---@field open fun(opts: DevonPromptOpts, done: fun(value: string | nil)): DevonHandle

---@class DevonConfirmAPI
---@overload fun(opts: DevonConfirmOpts, done: fun(confirmed: boolean)): DevonConfirmHandle
---@field open fun(opts: DevonConfirmOpts, done: fun(confirmed: boolean)): DevonConfirmHandle

---@class DevonPromptUpdatePatch
---@field title? DevonTitle
---@field prompt? string

---@class DevonConfirmUpdatePatch
---@field preview? DevonReviewPreview
---@field enabled? boolean
---@field reason? string
---@field title? DevonTitle
---@field message? string | DevonFragment[]
---@field confirm_label? string
---@field cancel_label? string

---@class DevonCursorCtx
---@field winid integer
---@field bufnr integer
---@field item? any

---@class DevonDisplayOpts
---@field bufnr? integer
---@field attachment? "owned_display" | "lent_display"
---@field client? string
---@field icons? DevonIconsSpec
---@field highlights? table<string, string>
---@field padding? integer

---@class DevonTableOpts: DevonDisplayOpts
---@field columns DevonColumnSpec[]
---@field show_header? boolean
---@field on_cursor? fun(id: string | nil, ctx: DevonCursorCtx)

---@class DevonTreeOpts: DevonDisplayOpts
---@field columns? DevonColumnSpec[]
---@field on_expand? fun(id: string, done: fun(children: DevonTreeNode[]?, err?: any))
---@field indent? integer
---@field on_cursor? fun(id: string | nil, ctx: DevonCursorCtx)
---@field format_node? fun(node: DevonTreeNode, ctx: {depth: integer, expanded: boolean, marked: boolean, width: integer, icons: table<string, string>}): string | DevonFragment[]

---@class DevonLogOpts: DevonDisplayOpts
---@field max_lines? integer
---@field max_queue_bytes? integer
---@field max_partial_bytes? integer
---@field flush_ms? integer
---@field follow? boolean

---@class DevonDisplayWidget: DevonWidget
---@field mount fun(self: DevonDisplayWidget, target: DevonPane | integer)
---@field set_state fun(self: DevonDisplayWidget, kind: DevonStateKind, msg?: string | DevonFragment[])

---@class DevonRowWidget: DevonDisplayWidget
---@field current_id fun(self: DevonRowWidget, winid?: integer): string | nil
---@field select_by_id fun(self: DevonRowWidget, id: string, winid?: integer): boolean
---@field selection_source fun(self: DevonRowWidget): DevonObservedSource
---@field on fun(self: DevonRowWidget, event: "cursor", fn: fun(id: string | nil, ctx: DevonCursorCtx)): fun()
---@field batch fun(self: DevonRowWidget, work: fun())

---@class DevonTable: DevonRowWidget
---@field render fun(self: DevonTable, rows: DevonRowSpec[])
---@field get fun(self: DevonTable, id: string): DevonRowSpec | nil
---@field update_cell fun(self: DevonTable, id: string, col_id: string, cell: DevonCellSpec)

---@class DevonTree: DevonRowWidget
---@field update_node fun(self: DevonTree, id: string, patch: DevonTreeNodePatch)
---@field render fun(self: DevonTree, nodes: DevonTreeNode[])
---@field get fun(self: DevonTree, id: string): DevonTreeNode | nil
---@field toggle fun(self: DevonTree, id?: string)
---@field expand fun(self: DevonTree, id?: string)
---@field collapse fun(self: DevonTree, id?: string)

---@class DevonResumeResult
---@field unread integer
---@field truncated boolean

---@class DevonLog: DevonDisplayWidget
---@field pause fun(self: DevonLog)
---@field resume fun(self: DevonLog): DevonResumeResult
---@field append fun(self: DevonLog, chunks: string | string[])
---@field clear fun(self: DevonLog)
---@field set_follow fun(self: DevonLog, enabled: boolean)
---@field bufnr fun(self: DevonLog): integer

---@class DevonColumnSpec
---@field id string
---@field title string
---@field width? integer          -- 固定显示格宽；省略时自动计算并受 max_width 约束
---@field max_width? integer      -- 自动列宽上限
---@field min_width? integer      -- 默认 min(4, 标题宽度)；右对齐数值列常取 5–7
---@field priority? integer       -- 数值越高越晚隐藏。表格首列和树标签必留。
---@field flex? number            -- 剩余宽度分配权重；默认 0（主标签列为 1）
---@field align? "left" | "right" -- 表格默认 "left"，树遥测列默认 "right"

---@class DevonRowSpec
---@field id string                        -- 表内唯一稳定后端 ID（重复报错）
---@field cells table<string, DevonCellSpec>
---@field hl? DevonHl                      -- 可选整行基础语义高亮
---@field data? any                        -- 调用方透传载荷，经 ctx.item / widget:get(id) 暴露

---@class DevonTreeNode
---@field id string               -- 整棵树唯一稳定 ID（同一实体跨分组时推荐 "group/node"）
---@field label string            -- 主显示文本
---@field section? boolean        -- 渲染为可折叠区块标题（候选）
---@field children? DevonTreeNode[]
---@field has_children? boolean
---@field load_key? string
---@field expanded? boolean       -- 仅首次出现时的初始展开态（默认 false）
---@field columns? table<string, DevonCellSpec>
---@field hl? DevonHl
---@field data? any               -- 调用方透传载荷，经 ctx.item / widget:get(id) 暴露

---@class DevonTreeNodePatch
---@field label? string
---@field columns? table<string, DevonCellSpec>
---@field hl? DevonHl
---@field data? any

---@class DevonActionCtx
---@field id? string
---@field ids? string[]           -- 候选
---@field item? any
---@field col_id? string          -- 候选
---@field count integer           -- vim.v.count
---@field pane? string
---@field bufnr integer
---@field winid integer
---@field widget? DevonWidget
---@field layout? DevonLayout

---@class DevonActionSpec
---@field key string              -- 禁用 <leader> 与 <SID>，n/x/o 模式下保留反向搜索前缀
---@field mode? string | string[] -- 默认 "n"；批量动作可声明 "x"
---@field desc string
---@field fn fun(ctx: DevonActionCtx)
---@field nowait? boolean         -- 默认 false（避免遮蔽 gg / g? 等多键映射）
---@field visible? boolean        -- 是否在紧凑 chrome footer/winbar 中展示，默认 true

---@class DevonActionsHandle
---@field detach fun(self: DevonActionsHandle)
---@field open_help fun(self: DevonActionsHandle): DevonWin | nil -- 成功时返回已打开的帮助窗口，空间不足时返回 nil

---@class DevonWin
---@field open fun(self: DevonWin): integer | nil
---@field hide fun(self: DevonWin): boolean
---@field show fun(self: DevonWin): boolean
---@field close fun(self: DevonWin)
---@field update fun(self: DevonWin, cfg: table)
---@field set_buf fun(self: DevonWin, bufnr: integer, opts?: { attachment?: DevonAttachmentMode }): boolean
---@field focus fun(self: DevonWin): boolean
---@field is_open fun(self: DevonWin): boolean
---@field bufnr fun(self: DevonWin): integer
---@field winid fun(self: DevonWin): integer | nil
---@field set_chrome fun(self: DevonWin, slot: "left" | "center" | "right", fragments: DevonFragment[] | nil)
---@field scroll fun(self: DevonWin, delta: integer)
---@field destroy fun(self: DevonWin)

---@class DevonWinOpts: DevonStyle
---@field role? string            -- 内置预设："panel" | "detail" | "prompt" | "confirm" | "select" | "help" | "composer" | "code"
---@field position? "left" | "right" | "above" | "below"
---@field relative? "editor" | "win" | "cursor"
---@field bufnr? integer          -- 省略时创建并持有 scratch 缓冲
---@field attachment? DevonAttachmentMode
---@field filetype? string        -- 仅用于新建的自有临时缓冲
---@field client? string          -- 供 close_all({ client = ... }) 隔离的客户端命名空间
---@field enter? boolean          -- 打开时是否聚焦，默认 true
---@field win_opts? table | "inherit" -- "inherit" 不施加基线 UI win_opts 或 winfixbuf（role="code" 默认）
---@field anchor? DevonAnchor
---@field owner? DevonPaneRef     -- anchor 兼容别名
---@field owner_win? integer      -- anchor 兼容别名
---@field on_close? fun()

---@class DevonPane
---@field name string
---@field bufnr fun(self: DevonPane): integer
---@field winid fun(self: DevonPane): integer | nil
---@field is_visible fun(self: DevonPane): boolean
---@field set_buf fun(self: DevonPane, bufnr: integer, opts?: { attachment?: DevonAttachmentMode }): boolean
---@field mount fun(self: DevonPane, widget: DevonWidget)
---@field focus fun(self: DevonPane): boolean
---@field scroll fun(self: DevonPane, delta: integer)
---@field set_chrome fun(self: DevonPane, slot: "left" | "center" | "right", fragments: DevonFragment[] | nil)

---@class DevonPaneSpec: DevonStyle
---@field name string
---@field role? string            -- 默认 "panel"；借入代码/差异缓冲请用 "code"
---@field size? DevonSize         -- 主拆分轴钳制尺寸（覆盖继承的 width/height 对应轴）；size.min 驱动 auto 方向切换断点
---@field collapse_priority? integer
---@field bufnr? integer          -- 省略时由布局创建并持有 scratch 缓冲
---@field attachment? DevonAttachmentMode
---@field filetype? string        -- 仅应用于新建的临时缓冲
---@field widget? DevonWidget     -- 可选自动挂载到本窗格的控件
---@field actions? DevonActionSpec[]
---@field help_key? string | false -- 展示窗格默认 g?，代码窗格须显式指定

---@class DevonLayout
---@field open fun(self: DevonLayout): boolean
---@field close fun(self: DevonLayout)
---@field destroy fun(self: DevonLayout)
---@field is_open fun(self: DevonLayout): boolean
---@field pane fun(self: DevonLayout, name: string): DevonPane | nil
---@field winid fun(self: DevonLayout, name: string): integer | nil
---@field focus fun(self: DevonLayout, name: string): boolean
---@field orientation fun(self: DevonLayout): "horizontal" | "vertical" | "single"
---@field switch_pane fun(self: DevonLayout, name: string): boolean
---@field cycle_pane fun(self: DevonLayout, step?: integer): boolean
---@field toggle_zoom fun(self: DevonLayout, name?: string): boolean
---@field on fun(self: DevonLayout, event: string, fn: fun(...)): fun()

---@class DevonLayoutBox
---@field direction "horizontal" | "vertical"
---@field children (DevonLayoutBox | DevonPaneSpec)[]

---@class DevonLayoutSpec: DevonStyle
---@field mode? "float" | "split" -- 默认为 "float"。独立标签页采用文档中的 :tabnew + split 配方
---@field position? "left" | "right" | "above" | "below"
---@field client? string          -- 供 close_all({ client = ... }) 隔离的客户端命名空间
---@field panes? DevonPaneSpec[]
---@field root? DevonLayoutBox
---@field orientation? "auto" | "horizontal" | "vertical" | "single" -- 默认 "auto"
---@field breakpoints? { horizontal?: { cols?: integer, lines?: integer }, vertical?: { cols?: integer, lines?: integer } }
---@field hysteresis? integer     -- 默认 4 格（防止拖动边框时反复重建）
---@field close_keys? string[] | false -- 展示窗格默认 { "q" }，代码窗格默认无。false 或 {} 禁用。
---@field on_pane_rebind? fun(pane: string, winid: integer | nil)
---@field on_close? fun()

---@class DevonPromptOpts: DevonStyle
---@field prompt? string
---@field default? string
---@field pane? DevonPane         -- 嵌入到布局窗格而非弹出浮窗
---@field anchor? DevonAnchor
---@field owner? DevonPaneRef     -- anchor 兼容别名
---@field owner_win? integer      -- anchor 兼容别名
---@field on_change? fun(val: string)
---@field debounce_ms? integer
---@field esc_behavior? "cancel" | "normal" -- 默认 "cancel"
---@field join_newlines? string   -- 默认 " "（提交时拼接换行，不 trim 用户空白）
---@field client? string

---@class DevonFollowContext
---@field item any
---@field winid? integer
---@field bufnr integer
---@field token integer

---@alias DevonPreviewRenderer fun(id: string, ctx: DevonFollowContext, done: fun(spec: DevonPreviewSpec?, err?: any)): DevonPreviewSpec?

---@class DevonFollowOpts
---@field debounce_ms? integer
---@field scroll_keys? boolean

---@class DevonPreviewController
---@field scroll fun(self: DevonPreviewController, delta: integer)
---@field destroy fun(self: DevonPreviewController)

---@class DevonPreviewSpec
---@field lines? string[]
---@field doc? DevonDoc
---@field bufnr? integer          -- 借入只读展示；绝不修改 modifiable/filetype
---@field filetype? string        -- 仅作用于 Devon 自有 scratch 预览缓冲

---@class DevonReview
---@field id string
---@field name string
---@field version string

---@class DevonReviewPreview: DevonPreviewSpec
---@field review DevonReview
---@field changedtick? integer

---@class DevonConfirmOpts: DevonStyle
---@field title DevonTitle
---@field message? string | DevonFragment[]
---@field confirm_label? string
---@field cancel_label? string
---@field anchor? DevonAnchor
---@field owner? DevonPaneRef     -- anchor 兼容别名
---@field owner_win? integer      -- anchor 兼容别名
---@field cancel_on? DevonCancelToken
---@field bind? { widget: table, id: string, cancel_on_hidden?: boolean } -- 同步观察每次失效，即使画面尚未提交
---@field preview? DevonReviewPreview
---@field arm_delay_ms? integer
---@field on_regenerate? fun(handle: DevonConfirmHandle, token: integer)
---@field enabled? boolean
---@field reason? string
---@field client? string

---@class DevonNotifyOpts
---@field key? string            -- 进程内共享的进度键，建议带客户端前缀
---@field done? boolean
---@field status? "running" | "success" | "failed" | "cancel"
---@field percent? integer       -- nil 表示未知，0..100 不决定是否完成
---@field title? string
---@field source? string
---@field clear_after_ms? integer

---@class DevonStatusOpts
---@field max_width? integer
---@field escape_statusline? boolean

---@class DevonStatusItem
---@field key string
---@field text string
---@field level integer
---@field done boolean
---@field updated_at integer      -- 发布时的单调时钟整数毫秒值
---@field status? "running" | "success" | "failed" | "cancel" -- 与 Neovim 0.12 对齐
---@field percent? integer        -- 确定进度时为 0..100
---@field title? string
---@field source? string

---@class DevonKvOpts
---@field width? integer
---@field indent? integer

---@class DevonKvItem
---@field label string
---@field value string | DevonFragment[]
---@field badge? { text: string, hl?: DevonHl } -- 文本+颜色双编码徽标，如 { text = "[stale]", hl = "DevonStale" }

---@class DevonSelectItem
---@field id string
---@field label string | DevonFragment[]
---@field desc? string
---@field disabled? boolean
```

<a name="layer-0-core"></a>

## 7. Layer 0 — 渲染、主题、图标、尺寸与所有权内核

- **`theme`（21 个 `Devon*` 令牌，至 `v1.0.0` 硬上限 24 个；14 槽图标目录，上限 20 个）：**
  - **21 个规范令牌：** `DevonNormal`、`DevonBorder`、`DevonBorderActive`（默认 `DevonAccent`）、`DevonTitle`、`DevonTitleActive`（默认 `FloatTitle`）、`DevonFooter`、`DevonCursorLine`、`DevonHeader`、`DevonAccent`、`DevonKey`（默认 `Special`）、`DevonDim`（默认 `NonText`）、`DevonMatch`（默认 `Special`）、`DevonOk`、`DevonWarn`、`DevonError`、`DevonInfo`、`DevonMuted`、`DevonStale`、`DevonUnknown`、`DevonEstimated`、`DevonMark`。刻意不设：`DevonBadge` 胶囊背景（16 色终端观感差）、`DevonDiff*`（直接传原生 `Added`/`Changed`/`Removed`/`DiffAdd`）、按控件拆分的令牌家族（改用单实例重映射）。
  - **三种 `setup({ highlights })` 形式：** 链接字符串、显式 `nvim_set_hl` 属性表（只配 RGB 未配 `ctermfg`/`ctermbg` 时在 `:checkhealth devon` 警告）、动态回调函数 `fun(ctx: DevonThemeCtx): table`（惰性求值并在 `ColorScheme` 经 `pcall` 重算，出错回退默认）。单实例 `DevonStyle.highlights` 仅支持令牌名称重映射（在编译区间与拼装 `winhighlight` 时解析，不修改全局高亮也不调 `nvim_win_set_hl_ns`）。
  - **迟到 `setup()` 优先级：** 对全部三种形式统一追踪 Devon 默认、宿主覆写与用户/配色方案定义。未知键忽略并在 `:checkhealth` 报告。
  - **区间高亮优先级：** 数组 `DevonHl` 严格按 **行基础高亮 → 单元格高亮 → 语义覆盖**（`DevonMatch` / `DevonMark`）解析，不依赖虚拟文本的 `hl_mode`。
  - **内置图标预设（默认 `"ascii"`，可选 `"unicode"` 与显式开启的 Nerd Font v3 `"nerd"`）：**

| 槽位 | `ascii`（默认） | `unicode` | `nerd`（Nerd Font v3，显式开启） | 宽度分组 |
| --- | --- | --- | --- | --- |
| `expanded` / `collapsed` / `leaf` | `v` / `>` / ` ` | `▾` / `▸` / ` ` | `U+F0D7`（`nf-fa-caret_down`）/ `U+F0DA`（`nf-fa-caret_right`）/ ` ` | 折叠符号（按最宽对齐） |
| `indent_guide` | `  ` | `│ ` | `│ ` | 缩进 |
| `mark` | `*` | `●` | `U+F111`（`nf-fa-circle`） | 标记（未标记以空格补齐） |
| `truncate` | `>` | `…` | `…` | 1 格 |
| `separator` | `\|` | `│` | `│` | 1 格 |
| `hint_sep` | `  ` | ` · ` | ` · ` | 自由宽度 |
| `prompt` | `> ` | `❯ ` | `U+F054`（`nf-fa-chevron_right`）+ ` ` | 自由宽度 |
| `ok` / `warn` / `error` / `info` / `loading` | `+` `!` `x` `i` `...` | `✓` `!` `✗` `i` `…` | `U+F058` `U+F071` `U+F057` `U+F05A` `…`（`nf-fa-circle_check`/`triangle_exclamation`/`circle_xmark`/`circle_info`） | 始终配合文本；`loading` 为静态符号 |

  - 每个槽位按运行时 `strdisplaywidth()`（尊重 `setcellwidths()`）实测，同宽度分组自动对齐至组内最大宽度。`"unicode"` 排除带 emoji 展示属性的码位，且在 `ambiwidth=double` 下发生宽变的符号自动回退至 `"ascii"`（在 `:checkhealth` 报告）。`"nerd"` 严格显式开启（绝不自动探测，宿主可按 `vim.g.have_nerd_font and "nerd" or "ascii"` 接入），采用稳定的 Font Awesome BMP PUA 码位（`U+F000..U+F2FF`，不受 Nerd Font v2->v3 `nf-mdi` 迁移影响），在 `ambiwidth=double` 下保持按运行时 `strdisplaywidth()` 对齐。若 `ambiwidth=double` 且未配置 `setcellwidths()`，则在 `:checkhealth` 给出提示。文件类型/领域图标库（`mini.icons`、`nvim-web-devicons`）保留在零依赖内核之外，可通过 `format_node`、`cells` 或 `DevonTitle` 传入 `DevonFragment[]` 组合；`blend()` 保留在 `doc/devon.txt` 配方中。
- **`style`（`DevonStyle` 与钳制 `DevonSize`）：**
  - 边框严格按 **单实例 -> `setup()` -> 非空只读 `vim.o.winborder` -> `"rounded"`** 解析（结构浮窗始终 `"none"`）。按实际动态占格扣除 `cmdheight`（含 `0`）、`laststatus`、`showtabline` 及非对称边框边缘。
  - 默认钳制尺寸（`DevonSize`）：控制台浮窗 `{ ratio = 0.85, min = 60, max = 180 }` × `{ ratio = 0.85, min = 16, max = 60 }`；分屏侧栏 `{ ratio = 0.3, min = 30, max = 60 }`；`confirm` `"auto"` `[40, 80]`；`select` `"auto"` `[30, 72]`、最大 60% 高度；`prompt` `{ ratio = 0.5, min = 30, max = 80 }` × `1`；`help` `"auto"` 最大 `100`（宽屏多列网格）。
  - 内部 `zindex < 100`（`layout = 50 < prompt = 60 < composer = 65 < confirm/select = 70 < help = 80`，可配 `zindex_base`）。基线 UI `win_opts` 绝不施加于 `role = "code"` 或 `win_opts = "inherit"`。
- **`text`（纯函数）与 `render`（公共增量补丁器与自适应列分配器）：**
  - `text.compile(fragments, opts?) -> DevonLine` 与 `text.fit(fragments, width, opts?) -> DevonFragment[]` 均为纯函数，不初始化高亮或自动命令。
  - `render.apply(bufnr, ns, doc, opts?)` 在写入前校验 ID，独立计算文本、区间和 `id <-> row` 映射的变化。无变更或仅高亮变更时文本写入为零。水平 `padding` 在行首加入空格，右侧仅预留宽度，不写尾随空格或垂直填充行。渲染器实现 `DevonSelectionSource`。
  - `ui.kv.format(items, opts?) -> DevonDoc` 按输入顺序每项生成一行，空数组返回空文档。可选非负整数 `width` 包含缩进 `indent`（默认 0 格），省略宽度则使用自然宽度。格式化时规范化控制字符，按显示格裁剪并计算最终 UTF-8 字节跨度，无需读取窗口或注册高亮。
  - 优先为完整徽标留空，再容纳标签和值。正宽不足以显示 `[stale]`、`[unknown]` 或 `[est]` 时，分别保留 `S`、`?` 或 `E`，配合 `DevonStale`、`DevonUnknown` 或 `DevonEstimated`。自定义徽标默认使用 `DevonInfo`，空间不足时缩为 `>`。零宽时每项保留一个无跨度的空行。
  - 行数改变时，用 `vim.text.diff` 定位分散的变更段，自下而上写入。行数相同时，用 `nvim_buf_set_text` 按 UTF-8 边界仅写入变更字节。恢复未改文本上的命名标记，调整后缀的字节列并保留行尾哨兵值 `vim.v.maxcol`。无关标记与折叠保持不变。
  - **纯 O(列数) 自适应列分配**按四步处理。（1）当 `sum(min_width) + separators > width` 时依次隐藏最低 `priority` 列，以 `DevonDim` 高亮向装饰栏 `right` 槽位提供 `+N cols`。（2）分配受 `width`/`max_width` 约束的自然宽度。（3）按 `flex` 分摊盈余宽度。（4）不足时压缩低 `priority` 列至 `min_width` 再以 `icons.truncate` 截断。
- **`buf` 与 `guard`：**
  - `buf` 为自有临时缓冲（`owned_display` 或 `owned_editable`）设置 `b:devon_role` 和 `b:devon_client`。调用方保留 `lent_display` 和 `borrowed_readonly` 缓冲的销毁权。展示缓冲允许一个文本写入者和多个按命名空间隔离的装饰挂载。借入缓冲不授予文本写入权。Layer 3 重导出 `yank(text, opts?)`。
  - `guard` 提供 `guard.new()`（`:next`、`:is_current`、`:cancel`）、`guard.token()`（`DevonCancelToken`）、按 tick 合并（`batch(fn)`）及异步数据 `vim.in_fast_event()` 调度，保持构造函数同步。

<a name="layer-1-windows"></a>

## 8. Layer 1 — 窗口、多分辨率布局、装饰栏、动作与预览

- **`win`** 支撑 `devon.popup` 和 `devon.split`。句柄幂等提供 `open()`、`hide()`、`show()`、`update(cfg)`、`focus()`、`is_open()`、`bufnr()`、`winid()`、`set_chrome()` 与 `destroy()`。隐藏与缩放时保留可复用的窗口 ID。浮窗使用 `hide = true` 和 `nvim_win_set_config`。切换缓冲时用 `pcall` 保护操作并恢复 `winfixbuf`，复核窗口与缓冲后才重新应用仍归 Devon 持有的装饰栏。
  - 分屏仅移动与实际相邻窗框的共享边界，保持另一轴、无关兄弟窗与焦点稳定。有 `nvim_win_resize` 时固定外边，未改轴传 `-1`。`0.12.0` 等缺少该接口的版本通过 `nvim_win_set_width` 或 `nvim_win_set_height` 调整目标窗或前一相邻窗。边界固定或无法确定时保持原状。
  - 分屏与布局同步打开。`0.13` 的 `DiffUpdated` 期间若打开被拒，须回滚，不能遗留新增窗口、绑定、映射或监听，也不能移动焦点。失败后销毁句柄。按[延后打开配方](../doc/devon.txt)用 `vim.schedule` 排到刷新后尝试一次。执行前复核客户端、请求代次、标签页、来源窗口、缓冲与挂载归属，丢弃过期请求。`guard.schedule` 可能立即执行。
- **`layout`（`ui.layout.new(spec) -> DevonLayout`）：**
  - 使用 `mode = "float" | "split"`，独立标签页可用 `:tabnew` 配合分屏。可传含一至三个窗格的 `panes`，或传有序的 `root`，二选一。嵌套盒为 `DevonLayoutBox`，叶为 `DevonPaneSpec`。重名、复用子树、环、少于两个子项的盒、非法方向或超过三个叶均在分配资源前拒绝。`switch_pane`、`cycle_pane` 和 `routes 1/3` 等编号按深度优先顺序处理。隐藏窗格报告 `winid = nil`。
  - 平铺的 `orientation = "auto"` 依次尝试横排（默认 96 列）、竖排（60 列且有 20 行可用空间）、单窗。嵌套盒以自身 `direction` 为首选，先试原树，再按根的相反方向平铺，仍放不下且有嵌套时按根方向平铺。均不可行则仅显示活动叶。自底向上合并最小尺寸、边框、分隔线和装饰栏，自顶向下按轴分配。窗格最小值和 `breakpoints` 可调整阈值。整体固定方向时不翻转，并须保留正内径。
  - `layout:toggle_zoom(name?)` 放大活动窗格或指定窗格，无默认快捷键。换名切换目标，同名或省略名称还原最初上下文。未知名称返回假。主动放大独立于自动折叠，尺寸变化时仍保持放大。还原时重测所属页，先按零回差尝试原多窗排列，再按当前空间重新初选。自动扩展增加 `hysteresis`（默认 4 格）。默认断点下，主动还原横排需 96 列，从竖排自动扩展需 100 列。
  - 保留各读者的阅读位置和稳定选择，用户后续改选优先。只在布局仍拥有焦点时还原焦点。实际根方向或 `single` 状态成功变更后才触发 `layout:on("orientation", fn)`。内部重排失败时恢复仍归布局所有的绑定和视图，传播首错。外部关窗和显式关闭优先于回滚。
  - 每个控制台拥有一组可释放的监听，独立窗口自行跟踪尺寸。合并相关的 `VimResized`、`WinResized`、选项、标签页和窗口变化。`update({})` 也会重新测量。按所属页扣除命令行、状态栏与标签栏实际占行，仅扣一次，临时覆盖不占行。若 `cmdheight` 属于标签页局部选项，则直接读取目标页的值。否则按 `0.12.0` 的处理方式，在离页前缓存该值。未知时推迟后台尺寸写入至回页，绝不套用前台页高度或抢焦点。回页和 `CmdlineLeave` 后复核。
  - 按预期窗口 ID 和重排代次区分内部调整与外部关闭，过期回调不得重开已关闭的窗口。仅在 Devon 主动关闭唯一标签页最后一个普通窗口时创建空白替代窗口防止 `E444`。嵌套模态框仅在仍持有焦点时按有效的 `(tabpage, winid)` 逐层恢复焦点。
  - 暴露 `DevonPane` 用于挂载强类型 `DevonWidget`。布局先运行该挂载的 `on_dispose` 钩子，再把同一上下文传给 `detach(ctx)`。多个窗口乱序解除挂载时，控件可释放对应的视图。控件可以忽略这个可选上下文。
- **`chrome`（单一 `winbar` / `title` / `footer` 归属）：**
  - 标题与页脚先经 `text.fit()` 裁剪。有边框浮窗使用原生 `title`、`title_pos` 和 `footer`。分屏与无边框浮窗使用 `winbar`，取 `DevonHl` 数组末项用于 `%#Group#`，将 `%` 一次转义为 `%%`。空间充足时两处均原样显示 `~/repo $HOME 50%`。
  - 纯函数 `chrome.fit(slots, W)` 六级降级梯：**L0**（`left + center + right`）-> **L1**（省 `center`）-> **L2**（`right` 缩为 `g? help`）-> **L3**（截断标题 + 计数）-> **L4**（仅截断标题）-> **L5**（单行无边框浮窗省略 `winbar` 防 `E36`）。**适配救援：** 可见浮窗带边框放不下而无边框可容纳时降级 `border = "none"`。
  - 焦点提示（>= 2 个可见窗格布局）：按 tick 合并的 `WinEnter` 更新浮窗 Devon 持有的 `FloatBorder:DevonBorder[Active]` / `FloatTitle:DevonTitle[Active]`，分屏使用 `WinBar`/`WinBarNC` + `DevonTitleActive`；绝不触碰 `role = "code"` 的 `winhighlight`。
  - 位置指示（仅内容溢出窗口高度时展示）：`winbar` 使用原生 `%l/%L` 或 `%P`，浮窗 `footer` 经合并 `CursorMoved` 更新 `12/80`。
- **`actions`**（`devon.help.attach`）经 `DevonSelectionSource` 解析 `DevonActionCtx`。紧凑提示使用 `DevonKey` 和 `DevonMuted`，分隔符 `hint_sep` 使用 `DevonDim`。帮助键打开多列速查浮窗。
  - 展示窗格默认用 `q` 关闭，帮助键使用宿主配置或 `g?`。实际绑定为 `role = "code"` 或 `borrowed_readonly` 时两键均不隐式安装。布局显式设置 `close_keys = { "q" }` 可在命中订阅的窗口内恢复关闭键并占用 `q` 前缀。设为 `close_keys = false` 或 `close_keys = {}` 可禁用关闭键。窗格显式指定 `help_key` 后，即使没有其他动作也可启用帮助，设为 `false` 或 `""` 即禁用。换绑或提示框归还窗格时按实际角色重判。
  - 安装缓冲局部映射前整批预检，默认 `nowait = false`。拒绝 `<leader>`、`<SID>`、重复的 `(mode, key)` 和冲突的 `nowait` 配置。展开模式、`<LocalLeader>` 与键码后，在普通、可视和操作符等待模式（`n`、`x`、`o`）保留所有 `?` 前缀。`?x` 使整批失败并保留原映射，`g?` 合法。
  - 优先分派给当前窗口，其次是显式缓冲订阅。未命中的视图保留原生输入与用户映射，包括计数、寄存器、`qa` 录制以及适用版本的 `q=` 跟随。重定向或乱序卸载时只释放该挂载仍持有的映射和 `winbar`，保留用户后设的映射。
- **`ui.preview.follow(source, target_pane, render_fn, opts?) -> DevonPreviewController`** 订阅表格或树的 `:selection_source()` 并立即读取已提交的选择。目标须为独立且空闲的展示窗格。缺少观察协议、目标与来源同窗或写权冲突时拒绝。优先读取实际活动的参与窗。焦点移向详情时保留最后一个来源。多个读者尚无明确选择时，等待参与窗激活。
  - `source.snapshot(winid?, prior?)` 返回 `DevonSelectionSnapshot` 或 nil。`source.observe(fn)` 返回可重复调用的退订函数。模型接受、改选或解绑时发 `invalidate`，成功提交并恢复视口或活动读者改变时发 `read`，销毁时发 `destroy`。来源隐藏时，仅可用 `prior` 核对原逻辑读者与未变的已提交选择，且不提供窗口号。保留 `id_at`、`item_at` 和原有光标事件契约。
  - `render_fn(id, ctx, done)` 可返回 `DevonPreviewSpec`，或用 `done(spec)`、`done(nil, err)` 完成一次。只读上下文包含 `item`、`bufnr`、可选 `winid` 和请求 `token`。回主循环并退出文本锁后，复核两端绑定、写权、令牌、内容和选择代次。撤下失效详情，重挂和恢复提交后自动补读。`debounce_ms` 为非负整数，默认 0。无关更新不推迟当前选择的一次性到期点。
  - `lines`、`doc` 和已加载文件的 `bufnr` 三选一。写入前整体验证 ID 和非空 UTF-8 字节跨度。带跨度的行须已规范化。仅自有临时预览缓冲接受 `filetype`。借用时保留文件的原选项、正文、标记、折叠、撤销和其他读者的视图。归还受阻时，解除阻碍后可重试 `:destroy()`。
  - 在来源窗按 `<C-d>`、`<C-u>` 可滚动半页详情，焦点不动。可设 `scroll_keys = false` 停用，或调用 `:scroll(delta)`。连续选择刷新时保留首行，内容缩短后夹取，换选择从第 1 行开始。`:destroy()` 撤销回包、定时器和订阅，只释放仍归本控制器的映射和展示。

<a name="layer-2-widgets"></a>

## 9. Layer 2 — 数据视图与交互控件

- **`ui.table.new(...)`** 与 **`ui.tree.new(...)`** 基于共享的 Layer 0 行引擎实现 `DevonWidget`。
  - 按 tick 合并更新（`:batch(fn)`），提供 `:mount(pane | winid)`、`:get(id)`、`:on("cursor", fn) -> unsubscribe`、`:set_state(state, msg?: string | DevonFragment[])` 与每窗口 `winsaveview()` 恢复。排序与过滤由调用方自行完成并向 `:render()` 传入有序数组。
  - `:get(id)` 同步反映已接受的数据。`selection_source()` 始终跟踪已渲染的屏幕行，光标事件携带活跃参与窗口的 `DevonCursorCtx`。同缓冲的视图按最窄可见参与窗口的可用宽度渲染。
  - **`v0.1.0` 核心：** `table`（`:render`、`:update_cell`、`:current_id`、`:select_by_id`、基于 `min_width`/`priority`/`flex` 的自适应列分配与 `+N cols` 指示）；`tree`（`:render`、`:toggle`、`:expand`、`:collapse`、`:current_id`、`:select_by_id`、`format_node(node, { depth, expanded, marked, width, icons })`）。
  - `tree:update_node(id, patch)` 只接受 `label`、`columns`、`hl` 和不透明的 `data`。按已声明的列 ID 合并，每个传入的格整体替换。非法单元格、未知节点或列、结构变更均在接受前整批拒绝。删除字段或改变拓扑须完整渲染。祖先汇总和隐藏节点均反映已接受的变更，只重绘变化的输出。
  - 树的 `columns` 按顺序声明，ID 唯一。保留主标签，辅助列默认右对齐，隐藏列通过 `+N cols` 提示。分隔及对齐均使用真实文本。当 `depth × indent` 超过最窄可见内容宽度的 40% 时，该行每层改用一个空格，不画引导线。调整大小后重新计算。
  - 配置 `on_expand(id, done)` 后，`has_children = true` 且省略 `children` 的分支在展开时按需加载一次。只接受首次 `done(children)` 或 `done(nil, err)`。显式子列表优先，含空列表。折叠、重排和补丁保留已加载的后代。折叠撤销该分支内的在途请求。交付时复核节点、祖先链、请求代次和展开状态。隐藏分支中的重复 ID 也须拒绝。失败后可显式重试。
  - 完整渲染时可改变非空 `load_key`，使该分支的请求和已缓存子项失效。节点和祖先都展开时立即补取，否则在下次展开时加载。换父、删除和重建也会中断连续性。其他分支保留各自的代次。
- **`ui.log.new({ bufnr?, attachment?, max_lines?, max_queue_bytes?, max_partial_bytes?, follow?, flush_ms?, ... })`：**
  - **`v0.1.0`** 提供 `:append(chunks)`、`:clear()`、`:set_follow(bool)`、`:set_state`、`:mount`、`:bufnr` 与 `:destroy`。自有日志首次写入前设局部 `undolevels = -1`，限制显示行数、待刷字节与未换行半行长度，剥离 ANSI 并处理 `\r` 覆盖，顶部裁剪时按窗口修正光标与 `topline`，销毁后忽略迟到追加。
  - `:pause()` 为本日志的全部读者冻结流式正文。重复暂停保留原区间，解析和三项上限始终有效。`:set_follow(false)` 只改变追尾行为。`:resume()` 合并一次，返回 `{ unread = n, truncated = boolean }`，有空间时也在装饰栏显示。区间内每条完成的逻辑行只计一次，含空行和已淘汰行。暂停前已完成的待刷行不计入。
  - 丢弃或缩短数据均报告截断，包括完成行继承的半行截断。回车覆盖可重置该行原先的截断。仅裁掉已读旧行不计。各读者按记录和相对位置恢复，原行已淘汰则夹到最早存活行。只有原在末尾且启用跟随者追尾。重复恢复返回 `{ unread = 0, truncated = false }`。清空重置队列、解析器和计数，保留暂停开关。覆盖态保留至回到 ready。
- **`ui.prompt(opts, done) -> DevonHandle`** 接受 `DevonStyle`，在浮窗或嵌入式布局窗格（`opts.pane`）中使用 `filetype = "devon_prompt"`。在文本锁（`E565`）外合并派发 `on_change`。`<CR>` 提交请求等待待处理终端输入（含同批括号粘贴）应用后，再读取实时行并按 `join_newlines`（默认 `" "`，保留空白）拼接。随后作废待发 `on_change`、关闭、恢复适用的焦点并调用一次 `done(val | nil)`。支持补全菜单 `<CR>`、`i_<C-c>`、在 `on_change` 中取消和回调串联。`handle:update({ title?, prompt? })` 修改展示内容。
  - 创建提示缓冲区时，在设置名称和文件类型之前为本次请求保留绑定权。只有提示浮窗或接管窗格可使用它。退出插入模式时，等待宿主自动命令返回，避免把嵌套 `:normal` 误判为用户退出。
  - 嵌入式提示框接管可见的受管显示窗格，并暂停其控件、窗格动作与布局关闭键。隐藏、已关闭、`borrowed_readonly` 或 `role = "code"` 的窗格均不可接管。仅在成功恢复窗格后才提交已读取的值。恢复期间如果失去绑定或写入授权，则保留接替的绑定，提示框按取消处理。
- **`ui.confirm(opts, done) -> DevonConfirmHandle`** 接受 `DevonStyle`，要求提供标题，预选取消。`<CR>` 仅提交候选选择。只有显式确认当前展示内容才可能得到 `done(true)`。执行前须由后端复核目标和版本。
  - 普通确认保留 `handle:update({ title?, message?, confirm_label?, cancel_label? })`。措辞变化时重新选中取消。普通句柄的 `:approved()` 和 `:mark_stale()` 均返回 nil。要求预演的操作依赖 `confirm.preview`，缺少该能力时须停用该操作。
  - 传入 `DevonReviewPreview`，恰选一种预览来源，并提供 `review = { id = "A", name = "Route A", version = "v1" }`，三项均为非空字符串。若有 `bind.id` 则必须与目标一致。借用文件还须提供调用方原先记录的非负整数 `changedtick`，在展示、等待结束、提交和结算时核验。文件变更或失效须重新预演。目标名、预演首屏和选择须同时可见。成功展示后才开始 `arm_delay_ms`（默认 0）等待。`<C-d>` 和 `<C-u>` 仅滚动预演，焦点保留在选择窗。等待结束仍预选取消。
  - 预演有效期间，`handle:mark_stale(reason?)` 禁用确认、重置选择并返回新的整数令牌。构造时可提供 `on_regenerate(handle, token)` 请求刷新。对原目标调用 `handle:update({ preview = spec, enabled = true }, token)`，失败时调用 `handle:update({ enabled = false, reason = msg }, token)`。当前无效回包也消耗请求。过期、重复、关闭后或跨框回包均忽略。无令牌禁用会撤销刷新和等待。启用或替换预演须有新的有效回包。仅修改措辞不能解除禁用。
  - 肯定结果在首次事件前冻结已展示的 `DevonReview`。每次 `handle:approved()` 返回独立副本，含 `done(true)` 内及关闭后。其余结果均返回 nil。使用该 ID 和版本向后端发起一次复核与执行请求。列表改选不能改变获批目标。
  - `:render()` 接受数据集时 `bind` 即按该模型判断成员。删除目标或销毁来源时，在调用任何回调前使所有相关请求失效。同 ID 重建不能恢复授权。仅折叠时，只有 `cancel_on_hidden = true` 才会取消。允许外部过滤时，只传后端控制的 `cancel_on` 令牌，在删除时撤销。
  - 从打开到界面清理、焦点恢复及最后一次可能重入的查询结束，持续独立观察 `bind` 和 `cancel_on`。外部来源须同步报告每次失效，合并通知时须在失效当刻撤销令牌。成员查询可能撤销令牌，令牌查询也可能删除成员。任一授权丢失、无法核实、所属窗口失效、展示已变或待更新、主动取消或客户端清理，均按取消处理。
  - 最后一次查询返回后，复核清理前记录的窗口与缓冲归属、当前展示、所属窗口及累计失效情况。此后至首个结果事件开始分发之间不能运行外部代码。即使没有监听器，结果也在分发入口生效。后续撤销或退订不能改判。
- 两个模态控件也提供 `.open(opts, done)`。它们的 `on(event, fn)` 参数由 `DevonPromptOn` 和 `DevonConfirmOn` 定义。确认框在选项变化时派发 `"select"`。未知事件会触发校验错误。返回的退订函数可重复调用，也可在派发期间调用。
  - 锁定缓冲、清理界面并恢复适用的焦点后，先派发结果事件，再派发 `"close"`，每个事件按注册顺序同步调用监听器，随后调用一次 `done(...)`。提示框在释放时失去绑定会依次派发 `"cancel"`、带 `nil` 的 `"close"`，再调用 `done(nil)`。确认框只交付 `confirm() → close(true) → done(true)` 或 `cancel() → close(false) → done(false)`。
  - 监听器报错仍执行其余监听器与 `done`。确认框在 `done` 后逐一执行外部授权退订，每项一次，单项报错也继续。全部收尾后原样抛出查询、清理或交付中的首个错误。构造失败时释放资源与订阅，不派发终止事件。

<a name="layer-3-host-feedback"></a>

## 10. Layer 3 — 宿主接口、进度反馈、健康检查与测试辅助

- **`ui.api_level = 2`** 逐级累积，原有合法的等级 0 和等级 1 请求继续通过。`ui.has(feature)` 和 `ui.require({ api = n, features = { ... } })` 为纯查询。先核对整数等级（默认 0），再逐项检查稠密能力列表中的非空字符串。返回 `true, nil` 或 `false, reason`。子能力须逐键检查。移除稳定键前须至少提前一个完整 API 等级预告。实验键独立演进。
  - `ui.features.stable` 共 24 个键。保留原有 14 个键（`render`、`buf`、`guard`、`win`、`layout`、`chrome`、`actions`、`table`、`tree`、`log`、`prompt`、`confirm`、`status`、`health`）。第 2 级新增 10 个键（`preview.follow`、`confirm.preview`、`tree.update_node`、`tree.columns`、`tree.on_expand`、`kv`、`log.pause`、`layout.toggle_zoom`、`layout.root`、`status.native_progress`）。`ui.features.experimental` 仍有 `testing` 和 `testing.grid` 两个键。调用 `ui.help.attach()` 前检查 `actions`，调用 `ui.yank()` 前检查 `buf`。
- **`ui.setup(opts?)`** 将提供的 `DevonSetupOpts` 字段合并到共享默认配置。省略的键保留原值。传入 `highlights` 或 `icons` 会替换对应的配置。宿主默认值在打开或渲染时解析。独立客户端可通过 `DevonStyle` 按实例定制，无需调用 `setup()`。
- **`ui.notify(text, level?, opts?)`** 将无键消息委托给 `notify_sink` 或当前 `vim.notify`。进程内以非空完整 `key` 标识条目，不同客户端或 `source` 使用同一键会更新同一条目。发布时同步移到首位，`updated_at` 记录发布时单调时钟的整数毫秒值。同毫秒按发布先后排序。
  - `status_items()` 与主循环上的可选 `progress_sink(item)` 收到时间戳相同的独立快照。`percent` 缺省、`0` 和 `100` 分别保留。仅 `done = true` 或 `status` 为 `success`、`failed`、`cancel` 时任务结束。当前终态的 `WARN+` 还会送达通知接收方。
  - 终态按 `clear_after_ms` 过期（默认 `3000`，`0` 表示投递后立即移除）。旧代次回调不得投递或移除新项。过期不调用两个接收方。变更和过期均触发 `User DevonStatus`，`on_status_change` 调用间隔至少 `100` 毫秒。关闭视图、退订或调用 `close_all` 后，进度仍保留至到期或进程退出。
  - `status.native_progress` 表示适配器可用。仅宿主显式选择 `setup({ progress_sink = "native" })` 后启用。省略时沿用当前接收方，传函数则替换，传 `false` 则停用。切换只影响后续发布。适配器通过 `kind = "progress"` 的 `nvim_echo` 单向投递带键更新，避免重复显示。全局界面回调和状态栏选项保持原样。
  - 来源缺省、空串或保留值 `"nvim"` 时显示为 `"devon"`，运行中状态缺省时显示为 `"running"`。未给百分比区别于 0。运行中的任务达到 100% 仍保持活动。原生取消请求不会终结任务，只有所有者能报告结果。`done = true` 未明确终态时仅撤下已有显示，不推断成功。只用于撤下显示的取消附带 `data.devon.scope = "display"`。
  - 每个任务预留私有消息 ID，严格核对回执。重启任务分配新 ID。重入投递串行处理，先撤下旧显示再展示接任者。仅在后续发布或显式配置接收方时重试未确认的回执。状态项过期后仍可保留待清理的显示，不重复通知或改变业务过期时间。
- **`ui.status_items() -> DevonStatusItem[]`** 按最近更新优先返回。**`ui.status(opts?) -> string`** 将换行合并为空格，按 `max_width`（默认 48 格）裁剪最新文本与其他条目计数 `(+N)`，不自动追加百分比。两者均为纯读取，空闲时分别返回 `{}` 和 `""`。
- **`:checkhealth devon`** 分别报告运行版本、最低要求、目标支持线和固定样本。预发布和开发版低于同号正式版。低于 `0.12.0` 时报错并建议升级，对 `0.11` 正式版另提示可固定的提交。未知构建、达到底线的非正式版及高于目标线的正式版给出警告。两条目标线内的正式版均报告正常，包括矩阵外的 `0.12.6` 和矩阵内的 `0.13.0`。须读取本次完整报告，包括宿主设置之后的诊断。实际验收结果以交付记录为准。
- **`ui.testing`** 属于实验能力。`testing.grid()` 读取屏幕单元格。`testing.with_size` 在进入与恢复时各通知一次完整尺寸，设 `notify = false` 则保持静默。真实缩放可能产生中间事件。若原页 `cmdheight` 被自动夹紧，未观察到显式写入或不同实测值时，即使报错也恢复原值。屏蔽事件后再写相同值与未写入无法区分。不得将原值恢复到其他页。

<a name="host-integration"></a>

## 11. 宿主与独立客户端集成模式

Devon.nvim 是**进程级单例插件依赖（不可内联拷贝）**，零逐客户端工厂注入：

1. **编辑器宿主（如 `azalea.nvim`）：** 先经 `devon.require(...)` 校验能力，再调用一次 `devon.setup(...)` 配置主题链接/属性/动态派生钩子、图标预设、默认边框与状态栏/进度桥接；全局 `vim.ui.input` 与 `vim.ui.select` 仍由宿主自主管理。
2. **独立外部工具客户端（如 `hoopa-ring.nvim`）：** 声明 `dependencies = { "poryatlas/devon.nvim" }`，直接 `require("devon")`，经 `devon.require(...)` 校验能力，以 `client = "tool"` 隔离窗口归属，按需通过 `DevonStyle` 定制单实例样式，并将 `devon.setup()` 交由宿主调用。

```lua
-- 编辑器宿主先检查能力，再全局配置一次。
local devon = require("devon")
if devon.require({ api = 1, features = { "status" } }) then
  devon.setup({
    border = "rounded",
    help_key = "g?",
    progress_sink = devon.has("status.native_progress") and "native" or nil,
    icons = vim.g.have_nerd_font and "nerd" or "unicode", -- 或 "ascii"（默认）/ 局部覆盖表
    highlights = function(ctx)
      return {
        DevonBorderActive = "DiagnosticInfo", -- 链接形式
        DevonKey = { fg = "#89b4fa", ctermfg = 12, bold = true }, -- 显式属性表（含 cterm 回退）
      }
    end,
    on_status_change = function() vim.cmd.redrawstatus() end,
  })
end

-- 独立工具客户端直接使用 API。
local devon = require("devon")
local ok, err = devon.require({
  api = 1,
  features = { "layout", "tree", "table", "log", "prompt", "confirm", "status" },
})
if not ok then
  vim.notify(err, vim.log.levels.ERROR)
  return
end
devon.notify("Probing endpoints...", vim.log.levels.INFO, { key = "tool:probe" })
```

上述独立示例只依赖第 1 级子集。第 2 级客户端按需声明所用能力。下例展示路由摘要，并把日志放在单独的窗格中。关闭布局会释放视图，客户端结束使用时调用 `form:destroy()`。

```lua
local ui = require("devon")
local ok, reason = ui.require({
  api = 2,
  features = { "tree.columns", "tree.update_node", "layout.root", "layout.toggle_zoom",
               "preview.follow", "kv", "log.pause" },
})
if not ok then return nil, reason end

local routes = ui.tree.new({ columns = { { id = "latency", title = "Latency" } } })
routes:render({ { id = "A", label = "Route A", columns = { latency = "42ms" } } })
local log = ui.log.new({ client = "routes" })
local form = ui.layout.new({
  client = "routes",
  mode = "float",
  root = {
    direction = "horizontal",
    children = {
      { name = "routes", widget = routes },
      { direction = "vertical", children = {
        { name = "detail" }, { name = "log", widget = log },
      } },
    },
  },
})
if not form:open() then
  form:destroy()
  return
end
local preview = ui.preview.follow(routes:selection_source(), form:pane("detail"), function(_, ctx)
  return { doc = ui.kv.format({ { label = ctx.item.label, value = ctx.item.columns.latency } }) }
end)
routes:update_node("A", { columns = { latency = "51ms" } })
log:pause()
log:append("Route A updated\n")
local counts = log:resume()
form:toggle_zoom("detail")
form:toggle_zoom()
return form, preview, counts
```

仅有两个客户端各一项任务时，下列两种状态栏写法都显示 `Build 50% (+1)`。普通表达式直接返回原文。拼接格式串时在裁剪后转义一次，状态变化时重建格式串。状态栏由宿主管理。请将本例与上面的探测示例分开运行。

```lua
local ui = require("devon")
ui.notify("Queued", nil, { key = "beta:build" })
ui.notify("Build 50%", nil, { key = "alpha:build", status = "running", percent = 50 })
local expression = "%{v:lua.require'devon'.status()}"
local format = "%f%=" .. ui.status({ escape_statusline = true })
```

保存会话前，宿主在主循环调用 `close_all`。指定客户端时关闭该客户端已注册的实例，含借用视图。借入文件和出借缓冲仍归调用方所有。省略筛选条件时仅关闭自有临时实例。下例在清理失败时停止保存。Devon 不安装会话钩子，不修改会话选项。

```lua
local ui = require("devon")
local ok, err = pcall(ui.close_all, { client = "alpha" })
if not ok then error(err, 0) end
vim.cmd("mksession Session.vim")
```

重启后以从未打开 `alpha` 时保存的会话为对照，核对用户文件和剩余布局，不能遗留 `alpha` 的临时缓冲名或多余分屏。保留 `beta` 的名称不能证明其应用状态已恢复。[Vimdoc 与配方](../doc/devon.txt)

<a name="future-acceptance"></a>

### 第 2 级验收与后续集成

按 [004 场景](../specs/004-v02-preview-telemetry/quickstart.md#cases)验收[第 2 级 API](ROADMAP.zh-CN.md#v020-exit-criteria)。[原样保留的第 1 级客户端](../tests/fixture_level1_console.lua)和[第 2 级客户端](../tests/fixture_level2_console.lua)都须分别运行独立、宿主先配置、客户端先加载三种顺序。模拟集成与真实宿主及外部客户端测试分别记录。

| 第 2 级接口 | 场景与预期结果 |
| --- | --- |
| Layer 1 `preview.follow(source, target_pane, render_fn, opts?)` | 首次订阅及窗格重挂时主动读取选择。接受模型变更即作废旧请求，覆盖同 ID 内容更新和模型先于画面更新。画面成功提交后复核内容、请求令牌与挂载代次，无需再移动光标即可展示最新选择。A → B → A、重绘失败、删除重建、焦点重定向及旧响应迟到均不得交付过期内容。 |
| 预览滚动 | 对 `DevonDoc`、`lines` 或借入文件的渲染做防抖。从来源窗格按 `<C-d>/<C-u>` 远程滚动，不抢焦点，不修改文件文本、`modifiable` 或 `filetype`。 |
| `confirm.preview` | 组合预览与 `handle:mark_stale(reason?)`、`handle:update({ preview = spec, enabled = true }, token)`、`on_regenerate(handle, token)`。先启动刷新 A，再启动 B。刷新期间始终禁用确认，即使 A 迟到成功。仅在 B 成功且可选的 `arm_delay_ms` 已满后才可启用。预选取消，执行时仍由后端复核。 |
| 批准身份 | 在预演 A 时改选 B。只能把 `handle:approved()` 返回的 A 的独立副本交给后端。文件版本过旧、授权失效或能力缺失时不得执行。 |
| `tree` | 用 `on_expand(id, done)` 展开两个节点，分别跟踪代次。折叠其中一个，再删除重建。迟到响应不得重开折叠节点、填入重建节点或干扰另一节点。两种缩放事件和六档布局下，`tree:update_node(id, patch)` 均按 ID 保留选择并保持视口。`depth * indent` 超过可用宽度 40% 时，缩进收窄至一格并隐藏引导线。自适应右对齐 `columns` 仍用可搜索、可复制的真实文本。 |
| 缩放与嵌套 | `layout:toggle_zoom(name?)` 复用 `single`，无默认键。缩放期间调整窗口尺寸，并将嵌套三窗格 `root` 切到竖屏。还原时重新测量所属页，空间允许则恢复原方向，并恢复焦点、选中 ID 和各窗口视口。 |
| `log` | 在 `:pause()` 期间逐项触发上限，显示行数、排队字节和未换行片段始终有界。`:resume()` 报告未读与截断。日志仅剥离转义序列，可变文档另用 `render`。 |
| `ui.kv.format(items, opts?) -> DevonDoc` | Layer 0 `text` 中的格式化器保持纯函数。改变 `width`、`indent`、宽字与组合字，覆盖两种 `ambiwidth`。窄屏下保持 UTF-8 边界，`[stale]`、`[unknown]` 和 `[est]` 徽标有颜色且文字可读。 |

**第 2 级的 Neovim `0.12+` 原生进度**

- 仅在宿主显式启用后，从 `progress_sink` 单向投递至 `kind = "progress"` 的 `nvim_echo`。定义 `source` 和 `status` 的展示缺省值。对照省略字段与显式传入约定默认值的结果，覆盖 `done = true`，不改写第 1 级快照。
- 区分未知进度与 `0`。进度达到 100% 的运行中任务仍然有效。原生取消请求不能结束任务，须由所有者报告 `cancel` 等终态。同一任务持续更新复用原生消息 ID，复用键启动新任务时换新 ID。
- 分别验证未启用适配器、展示失败和返回无效 ID。两个读取接口均保留既有顺序和过期行为。默认状态栏对同一进度更新至多展示一次，每条终态 `WARN+` 仅向通知接收方投递一次。

**候选池与评审工作台**

每项均须具名消费方提交议题并承诺接入。每个晋升的 [v0.2.0 候选项](ROADMAP.zh-CN.md#v020-deliverables)均须通过离线无头与 PTY 检查。

- 切换窗格 `tabs` 并重绑窗口，左侧装饰栏槽位和动作跟随窗格身份。验证 `toggle_mark`、`marked_ids` 和 `ids_in_range` 与原生多光标共存。排序过滤后，标记与实时可视选择动作（`ctx.ids`）仍按业务 ID 操作，并跳过 `sticky_header` 表头与 `section = true` 的可折叠分区标题。
- 改变显示字宽并截断单元格，`ctx.col_id` 须定位实际展示的列，`match?: integer[]` 经 `DevonMatch` 仅高亮目标 UTF-8 区间。控制台局部 `select` 跳过禁用项，调用一次 `done(item, idx)` 或 `done(nil, nil)`，恢复适用的焦点，不改变 `vim.ui.select` 或全局映射。
- [评审与审批工作台](ROADMAP.zh-CN.md#candidate-profile-exit-criteria)在 `DiffUpdated` 后复核归属，丢弃过期请求，再调用 `layout:set_root(box)`。在两个共享 `role = "code"` 缓冲的差异窗口中验证 `decor` 的 extmark 锚点、`m'` 导航、布局切换和卸载。保留挂载状态、文本、撤销历史、`diff`、`scrollbind`、折叠、诊断、映射和 `winhighlight`。
- 在浮窗与嵌入窗格中验证 `composer` 和原生撤销。切换窗格与 `VimLeavePre` 时，`on_persist(text)` 同步保存草稿，不调用 `done`。区分 `{ status = "submitted", text = "" }`、`{ status = "cancelled" }` 和 `{ status = "closed" }`。清理客户端后保存会话并重启 Neovim。用户文件重新打开，草稿仍可用且未提交，临时窗格不会变成文件。

**[v1.0.0 验收](ROADMAP.zh-CN.md#v100-exit-criteria)**

- 按届时支持矩阵在下一 API 等级原样运行 `v0.1.0` 和 `v0.2.0` 客户端样例。验证 Lua 与 LuaCATS 兼容、能力查询、至少一个完整 API 等级的废弃预告期、公共模块不超过 20 个、21 个规范高亮令牌且总数不超过 24 个。
- 针对 500 行无变更、单元格修改、仅高亮更新、重排和有界日志流，发布可复现的 Linux 基线与 macOS 校准结果。真实 SSH 上下行字节与本地 PTY 输出分开记录，附 Neovim 精确版本、系统、运行环境、终端设置和命令。
- 至少实测两个独立的真实外部客户端，含 `hoopa-ring.nvim`。每个客户端分别独立运行和接入真实锁定版 `azalea.nvim`，按模式记录修订、加载顺序、配色、补全与状态栏结果。

<a name="naming"></a>

## 12. 命名与视觉寓意

- **仓库与模块名：** `poryatlas/devon.nvim` · `require("devon")`
- **命名寓意：** 取自宝可梦丰缘地区卡那兹市的精密仪器制造商 **Devon Corporation（得文公司 / 得文制造）**——宝可梦领航员、得文观测镜与得文零件的缔造者。5 字母小写 ASCII 简短干练，对外阅读像经典工程库，与 `poryatlas/azalea.nvim`（城都桧皮镇）形成统一的地区地标彩蛋。
- **图标** · 得文公司总部的窗格呼应 Devon 的界面窗格。屋顶上有一枚齿轮，后方露出铁哑铃的红眼。
- **图标来源** · [assets/icon.png](../assets/icon.png) 由 Pory Atlas 的 [SVG 详稿](https://github.com/poryatlas/poryatlas/blob/faef3e520bc75c57fa13937e981eac817a015389/assets/icons/detail/devon.svg)直接导出为 1024 × 1024 的 PNG，未改绘。两份 README 均在文末的美术署名处以 48 × 48 px 显示圆章，屋顶与红眼仍清晰可辨。[旧图标](https://github.com/poryatlas/devon.nvim/blob/4cf867648d1e94c5e165c9962f5eead3babe3e5f/assets/icon.png)也使用此路径。
- **横幅** · [横幅](../assets/banner.webp)中，铁哑铃悬浮在屋顶上方，红眼与街边的旗帜相呼应。WebP 文件由 [Pory Atlas 的 PNG 原图](https://github.com/poryatlas/poryatlas/blob/fd65c8c0832ef86fd9b7f7397616969817ee696d/assets/banners/devon.png)压缩而成，保留了完整的 2172 × 724 画面。两份 README 均按页面宽度展示横幅。导出时使用 sharp 0.34.5，参数为 `quality: 85`、`effort: 6` 和 `smartSubsample: true`。
- **素材说明** · 据[素材记录](https://github.com/poryatlas/poryatlas/blob/fd65c8c0832ef86fd9b7f7397616969817ee696d/docs/ARTWORK.zh-CN.md#素材记录)，Pory Atlas 使用图像生成工具辅助绘制场景底图，用 SVG 轮廓制作字标和印记。横幅和图标均为宝可梦同人作品，未单列复用许可。[MIT 许可证](../LICENSE)适用于代码，不涵盖第三方角色或设计。注明出处不代表已获原作权利人授权。
