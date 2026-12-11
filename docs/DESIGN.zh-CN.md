[English](DESIGN.md) · **简体中文** · [返回 README](../README.zh-CN.md) · [产品需求](PRD.zh-CN.md) · [路线图](ROADMAP.zh-CN.md)

<a name="design"></a>

# Devon.nvim 架构设计与公共接口契约

本文档定义 `poryatlas/devon.nvim`（`require("devon")`）的架构模型、工程模式、禁止反模式、目标仓库目录布局（`v1.0.0` 公共模块上限 **<= 20 个**）、LuaCATS 公共类型契约、视觉/主题/图标/多分辨率适配规范、Layer 0–3 模块接口，以及宿主与独立客户端集成约定。

<a name="motivation"></a>

## 1. 建设动机与设计驱动

编辑器宿主（`poryatlas/azalea.nvim`）与独立 Neovim 前端工具客户端（如 `poryatlas/Hoopa` 的 `hoopa-ring.nvim`），共同需要一个专为真实 SSH 终端与克制缓冲隔离打造的小而稳、带版本契约的原生 Lua UI 内核：

1. **上游维护停滞与缺少版本化公共契约：** 低频维护的传统包装库（如 [`MunifTanjim/nui.nvim`](https://github.com/MunifTanjim/nui.nvim) 的树行号回归 [`#421`](https://github.com/MunifTanjim/nui.nvim/issues/421) / 修复 [`#422`](https://github.com/MunifTanjim/nui.nvim/pull/422) 长期未合入）会锁死下游版本；而面向终端用户的 QoL 套件（如 `snacks.nvim`）不提供通用稳定 ID 表格/树原语，也不向第三方插件依赖承诺版本化的 `api_level` 稳定契约。
2. **真实终端正确性、视觉质感与多分辨率适配：** 朴素宽度计算会导致 CJK、`ambiwidth=double` 符号、制表符与 emoji 错位；整缓冲 `nvim_buf_set_lines` 替换会偏移或清除无关标记；`on_lines` 文本锁内同步调用 `on_change` 触发 `E565`（参见 [`nui.nvim` `input/init.lua`](https://github.com/MunifTanjim/nui.nvim/blob/f535005e6ad1016383f24e39559833759453564e/lua/nui/input/init.lua#L82-L93) 与 Neovim [textlock 文档](https://github.com/neovim/neovim/blob/v0.11.0/runtime/doc/api.txt#L367-L377)）；同步 `<CR>` 提交在真实 PTY 下丢失同批括号粘贴；无上限比例在 4K 超宽屏上过度拉伸，而僵硬断点又会压扁窄高 tmux 窗格。
3. **体量克制的宿主无关单例：** Devon 定位为进程级插件依赖（不可内联多份拷贝），以清晰的 Layer 0–3 底座、统一的 `DevonStyle` 外观定制和明确的停止线，随 Neovim `0.12+` 核心演进保持轻巧、沉静与高速。

<a name="engineering-patterns"></a>

## 2. 采纳的 8 条工程模式

综合社区久经考验的原生 Neovim UI 实现（包括去 `nui.nvim` 先例 [`esmuellert/codediff.nvim` PR #260](https://github.com/esmuellert/codediff.nvim/pull/260) 以及 `lazy.nvim`、`mason.nvim`、`snacks.nvim`、`trouble.nvim` v3、`diffview.nvim`、`neogit`、`grug-far.nvim`、`kubectl.nvim`、`overseer.nvim`、`mini.nvim`、`nvim-dap-ui` 与 `neotest`），Devon.nvim 以 MIT 洁净室方式固化 **8 条工程模式**：

| 编号 | 工程模式 | 开源参考 | 对 `devon.nvim` 的要求 |
| --- | --- | --- | --- |
| **P1** | **共享文档编译为真实文本行 + 最小增量补丁** | [`lazy.nvim` `view/text.lua`](https://github.com/folke/lazy.nvim/blob/306a05526ada86a7b30af95c5cc81ffba93fef97/lua/lazy/view/text.lua#L63-L113) · [`mason.nvim` `ui/display.lua`](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason-core/ui/display.lua#L29-L43) · [`overseer.nvim` `render.lua`](https://github.com/stevearc/overseer.nvim/blob/a93d9f6d6defdac4bcd6d2c8ba988650e42e0a0e/lua/overseer/render.lua#L5-L48) | 先规范化控制字节/制表符并在运行态 `ambiwidth` 下测量图标槽位，再经 `strdisplaywidth()` 编译为强类型 `DevonDoc` 与 UTF-8 字节区间 `[start_byte, end_byte)`，通过 Layer 0 `render.apply` 最小补丁写入（无变更 0 写入；局部/变更段写入与 `nvim_buf_set_text` 保护无关标记与折叠）。虚拟文本仅作装饰。 |
| **P2** | **逻辑身份独立于屏幕行号** | [`mason.nvim` 光标恢复](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason-core/ui/display.lua#L294-L319) · [`codediff.nvim` `ui/lib/tree.lua`](https://github.com/esmuellert/codediff.nvim/blob/d72a1ece94826ca3e46744b5d76b44306038ff7c/lua/codediff/ui/lib/tree.lua#L189-L269) · [`trouble.nvim` v3](https://github.com/folke/trouble.nvim) · [反例：`nui.nvim#421`](https://github.com/MunifTanjim/nui.nvim/issues/421) | 表格与树以唯一稳定 `id` 持久化选中与展开态；变更缓冲前先校验 ID 并原子构建下一代 `id -> row` 与 `row -> id` 索引，在每个关联窗口内经 `winsaveview()` 恢复选中项与视口偏移。 |
| **P3** | **三元所有权分离与 `DevonWidget` 挂载协议** | [`snacks.nvim` `win.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/win.lua#L541-L581) · [`trouble.nvim` `preview.lua`](https://github.com/folke/trouble.nvim/blob/main/lua/trouble/view/preview.lua) · [`diffview.nvim`](https://github.com/sindrets/diffview.nvim) | 严格区分（1）自有 scratch 缓冲（展示 vs 打开态可编辑的 `prompt`/`composer`）、（2）调用方出借的独占展示缓冲与（3）借入 `role = "code"` 缓冲（绝不改写文本、`modifiable`、`filetype`、`undolevels`、`winfixbuf`、基线 UI `win_opts` 或焦点 `winhighlight`）。通过强类型 `DevonWidget` + `DevonAttachmentContext` 挂载控件。 |
| **P4** | **请求令牌、取消链与 fast-event 安全** | [`grug-far.nvim` `tasks.lua`](https://github.com/MagicDuck/grug-far.nvim/blob/91b7e58b6ffc6ddad5acb7a7c1df21257724449e/lua/grug-far/tasks.lua#L84-L123) | 句柄构造函数在主循环同步执行；异步任务启动时捕获单调请求令牌（`guard:next()`）并在应用结果时校验 `guard:is_current(token)`。fast-event 投递经 `vim.schedule` 排队，高频刷新按事件循环 tick 合并。 |
| **P5** | **多维有界流式日志与按窗口阅读位置保护** | [`grug-far.nvim` 更新队列](https://github.com/MagicDuck/grug-far.nvim/blob/91b7e58b6ffc6ddad5acb7a7c1df21257724449e/lua/grug-far/actions/search.lua#L133-L158) · [`kubectl.nvim` 日志会话](https://github.com/ramilito/kubectl.nvim/blob/e60cadd8845cced40b9feb1f996faf576a5f6ea8/lua/kubectl/views/logs/session.lua#L139-L185) | 自有日志首次写入前设局部 `undolevels = -1`；同时限制显示 `max_lines`、待刷字节数与未换行半行长度；剥离 ANSI/`\r`；顶部裁剪按窗口同步修正读者光标与 `topline`；仅开启跟随且位于末尾时自动滚底。 |
| **P6** | **钳制多分辨率方向切换、保 `winid` 与模态焦点栈** | [`snacks.nvim` `layout.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/layout.lua#L112-L164) · [`diffview.nvim`](https://github.com/sindrets/diffview.nvim) | 用 `min`/`max` 钳制跨分辨率尺寸；按实际容纳能力 + 迟滞防抖驱动 `horizontal -> vertical -> single` 方向链；同时监听 `VimResized` 与 `WinResized`；缩放与隐藏尽量保 `winid`；仅在 Devon 主动关闭唯一标签页最后一窗时避免 `E444`；嵌套模态框按 `(tabpage, winid)` 逐层还原焦点。 |
| **P7** | **防粘贴竞态、防文本锁的提示框提交路径** | [`snacks.nvim` `input.lua`](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/input.lua#L122-L135) · [反例：`nui.nvim` `input`](https://github.com/MunifTanjim/nui.nvim/blob/f535005e6ad1016383f24e39559833759453564e/lua/nui/input/init.lua#L82-L93) | 在文本锁外合并派发 `TextChangedI`/`TextChanged`/`TextChangedP`；将 `<CR>` 视为提交请求，保持缓冲/焦点/插入态直至待处理终端输入（含同批括号粘贴）应用完毕，再读取实时行、合并换行且不 trim 空白、作废待发 `on_change`、关闭、恢复有效焦点并单次回调 `done`。显式映射 `i_<C-c>`。 |
| **P8** | **单一装饰栏归属（L0–L5 降级梯）+ 解耦动作分发 + `g?` 速查** | [`snacks.nvim` 页脚生成](https://github.com/folke/snacks.nvim/blob/882c996cf28183f4d63640de0b4c02ec886d01f2/lua/snacks/win.lua#L843-L861) · [`mason.nvim` 头部组件](https://github.com/mason-org/mason.nvim/blob/2a6940af80375532e5e9e7c1f2fc6319a1b7a69d/lua/mason/ui/components/header.lua#L23-L31) | 所有 `winbar`/浮窗 `title`/`footer` 统一由 Layer 1 `chrome` 输出（`chrome.fit` L0–L5 降级梯 + 适配救援；绝不占缓冲首行；零每帧 Lua 回调）。动作（默认 `nowait = false`）经 Layer 0 `DevonSelectionSource` 解析，共享缓冲按活跃窗口分发，`detach()` 仅还原 Devon 仍持有的映射与 `winbar`，并由 `g?` 呼出速查。 |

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

下图为本分支已实现的 `v0.1.0` Base UI（`api_level = 1`）。

```mermaid
flowchart TB
  subgraph L3["Layer 3 · 宿主配置、反馈、能力协商与实验测试辅助"]
    SETUP["setup(opts?) · api_level · features · has() · require() · close_all(opts?) · :checkhealth devon"]
    FEEDBACK["notify() / status() / status_items() / progress_sink · testing（实验）"]
  end

  subgraph L2["Layer 2 · 交互控件层"]
    DATA["数据视图：table · tree（共享行引擎）· log"]
    INPUT["交互控件：prompt · confirm（默认选中取消）"]
  end

  subgraph L1["Layer 1 · 窗口、多分辨率布局、装饰栏与动作层"]
    WIN["win（核心 + popup/split 门面）· layout（DevonSize / 方向链 / DevonPane）"]
    CHROME["chrome（L0–L5 winbar/footer + 焦点提示）· actions（映射 + g? 帮助）"]
  end

  subgraph L0["Layer 0 · 渲染、主题、所有权与生命周期内核"]
    THEME["theme · 21 个 Devon* 令牌（上限 24）、3 种高亮形式、ascii/unicode/nerd 预设、ColorScheme"]
    STYLE["style · DevonStyle、DevonSize 钳制、只读 winborder 链、role='code'、zindex<100"]
    TEXT["text · 纯编译 / fit · render · DevonDoc 增量补丁 + DevonSelectionSource"]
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

`v0.1.0` Base UI 实现有 **18 个核心模块**，另有仅提供类型的 `types.lua` 与实验性 `testing.lua`。`v0.2.0` 计划新增 `preview.lua`，届时核心模块为 19 个，仍在 **`v1.0.0` <= 20 个公共模块**上限内。兼容入口 `devon.popup`、`devon.split` 与 `devon.help.attach` 由 `init.lua` 暴露。

```text
devon.nvim/
├── lua/devon/
│   ├── init.lua          # L3：setup / api_level / features / has / require / close_all / 惰性门面导出
│   ├── health.lua        # L3：:checkhealth devon（版本、隔离、cterm、ambiwidth 与宿主配置诊断）
│   ├── status.lua        # L3：MRU 进度存储、宿主 progress_sink 钩子、纯读取接口、User DevonStatus
│   ├── testing.lua       # L3（实验态）：无头快照、grid()、extmark 断言与 fast-event 夹具
│   ├── types.lua         # 完整 LuaCATS ---@class 公共类型定义
│   ├── theme.lua         # L0：21 个 Devon* 令牌（上限 24）、3 种高亮形式、ascii/unicode/nerd 预设、惰性 ColorScheme
│   ├── style.lua         # L0：DevonStyle、DevonSize 钳制、只读 winborder 链、role="code"、zindex<100
│   ├── text.lua          # L0：纯规范化、strdisplaywidth/ambiwidth、text.compile、text.fit
│   ├── render.lua        # L0：DevonDoc 构建、增量行/区间补丁器、自适应列分配器、DevonSelectionSource
│   ├── buf.lua           # L0：三元缓冲所有权卫生、命名空间隔离与 yank()
│   ├── guard.lua         # L0：请求令牌、取消令牌、tick 合并与 in_fast_event 调度
│   ├── win.lua           # L1：统一窗口引擎（支撑 devon.popup 与 devon.split；保 winid、winfixbuf、焦点栈）
│   ├── layout.lua        # L1：响应式 float/split 布局、方向链+迟滞防抖、WinResized/VimResized、DevonPane
│   ├── chrome.lua        # L1：单一 winbar/footer/title 组合器（L0–L5 降级梯、适配救援、焦点提示、%l/%L）
│   ├── actions.lua       # L1：解耦动作注册表、活跃窗口分发、按归属安全还原、g? 速查（devon.help）
│   ├── table.lua         # L2：基于共享行列引擎的多语言稳定 ID 表格门面
│   ├── tree.lua          # L2：基于共享行引擎的稳定 ID 折叠树
│   ├── log.lua           # L2：多维有界流式日志（行数+字节+半行上限、ANSI 剥离）
│   ├── prompt.lua        # L2：防粘贴竞态与文本锁的实时过滤框（浮窗 + 嵌入式窗格）
│   └── confirm.lua       # L2：默认取消确认，支持 cancel_on 与 bind
├── doc/devon.txt         # Neovim :help 文档（含 have_nerd_font 接线、文件图标片段、blend() 与 :tabnew 配方）
└── tests/run.sh          # 离线可复现无头测试入口（含 6 档多分辨率矩阵）
```

需求拉动候选模块（`tabs.lua`、`select.lua`、`composer.lua`、`decor.lua`）仅在具名消费方承诺接入时引入；若多个候选能力同时晋升，轻量相关能力可合并进既有层级（`chrome`、`buf` 或共享控件引擎），确保 `v1.0.0` 公共接口严格保持在 **<= 20 个模块**以内。

<a name="types"></a>

## 6. 公共 LuaCATS 类型契约

以下示例统一约定 `local ui = require("devon")`。源码注解也包含表格、树与日志的选项和方法。标注了未来里程碑或候选池的字段在 `v0.1.0` 中仅作类型声明。`DevonSpan` 的行号从 0 开始，字节偏移**从 0 开始且不含结束位置**。候选动作区间（`ids_in_range(l1, l2)`）采用与 Vim `line()` 一致的 **1-based 闭区间**行号。[LuaCATS 源码](../lua/devon/types.lua)

```lua
---@alias DevonHl string | string[]
---@alias DevonFragment string | { [1]: string, [2]?: DevonHl, id?: string, action?: string }
---@alias DevonTitle string | DevonFragment[]
---@alias DevonPos "left" | "center" | "right"
---@alias DevonSize number | "auto" | { ratio?: number, cells?: integer, min?: integer, max?: integer }
---@alias DevonHlSpec string | vim.api.keyset.highlight -- 字符串表示链接目标
---@alias DevonHighlights table<string, DevonHlSpec> | fun(ctx: DevonThemeCtx): table<string, DevonHlSpec>
---@alias DevonIconsSpec "ascii" | "unicode" | "nerd" | (table<string, string> & { preset?: "ascii" | "unicode" | "nerd" })
---@alias DevonCellSpec string | { text: string, hl?: DevonHl, align?: "left" | "right", match?: integer[] } -- match 属于 v0.2.0 候选池
---@alias DevonStateKind "ready" | "loading" | "empty" | "error"
---@alias DevonAttachmentMode "owned_display" | "owned_editable" | "lent_display" | "borrowed_readonly"
---@alias DevonPaneRef { layout: DevonLayout, pane: string }
---@alias DevonAnchor integer | DevonPaneRef
---@alias DevonProgressSink fun(item: DevonStatusItem)

---@class DevonSetupOpts
---@field border? string | table
---@field help_key? string | false
---@field zindex_base? integer
---@field icons? DevonIconsSpec
---@field highlights? DevonHighlights
---@field notify_sink? fun(text: string, level?: integer, opts?: table)
---@field progress_sink? DevonProgressSink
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

---@class DevonAttachmentContext
---@field pane string
---@field bufnr integer
---@field winid? integer          -- 窗格隐藏时为 nil
---@field generation integer
---@field attachment? DevonAttachmentMode
---@field role? string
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
---@field update fun(self: DevonConfirmHandle, patch: DevonConfirmUpdatePatch)
---@field mark_stale? fun(self: DevonConfirmHandle, reason?: string) -- 延至 v0.2.0

---@class DevonPromptUpdatePatch
---@field title? DevonTitle
---@field prompt? string

---@class DevonConfirmUpdatePatch
---@field title? DevonTitle
---@field message? string | DevonFragment[]
---@field confirm_label? string
---@field cancel_label? string

---@class DevonCursorCtx
---@field winid integer
---@field bufnr integer
---@field item? any

---@class DevonColumnSpec
---@field id string
---@field title string
---@field width? integer          -- 固定显示格宽；省略时自动计算并受 max_width 约束
---@field max_width? integer      -- 自动列宽上限
---@field min_width? integer      -- 默认 min(4, 标题宽度)；右对齐数值列常取 5–7
---@field priority? integer       -- 数值越高在窄屏下越晚隐藏；首列隐式必留
---@field flex? number            -- 剩余宽度分配权重；默认 0（主标签列为 1）
---@field align? "left" | "right" -- 默认 "left"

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
---@field has_children? boolean   -- v0.2.0 配合 on_expand 懒加载子节点
---@field expanded? boolean       -- 仅首次出现时的初始展开态（默认 false）
---@field columns? table<string, DevonCellSpec> -- 可选右对齐附加列（v0.2.0 已承诺）
---@field hl? DevonHl
---@field data? any               -- 调用方透传载荷，经 ctx.item / widget:get(id) 暴露

---@class DevonTreeNodePatch -- v0.2.0 已承诺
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
---@field key string
---@field mode? string | string[] -- 默认 "n"；批量动作可声明 "x"
---@field desc string
---@field fn fun(ctx: DevonActionCtx)
---@field nowait? boolean         -- 默认 false（避免遮蔽 gg / g? 等多键映射）
---@field visible? boolean        -- 是否在紧凑 chrome footer/winbar 中展示，默认 true

---@class DevonActionsHandle
---@field detach fun(self: DevonActionsHandle)
---@field open_help fun(self: DevonActionsHandle): DevonWin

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
---@field filetype? string        -- 可选 filetype 覆写（始终设置 b:devon_role / b:devon_client）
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
---@field widget? DevonWidget     -- 可选自动挂载到本窗格的控件
---@field actions? DevonActionSpec[]

---@class DevonLayout
---@field open fun(self: DevonLayout): boolean
---@field close fun(self: DevonLayout)
---@field destroy fun(self: DevonLayout)
---@field is_open fun(self: DevonLayout): boolean
---@field pane fun(self: DevonLayout, name: string): DevonPane | nil
---@field winid fun(self: DevonLayout, name: string): integer | nil
---@field focus fun(self: DevonLayout, name: string): boolean
---@field orientation fun(self: DevonLayout): "horizontal" | "vertical" | "single"
---@field switch_pane fun(self: DevonLayout, name: string)
---@field cycle_pane fun(self: DevonLayout, step?: integer)
---@field toggle_zoom fun(self: DevonLayout, name?: string) -- v0.2.0 已承诺
---@field on fun(self: DevonLayout, event: string, fn: fun(...)): fun()

---@class DevonLayoutSpec: DevonStyle
---@field mode "float" | "split"  -- 独立标签页采用文档中的 :tabnew + split 配方
---@field position? "left" | "right" | "above" | "below"
---@field client? string          -- 供 close_all({ client = ... }) 隔离的客户端命名空间
---@field panes? DevonPaneSpec[]  -- 双窗格（v0.1.0）/ 三窗格（v0.2.0）窗格列表
---@field root? table             -- 嵌套盒预留键（v0.1.0 传入时报错，待 v0.2.0 开放）
---@field orientation? "auto" | "horizontal" | "vertical" | "single" -- 默认 "auto"
---@field breakpoints? { horizontal?: { cols?: integer, lines?: integer }, vertical?: { cols?: integer, lines?: integer } }
---@field hysteresis? integer     -- 默认 4 格（防止拖动边框时反复重建）
---@field close_keys? string[]    -- 默认 { "q" }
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

---@class DevonPreviewSpec -- v0.2.0 已承诺
---@field lines? string[]
---@field doc? DevonDoc
---@field bufnr? integer          -- 借入只读展示；绝不修改 modifiable/filetype
---@field filetype? string        -- 仅作用于 Devon 自有 scratch 预览缓冲

---@class DevonConfirmOpts: DevonStyle
---@field title DevonTitle
---@field message? string | DevonFragment[]
---@field confirm_label? string
---@field cancel_label? string
---@field anchor? DevonAnchor
---@field owner? DevonPaneRef     -- anchor 兼容别名
---@field owner_win? integer      -- anchor 兼容别名
---@field cancel_on? DevonCancelToken
---@field bind? { widget: table, id: string, cancel_on_hidden?: boolean } -- 基于控件数据判断成员
---@field preview? DevonPreviewSpec -- v0.2.0
---@field arm_delay_ms? integer   -- v0.2.0
---@field on_regenerate? fun(handle: DevonConfirmHandle, token: integer) -- v0.2.0
---@field client? string

---@class DevonStatusItem
---@field key string
---@field text string
---@field level integer
---@field done boolean
---@field updated_at integer      -- 单调时间戳（ms）
---@field status? "running" | "success" | "failed" | "cancel" -- 与 Neovim 0.12 对齐
---@field percent? integer        -- 确定进度时为 0..100
---@field title? string
---@field source? string

---@class DevonKvItem -- v0.2.0 已承诺
---@field label string
---@field value string | DevonFragment[]
---@field badge? { text: string, hl?: DevonHl } -- 文本+颜色双编码徽标，如 { text = "[stale]", hl = "DevonStale" }

---@class DevonSelectItem -- v0.2.0 候选池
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
  - **区间高亮优先级：** 数组 `DevonHl` 严格按 **`行基础高亮 -> 单元格高亮 -> 语义覆盖`**（`DevonMatch` / `DevonMark`）解析，不依赖虚拟文本的 `hl_mode`。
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

  - 每个槽位按运行时 `strdisplaywidth()`（尊重 `setcellwidths()`）实测，同宽度分组自动对齐至组内最大宽度。`"unicode"` 排除带 emoji 展示属性的码位，且在 `ambiwidth=double` 下发生宽变的符号自动回退至 `"ascii"`（在 `:checkhealth` 报告）。`"nerd"` 严格显式开启（绝不自动探测，宿主可按 `vim.g.have_nerd_font and "nerd" or "ascii"` 接入），采用稳定的 Font Awesome BMP PUA 码位（`U+F000..U+F2FF`，不受 Nerd Font v2->v3 `nf-mdi` 迁移影响），在 `ambiwidth=double` 下保持按运行时 `strdisplaywidth()` 对齐，并在未配置 `setcellwidths()` 时于 `:checkhealth` 给出提示。文件类型/领域图标库（`mini.icons`、`nvim-web-devicons`）保留在零依赖内核之外，可通过 `format_node`、`cells` 或 `DevonTitle` 传入 `DevonFragment[]` 组合；`blend()` 保留在 `doc/devon.txt` 配方中。
- **`style`（`DevonStyle` 与钳制 `DevonSize`）：**
  - 边框严格按 **单实例 -> `setup()` -> 非空只读 `vim.o.winborder` -> `"rounded"`** 解析（结构浮窗始终 `"none"`）。按实际动态占格扣除 `cmdheight`（含 `0`）、`laststatus`、`showtabline` 及非对称边框边缘。
  - 默认钳制尺寸（`DevonSize`）：控制台浮窗 `{ ratio = 0.85, min = 60, max = 180 }` × `{ ratio = 0.85, min = 16, max = 60 }`；分屏侧栏 `{ ratio = 0.3, min = 30, max = 60 }`；`confirm` `"auto"` `[40, 80]`；`select` `"auto"` `[30, 72]`、最大 60% 高度；`prompt` `{ ratio = 0.5, min = 30, max = 80 }` × `1`；`help` `"auto"` 最大 `100`（宽屏多列网格）。
  - 内部 `zindex < 100`（`layout = 50 < prompt = 60 < composer = 65 < confirm/select = 70 < help = 80`，可配 `zindex_base`）。基线 UI `win_opts` 绝不施加于 `role = "code"` 或 `win_opts = "inherit"`。
- **`text`（纯函数）与 `render`（公共增量补丁器与自适应列分配器）：**
  - `text.compile(fragments) -> { text, spans }` 与 `text.fit(fragments, width, opts?) -> DevonFragment[]` **严格纯净无副作用**（不触发高亮或 augroup 初始化）。
  - `render.apply(bufnr, ns, doc, opts?)` 在触碰缓冲前校验 ID，独立推导文本、区间与 `id <-> row` 差异（无变更或仅高亮变更 0 次文本写入；变更段与 `nvim_buf_set_text` 保护无关标记与折叠），施加水平 `padding`（行首空格；右侧预留宽度、无尾随空格；绝无垂直空行），并实现 `DevonSelectionSource`。
  - **纯 O(列数) 自适应列分配**按四步处理。（1）当 `sum(min_width) + 分隔符 > 可用宽度` 时依次隐藏最低 `priority` 列，向 `chrome` 右侧槽位提供着 `DevonDim` 的 `+N cols`。（2）分配受 `width`/`max_width` 约束的自然宽度。（3）按 `flex` 分摊盈余宽度。（4）不足时压缩低 `priority` 列至 `min_width` 再以 `icons.truncate` 截断。
- **`buf` 与 `guard`：**
  - 固化三元缓冲挂载（`owned_display`/`owned_editable`、`lent_display`、`borrowed_readonly`），设置 `b:devon_role`/`b:devon_client`，同一缓冲至多一个文本渲染器、可并存多个命名空间隔离的纯装饰挂载，并独占 `yank(text, opts?)`（在 Layer 3 重导出）。
  - `guard` 提供 `guard.new()`（`:next`、`:is_current`、`:cancel`）、`guard.token()`（`DevonCancelToken`）、按 tick 合并（`batch(fn)`）及异步数据 `vim.in_fast_event()` 调度，保持构造函数同步。

<a name="layer-1-windows"></a>

## 8. Layer 1 — 窗口、多分辨率布局、装饰栏、动作与预览

- **`win` 内核（支撑 `devon.popup` / `devon.split` 门面）：** 单一内部窗口引擎，幂等提供 `open()`、`hide()`、`show()`、`update(cfg)`、`focus()`、`is_open()`、`bufnr()`、`winid()`、`set_chrome()` 与 `destroy()`。隐藏（浮窗 `hide = true`）与缩放（`nvim_win_set_config` / `nvim_win_set_width` / `nvim_win_set_height`）尽量保 `winid`。`winfixbuf` 切换在 `pcall` 内执行，恢复原设置、复检 `winid` 与实际 `bufnr`，仅在仍归 Devon 持有时重施 chrome。
- **`layout`（`ui.layout.new(spec) -> DevonLayout`）：**
  - 支持 `mode = "float" | "split"`（独立标签页采用 `:tabnew` + split 官方配方）及 `orientation = "auto" | "horizontal" | "vertical" | "single"`，带 `hysteresis`（默认 `4` 格）与 `layout:on("orientation", fn)`。`"auto"` 下依次判定：`horizontal`（窗格 `size.min` 宽 + 边框可容纳）-> `vertical`（窗格 `size.min` 高 + 装饰栏可容纳）-> `single`（仅聚焦窗格可见，其余 `winid = nil`，`left` 槽显示 `routes 1/2`，以 `switch_pane`/`cycle_pane` 切换）。内置双窗格默认阈值对应横排 `96` 列、单窗格回落 `60` 列与竖排最小 `20` 行。
  - 每个控制台持有一个可销毁监听器同时订阅 `VimResized` 与 `WinResized`（过滤、合并、按实际分配空间计算）。`toggle_zoom(name?)`（`v0.2.0` 已承诺）直接复用 `single` 模式且不硬编码默认键位。
  - 以预期窗口 ID + 重排代次区分内部拓扑切换与外部关闭；仅在 Devon 主动关闭唯一标签页最后一窗时创建空白替代**窗口**防 `E444`；嵌套模态框按 `(tabpage, winid)` 逐层还原焦点。
  - 暴露 `DevonPane` 用于挂载强类型 `DevonWidget`。布局先运行该挂载的 `on_dispose` 钩子，再把同一上下文传给 `detach(ctx)`。多个窗口乱序解除挂载时，控件可释放对应的视图。控件可以忽略这个可选上下文。
- **`chrome`（单一 `winbar` / `title` / `footer` 归属）：**
  - 有边框浮窗自动映射至原生 `title` + `title_pos` 与 `footer`，无边框浮窗与分屏自动路由至 `winbar`（`%` 转义为 `%%`，数组 `DevonHl` 收敛为末元素供 `%#Group#` 使用）。所有标题与页脚传给 Neovim 前均先经 `text.fit()` 裁剪。
  - 纯函数 `chrome.fit(slots, W)` 五级降级梯：**L0**（`left + center + right`）-> **L1**（省 `center`）-> **L2**（`right` 缩为 `g? help`）-> **L3**（截断标题 + 计数）-> **L4**（仅截断标题）-> **L5**（单行无边框浮窗省略 `winbar` 防 `E36`）。**适配救援：** 可见浮窗带边框放不下而无边框可容纳时降级 `border = "none"`。
  - 焦点提示（>= 2 个可见窗格布局）：按 tick 合并的 `WinEnter` 更新浮窗 Devon 持有的 `FloatBorder:DevonBorder[Active]` / `FloatTitle:DevonTitle[Active]`，分屏使用 `WinBar`/`WinBarNC` + `DevonTitleActive`；绝不触碰 `role = "code"` 的 `winhighlight`。
  - 位置指示（仅内容溢出窗口高度时展示）：`winbar` 使用原生 `%l/%L` 或 `%P`，浮窗 `footer` 经合并 `CursorMoved` 更新 `12/80`。
- **`actions`（`devon.help.attach` 门面）：** 绑定缓冲局部映射（默认 `nowait = false`，重复 `(mode, key)` 报错），经 Layer 0 `DevonSelectionSource` 解析 `DevonActionCtx`，共享缓冲按活跃窗口分发，区分继承/全局映射与被覆盖局部映射，`detach()` 仅还原 Devon 仍持有的映射与 `winbar`，以 `DevonKey` + `DevonMuted` + `DevonDim` `hint_sep` 渲染紧凑提示，并渲染 `g?` 多列速查浮窗。
- `v0.2.0` 计划提供可复用、防抖且带代次守卫的主从预览控制器 **`preview.follow(source, target_pane, render_fn, opts?)`**，支持 `DevonDoc`/`lines`、不修改选项的只读借入文件缓冲，以及远程 `<C-d>/<C-u>` 滚动。

<a name="layer-2-widgets"></a>

## 9. Layer 2 — 数据视图与交互控件

- **`ui.table.new(...)`** 与 **`ui.tree.new(...)`** 基于共享的 Layer 0 行引擎实现 `DevonWidget`。
  - 按 tick 合并更新（`:batch(fn)`），提供 `:mount(pane | winid)`、`:get(id)`、`:on("cursor", fn) -> unsubscribe`、`:set_state(state, msg?: string | DevonFragment[])` 与每窗口 `winsaveview()` 恢复。排序与过滤由调用方自行完成并向 `:render()` 传入有序数组。
  - `:get(id)` 同步反映已接受的数据。`selection_source()` 始终跟踪已渲染的屏幕行，光标事件携带活跃参与窗口的 `DevonCursorCtx`。同缓冲的视图按最窄可见参与窗口的可用宽度渲染。
  - **`v0.1.0` 核心：** `table`（`:render`、`:update_cell`、`:current_id`、`:select_by_id`、基于 `min_width`/`priority`/`flex` 的自适应列分配与 `+N cols` 指示）；`tree`（`:render`、`:toggle`、`:expand`、`:collapse`、`:current_id`、`:select_by_id`、`format_node(node, { depth, expanded, marked, width, icons })`）。
  - **`v0.2.0` 已承诺（`hoopa-ring.nvim`）：** `tree:update_node(id, patch)`、支持自适应列分配的右对齐真实文本 `columns`、树缩进自动收窄（`depth * indent > 40%` 时缩至 1 格并关缩进线）、按节点代次守卫的懒展开 `on_expand(id, done)`。
  - **`v0.2.0` 候选池：** 多选（`:toggle_mark`、`:marked_ids`、`:ids_in_range` + 实时 Visual `ctx.ids`）、`ctx.col_id` 开关矩阵、单元格 `match?: integer[]`（`DevonMatch`）、可折叠 `section = true` 区块头、`table` `sticky_header`。
- **`ui.log.new({ bufnr?, attachment?, max_lines?, max_queue_bytes?, max_partial_bytes?, follow?, flush_ms?, ... })`：**
  - **`v0.1.0`** 提供 `:append(chunks)`、`:clear()`、`:set_follow(bool)`、`:set_state`、`:mount`、`:bufnr` 与 `:destroy`。自有日志首次写入前设局部 `undolevels = -1`，限制显示行数、待刷字节与未换行半行长度，剥离 ANSI 并处理 `\r` 覆盖，顶部裁剪时按窗口修正光标与 `topline`，销毁后忽略迟到追加。
  - **`v0.2.0` 已承诺：** 带未读与截断指示的 `:pause()`、`:resume()`。（`log` 不内置终端缓冲模式，也不改写历史条目。）
- **`ui.kv.format(items, opts?) -> DevonDoc`**（`v0.2.0` 已承诺）：Layer 0 `text` 中的纯格式化器，重导出为 `devon.kv.format`。
- **`ui.prompt(opts, done) -> DevonHandle`** 接受 `DevonStyle`，在浮窗或嵌入式布局窗格（`opts.pane`）中使用 `filetype = "devon_prompt"`。在文本锁（`E565`）外合并派发 `on_change`。`<CR>` 提交请求等待待处理终端输入（含同批括号粘贴）应用后，再读取实时行并按 `join_newlines`（默认 `" "`，保留空白）拼接。随后作废待发 `on_change`、关闭、恢复适用的焦点并调用一次 `done(val | nil)`。支持补全菜单 `<CR>`、`i_<C-c>`、在 `on_change` 中取消和回调串联。`handle:update({ title?, prompt? })` 修改展示内容。
  - 嵌入式提示框接管可见的受管显示窗格，并暂停其控件、窗格动作与布局关闭键。隐藏、已关闭、`borrowed_readonly` 或 `role = "code"` 的窗格均不可接管。仅在成功恢复窗格后才提交已读取的值。恢复期间如果失去绑定或写入授权，则保留接替的绑定，提示框按取消处理。
- **`ui.confirm(opts, done) -> DevonConfirmHandle`** 接受 `DevonStyle`，要求提供标题，默认选中取消。仅在显式确认时调用 `done(true)`，其他退出均调用一次 `done(false)`。`cancel_on` 与 `bind` 独立生效。若 ID 不在 `:render()` 接受的数据集中，`bind` 会取消对话框。后代节点因折叠隐藏时，仅在 `cancel_on_hidden = true` 时取消。由外部过滤的表格可仅传入后端控制的 `cancel_on` 令牌，使对话框在过滤时保持打开，在后端删除时取消。执行时由后端进行权威复核。
  - `handle:update({ title?, message?, confirm_label?, cancel_label? })` 修改展示内容，措辞变化时重新选中取消。等级 1 的选项与更新均拒绝 `preview`、`on_regenerate`、`arm_delay_ms`、`enabled` 和 `reason`，即使字段值为 `false` 或 `0`。`has("confirm.preview") == false`。
  - `v0.2.0` 计划加入组合 `preview`（`<C-d>/<C-u>`）、可选 `handle:mark_stale(reason?)`、扩展的 `handle:update({ preview?, message?, enabled?, reason? })` 与带请求令牌的 `on_regenerate(handle, token)`，防止过期的刷新结果重新启用确认。
- 两个模态控件也提供 `.open(opts, done)`。它们的 `on(event, fn)` 参数由 `DevonPromptOn` 和 `DevonConfirmOn` 定义。确认框在选项变化时派发 `"select"`。未知事件会触发校验错误。返回的退订函数可重复调用，也可在派发期间调用。
  - 在确定结果、锁定缓冲、清理并恢复适用的焦点后，先派发结果事件，再派发 `"close"`。每个事件按注册顺序同步调用监听器，随后立即调用一次 `done(...)`。嵌入式提示框在释放时失去绑定，依次派发 `"cancel"`、带 `nil` 的 `"close"`，再调用 `done(nil)`。
  - 如终止事件监听器报错，后续监听器与 `done(...)` 仍会执行，随后原样抛出首个监听器错误。如所有监听器均成功，则原样传递 `done(...)` 的错误。
- **需求拉动候选（`select`、`composer`、`decor`）：** 仅在具名消费方承诺接入时落地（`select` 位于 `v0.2.0` 候选池；嵌入式 `composer` 与基于 extmark 的 `decor` + `m'` 导航位于评审/审批候选扩展包）。

<a name="layer-3-host-feedback"></a>

## 10. Layer 3 — 宿主接口、进度反馈、健康检查与测试辅助

- **`ui.api_level`** 单调累加（`0` 为底座验证，`1` 为 `v0.1.0`，`2` 计划用于 `v0.2.0`）。**`ui.has(feature)`** 与 **`ui.require({ api = n, features = { ... } }) -> boolean, string?`** 无副作用。所需能力齐备时，等级 0 与等级 1 的检查均会通过。稳定特性移除前须至少提前一整个 API 等级通告废弃。实验特性在 `api_level` 之外演进。
  - `ui.features.stable` 有 14 个键（`render`、`buf`、`guard`、`win`、`layout`、`chrome`、`actions`、`table`、`tree`、`log`、`prompt`、`confirm`、`status`、`health`）。`ui.features.experimental` 有 2 个（`testing`、`testing.grid`）。`confirm.preview`、`preview.follow` 与 `kv` 能力键预留给 `v0.2.0`。
- **`ui.setup(opts?)`** 将提供的 `DevonSetupOpts` 字段合并到共享默认配置。省略的键保留原值。传入 `highlights` 或 `icons` 会替换对应的配置。宿主默认值在打开或渲染时解析。独立客户端可通过 `DevonStyle` 按实例定制，无需调用 `setup()`。
- **`ui.notify(text, level?, opts?)`** 在无键时委托 `notify_sink` 或当前 `vim.notify`。有键时维护 MRU 进度表，带 0.12 对齐的 `status`/`percent`/`title`/`source`，终态停留 `clear_after_ms = 3000`，并转发 `WARN+` 终态。在主循环上，可选宿主钩子 `progress_sink(item)` 会收到当前有键发布的独立快照。条目到期时不调用这两个接收方。`User DevonStatus` 与节流后的 `on_status_change`（至多每 `100` ms 一次）反映变更与到期。内置 Neovim `0.12+` `nvim_echo({ kind = "progress" })` 适配器计划在 `v0.2.0` 提供。**`ui.status(opts?) -> string`** 与 **`ui.status_items() -> DevonStatusItem[]`** 均为纯读取接口。
- **`ui.yank(text, opts?)`**（重导出自 Layer 0 `buf`）、**`ui.close_all(opts?)`**（支持 `{ client = "..." }` 按客户端隔离）、**`:checkhealth devon`** 与 **`ui.testing`**（实验态：无头缓冲/extmark 快照、`testing.grid()` 网格快照、fast-event 夹具）。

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

[Vimdoc 与配方](../doc/devon.txt)

<a name="naming"></a>

## 12. 命名与视觉寓意

- **仓库与模块名：** `poryatlas/devon.nvim` · `require("devon")`
- **命名寓意：** 取自宝可梦丰缘地区卡那兹市的精密仪器制造商 **Devon Corporation（得文公司 / 得文制造）**——宝可梦领航员、得文观测镜与得文零件的缔造者。5 字母小写 ASCII 简短干练，对外阅读像经典工程库，与 `poryatlas/azalea.nvim`（城都桧皮镇）形成统一的地区地标彩蛋。
- **图标：** [assets/icon.png](../assets/icon.png) 描绘极简等距视角的得文公司总部，搭配祖母绿与海蓝色的分屏窗格、屋顶精密齿轮与观测镜圆顶，以及从屋顶探头的铁哑铃。
