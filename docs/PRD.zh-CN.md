[English](PRD.md) · **简体中文** · [返回 README](../README.zh-CN.md) · [架构设计](DESIGN.zh-CN.md) · [路线图](ROADMAP.zh-CN.md)

<a name="prd"></a>

# Devon.nvim 产品需求

<a name="product-scope"></a>

## 1. 产品范围与当前状态

`poryatlas/devon.nvim`（`require("devon")`）得名于宝可梦丰缘地区卡那兹市的得文公司（Devon Corporation），[图标描绘了得文公司总部与探头的铁哑铃](../assets/icon.png)。项目采用 [MIT 许可证](../LICENSE)，Copyright 2026 Pory Atlas。本分支在已验证的 `v0.0.x` 底座（`api_level = 0`）上实现了 `v0.1.0` Base UI（`api_level = 1`）。`v0.1.0` 发布标签仍待创建。

Devon.nvim 是**面向外部工具 Neovim 前端的、SSH 安全、零依赖、带版本契约的原生 Lua UI 内核**（首批具名消费方为编辑器宿主 `poryatlas/azalea.nvim` 与 `poryatlas/Hoopa` 的独立控制前端 `hoopa-ring.nvim`）：

1. **小而克制的高质感内核。** 提供共享多行文档渲染器、多分辨率自适应窗口与布局引擎、单一装饰栏与解耦动作分发、稳定 ID 表格与树、防粘贴竞态与防文本锁的过滤框、默认取消的确认弹窗，以及克制的借入代码缓冲支持——将 `v1.0.0` 公共模块体量严格控制在 **<= 20 个模块**以内。确认弹窗的组合预览计划在 `v0.2.0` 提供。
2. **作为版本化依赖的宿主无关复用。** 由于 Devon 采用进程级单例（唯一高亮注册表与唯一进度存储），定位为插件依赖而非内联拷贝代码。独立工具客户端直接 `require("devon")`，通过 `DevonStyle` 按实例定制外观，在宿主调用一次 `devon.setup()` 后自动继承全局主题链接、颜色、图标、边框与状态栏进度集成。

<a name="core-boundaries"></a>

## 2. 平台下限与核心边界

### REQ-CORE-01

最低运行环境要求为 **Neovim >= 0.11.0**，面向 `0.11.x` 与 `0.12.x` 发布线（CI 验证目标为 `0.11.0`、`0.12.0`、`0.12.6`）。遵循滚动支持两个次版本的策略：Neovim `0.13` 发布后，将下限提升至 `0.12` 并退役 `0.11` 兼容过渡层。

- 直接基于 Neovim `0.11+` 稳定 API（`vim.hl`、新版 `vim.validate`、`vim.str_utfindex` / `vim.str_byteindex`、数组 `hl_group` extmark、原生 `nvim_open_win`、`winfixbuf`、`WinResized`、只读 `'winborder'`），不维护 Neovim `0.10` 兼容层。
- 全部代码路径统一采用 `0.11.0` 合法写法：缓冲局部 `nvim_create_autocmd` 一律使用 `buffer` 字段（绝不使用 `buf`），且绝不将 `buffer` 与 `pattern` 混用。
- 在调用运行时 `strdisplaywidth()` 测量显示宽度前，显式规范化控制字节、CR/LF 与表格内制表符（遵循 `ambiwidth` 与 `setcellwidths()`；代码/日志场景有意保留制表符时按目标窗口实际起始列测量）。为 `icons.truncate`（默认 ASCII `>`）预留空间并安全处理 0/1 格预算，高亮严格落在最终文本行的 UTF-8 字节区间 `[start_byte, end_byte)`，未截断原始值保留供详情视图与 `yank()` 使用。

### REQ-CORE-02

Devon.nvim 必须严守洁净室、零依赖、体量上限与显式停止线边界：

| 边界项 | 约定 |
| --- | --- |
| 零运行时依赖 | 仅依赖 Neovim 内置 Lua 与 Vim API；不依赖任何第三方库（`nui.nvim`、`plenary.nvim`、图标包）或特定插件管理器。 |
| 零副作用加载与纯格式化器 | 不提供顶层 `plugin/` 目录。`require("devon")`、`devon.has()`、`devon.require()`、格式化器 `text.compile` 与 `text.fit` 以及状态读取接口均不修改全局选项、不注册高亮或自动命令、不启动定时器且无任何 I/O。 |
| 惰性高亮初始化 | 若宿主尚未调用 `setup()`，则在首次执行产生高亮的缓冲写入或窗口打开操作时惰性注册 `default = true` 的 `Devon*` 高亮组与唯一 `ColorScheme` augroup。迟到的 `setup({ highlights = ... })` 可替换 Devon 内置默认链接，同时保留用户或配色方案已定义的高亮。 |
| 洁净室 MIT 与体量预算 | 全部模块按 [MIT 许可证](../LICENSE) 洁净室实现，并将 `v1.0.0` 公共模块严格控制在 **<= 20 个**以内。[docs/DESIGN.zh-CN.md](DESIGN.zh-CN.md) 中引用的开源项目仅作行为参考。 |
| 显式非目标与停止线 | 不替代全局 `vim.ui.input`、`vim.ui.select`、`vim.notify` 或命令行/消息 UI；不构建通用选择器框架、通知弹窗 UI、终端管理器、`oil.nvim` 风格可编辑缓冲变更计划引擎、AI 对话框框架、CSS/Flexbox/响应式 DSL、响应式虚拟 DOM/信号存储、动画或旋转加载定时器、全屏遮罩窗/`winblend`、滚动条浮窗、每次重绘求值的 Lua 状态栏/状态列回调（`%{%v:lua...%}`）、子进程执行器、HTTP/RPC 客户端、鉴权层、配置合并引擎、自定义 diff 算法或业务领域状态持久化。 |

<a name="isolation"></a>

## 3. 全局 UI、终端与生命周期隔离

### REQ-ISO-01

Devon.nvim 严禁劫持全局编辑器选项、全局 UI 入口或用户键位空间：

- **全局 `'winborder'` 隔离（只读尊重）：** 绝不修改 `vim.o.winborder`。可见浮窗的默认边框按严格优先级解析：**单实例 `border` -> 宿主 `setup({ border })` -> 非空只读 `vim.o.winborder` -> `"rounded"`**，并为每一个浮窗显式传入 `border`（结构透明浮窗始终传入 `"none"`）。仅在极小屏幕触发适配救援（§6）时才将可见浮窗边框降级为 `"none"`。边框占格按实际占用边缘计算（含非对称自定义边框）。
- **全局交互、键位与鼠标隔离：** 不覆写 `vim.ui.input`、`vim.ui.select` 或 `vim.notify`；不修改 `vim.o.mouse` 或 `vim.o.clipboard`，自身永不隐式读写 `+`/`*` 寄存器；不绑定 `<leader>`；不遮蔽原生反向搜索 `?`（默认帮助键 `g?`，可通过 `setup()` 覆写，借入可编辑代码缓冲默认不自动绑定）；缓冲局部动作默认 `nowait = false`，避免单键动作遮蔽 `gg` 或 `g?` 等多键序列。
- **离线与定时器纪律：** 零网络 I/O、零子进程派生。全局常驻自动命令组仅限惰性创建的 `ColorScheme` augroup；实例级自动命令（`VimResized`、`WinResized`、`WinClosed`、`WinEnter`、`TabClosed`、`VimLeavePre`）按已挂载实例创建并随 `destroy()` 销毁。严禁后台轮询或动画定时器，仅允许显式事件驱动且随清理取消的一次性定时器。

### REQ-ISO-02

全部交互流程必须在纯键盘 SSH（`mouse = ""`）下完整可用，零空闲重绘且所有权边界清晰：

- 将所有可供搜索与复制的内容（标签、ID、徽标、右对齐附加列、摘要、日志）写入真实缓冲行，保证原生 `/`、`yy` 与 Visual 选择完整可用；严禁用虚拟文本覆盖空行承载主数据内容。
- 将**缓冲生命周期**、**文本写权限**与**窗口所有权**分离为三种显式挂载模式：
  1. **Devon 自有 scratch 缓冲：** Devon 管理生命周期、缓冲选项与唯一缓冲名（`devon://...#n`，支持自定义 `filetype` 及 `b:devon_role` / `b:devon_client`）。只读展示缓冲保持 `modifiable = false`；自有交互输入类 `prompt` 与 `composer` 缓冲打开期间保持 `modifiable = true`，关闭或销毁后锁定为 `modifiable = false`。
  2. **调用方出借的独占展示缓冲：** 调用方持有缓冲生命周期，显式授权单个 Devon 渲染器独占文本写入权。`destroy()` 时绝不删除该缓冲，也不意外清空既有撤销历史。
  3. **借入的代码或预览缓冲（`role = "code"`）：** 调用方或用户持有文本、撤销历史、`modifiable`、`filetype` 与编辑器选项（`diff`、`scrollbind`、`number`、`signcolumn`、`statuscolumn`）。Devon 绝不重写文本、不改动 `modifiable` 或 `filetype`、不对 `role = "code"` 窗格施加基线 UI 窗口选项、焦点提示 `winhighlight` 或 `winfixbuf = true`。允许多个按命名空间隔离的纯装饰挂载并存，拆卸时仅清理 Devon 仍持有的 extmark、自动命令、映射与 `winbar`。
- 提供 `yank(text, opts?)` 辅助显式复制未填充、未截断的原始值。默认写入无名寄存器 `"`，绕过 `'clipboard'` 重定向。仅在显式指定时写入 `+` 或 `*`，绝不读取剪贴板。

<a name="visual-appearance"></a>

## 4. 视觉美感、主题、颜色与图标

### REQ-VIS-01 — 富文本标题、装饰栏质感、焦点区分与留白

- **富文本标题与统一 `DevonStyle` 混入：** 在 `popup`、`split`、`layout`、窗格与模态控件上统一接受 `DevonStyle` 混入，支持富文本片段标题（`DevonTitle = string | DevonFragment[]`）、`title_pos`（`"left" | "center" | "right"`；模态框默认 `"center"`，面板默认 `"left"`）、`border`、水平留白 `padding`（浮窗默认左侧 1 格空格、右侧仅预留宽度绝不写尾随空格；分屏默认 `0`；绝不插入垂直空行）、`width`/`height`（`DevonSize`）、`icons`、单实例 `highlights` 令牌重映射与 `zindex_base`。
- **原生表面自动适配：** 有边框浮窗自动将 `DevonTitle` 映射为原生 `title` 片段与 `title_pos`、快捷键映射至 `footer`；无边框浮窗与分屏自动路由至 `winbar`，避免触发 Neovim 无边框设 `title` 报错。所有标题与页脚均先由 `text.fit()` 裁剪后再传给 Neovim。
- **活跃/非活跃焦点视觉区分：** 在多窗格布局（>= 2 个可见窗格）中，通过按 tick 合并的 `WinEnter` 更新区分聚焦窗格——浮窗仅改写 Devon 持有的 `FloatBorder:DevonBorder[Active]` 与 `FloatTitle:DevonTitle[Active]`，分屏使用原生 `WinBar`/`WinBarNC` 与 `DevonTitleActive`——绝不触碰 `role = "code"` 窗格的 `winhighlight`。
- **按键提示与位置指示：** 紧凑按键提示以 `{ key, "DevonKey" }` + `{ " " .. desc, "DevonMuted" }` 渲染，并以 `DevonDim` 色的 `icons.hint_sep` 连接。仅在内容高度超过窗口时展示滚动位置指示——`winbar` 使用零 Lua 开销的原生 `%l/%L`（表/树）或 `%P`（日志/详情），浮窗 `footer` 通过按 tick 合并的 `CursorMoved` 仅在文本变化时更新 `12/80`。严禁使用 `%{%v:lua...%}` 每帧回调、全屏遮罩窗、`winblend`、滚动条浮窗或动画定时器。

### REQ-VIS-02 — 高亮令牌、颜色配置与图标预设

- **有界语义令牌体系（21 个令牌，至 `v1.0.0` 硬上限 24 个）：** 注册 21 个语义 `Devon*` 令牌（`DevonNormal`、`DevonBorder`、`DevonBorderActive`、`DevonTitle`、`DevonTitleActive`、`DevonFooter`、`DevonCursorLine`、`DevonHeader`、`DevonAccent`、`DevonKey`、`DevonDim`、`DevonMatch`、`DevonOk`、`DevonWarn`、`DevonError`、`DevonInfo`、`DevonMuted`、`DevonStale`、`DevonUnknown`、`DevonEstimated`、`DevonMark`）。内置默认始终为纯链接，保证真彩主题与 16 色 / `notermguicolors` SSH 终端均清晰可读。状态徽标强制文本 + 颜色双编码。
- **三种高亮定制形式与单实例重映射：** `setup({ highlights = ... })` 必须同时支持（1）链接字符串（`"DiagnosticOk"`）、（2）显式 `nvim_set_hl` 属性表（`fg`/`bg`/`bold`/`italic`/`reverse`/`ctermfg`/`ctermbg`；只配 RGB 未配 `cterm*` 时在 `:checkhealth devon` 发出警告）、（3）动态回调函数 `fun(ctx: DevonThemeCtx): table`（惰性求值并在 `ColorScheme` 自动重算，经 `pcall` 保护，出错时回退默认并在 `:checkhealth` 记录）。单实例 `DevonStyle.highlights` 支持**令牌名称重映射**（`{ DevonBorder = "MyBorder" }`），不修改全局高亮定义，也不调用 `nvim_win_set_hl_ns`。未知高亮键忽略并在 `:checkhealth` 提示以保持向前兼容。
- **内置图标预设与 `ambiwidth` 格宽契约：** 内置三套预设——`"ascii"`（确定性默认，通用 SSH 与 `ambiwidth=double` 安全）、`"unicode"`（无 emoji 展示属性的清晰框线与几何符号）以及 `"nerd"`（显式可选的 Nerd Font v3 预设，采用稳定的 Font Awesome BMP PUA 与框线字符，绝不自动探测）——并支持局部表覆写（`DevonIconsSpec`），覆盖 14 个 UI 装饰语义槽位（硬上限 20：树折叠 `expanded`/`collapsed`/`leaf`、`indent_guide`、`mark`、`truncate`、`separator`、`hint_sep`、`prompt`、`ok`/`warn`/`error`/`info`/`loading`）。文件类型与领域图标库（如 `mini.icons`、`nvim-web-devicons`）保留在零依赖内核之外，调用方可通过 `format_node`、`cells` 或 `DevonTitle` 的 `DevonFragment[]` 自然组合；`vim.g.have_nerd_font` 接入与 `blend()` 作为 `doc/devon.txt` 配方提供。每个槽位按运行时 `strdisplaywidth()`（尊重 `setcellwidths()`）实测，同组槽位（如折叠符号）自动对齐最宽格宽；`"unicode"` 槽位在 `ambiwidth=double` 下格宽变化时自动回退至 `"ascii"`，并在 `:checkhealth` 报告 `"unicode"` 回退或 `"nerd"` 配合 `ambiwidth=double` 且未设 `setcellwidths()` 的宽度提示。`loading` 永远为静态符号。

<a name="consumer-scenarios"></a>

## 5. 目标消费场景

### REQ-USE-01

Devon.nvim 严格以**具名真实消费方**为第一拉动力，同时保持面向后续前端的扩展接缝，杜绝纸面堆砌：

| 消费方 / 场景原型 | 拉动状态 | 核心需求 | 所需工具包能力 |
| --- | --- | --- | --- |
| **A. `poryatlas/azalea.nvim`**（编辑器宿主基础 UI） | **具名消费方（`v0.1.0`）** | 纯键盘 SSH 交互；自有与出借多语言表格/树；防粘贴竞态与防文本锁的局部过滤框；默认取消确认弹窗；并发 MRU 单行状态栏进度与一次性通知委托；聚焦过滤框期间响应缩放与实时日志追加；显式 `yank()`。 | `theme`、`style`、`text`、`render`、`buf`、`guard`、`win`（`popup`/`split`）、`layout`、`chrome`、`actions`（`help`）、`table`、`tree`、`log`、`prompt`、`confirm`、`status`、`require()`、`:checkhealth devon` |
| **B. `poryatlas/Hoopa` — `hoopa-ring.nvim`**（守护进程与多路由/遥测控制台） | **具名消费方（`v0.2.0` 已承诺）** | SSH/tmux 多视图控制台（可折叠分组/节点树、连接表、健康/配额摘要、实时日志）；可取消探测配合单节点 `tree:update_node` 与右对齐延迟列；主从 `preview.follow`；带漂移刷新令牌的干跑差异确认弹窗；窗格临时最大化；双编码 `kv.format` 摘要；日志 `pause()`/`resume()`。 | `preview.follow`、`confirm.preview` + 刷新令牌 + `handle:update()`、`tree:update_node` + 右对齐附加列 + 懒展开 `on_expand`、`kv.format`、`log` `pause()`/`resume()`、`layout:toggle_zoom()`、多分辨率方向切换与自适应列 |
| **C. 分层配置与资源控制平面** | **需求拉动候选（`v0.2.0` 候选池）** | 单元格级开关矩阵（`ctx.col_id`）、多选批量动作（`ctx.ids`）、可折叠区块、匹配高亮、控制台局部 `select`、绑定窗格的 `tabs`。 | 由具名消费方提出 issue 后从候选池晋升 |
| **D. 评审 / 审批工作台** | **需求拉动候选（评审/审批扩展包）** | 借入多窗口 `role = "code"` 差异窗格（采用 `:tabnew` + split 配方）、基于 extmark 的 `decor` 锚点 + `m'` 导航、浮窗与嵌入式 `composer`（`on_persist`、`VimLeavePre`）、运行期 `layout:set_root()`。 | 待具名评审/审批消费方确认接入后启动 |

<a name="window-layout"></a>

## 6. 窗口、多分辨率布局、装饰栏、动作与预览

### REQ-LAY-01 — 窗口、钳制尺寸与层级

- 以统一内部窗口引擎（`win`）支撑 `popup` 与 `split` 句柄，幂等提供 `open()`、`hide()`、`show()`、`update(cfg)`、`focus()`、`is_open()`、`bufnr()`、`winid()`、`set_chrome()` 与 `destroy()`。允许开放字符串 `role` 名称并内置预设（`"panel"`、`"detail"`、`"prompt"`、`"confirm"`、`"select"`、`"help"`、`"composer"`、`"code"`）。
- 支持带上下限钳制的响应式尺寸 **`DevonSize`**（`number | "auto" | { ratio?, cells?, min?, max? }`）及合理角色默认值（如控制台浮窗宽上限 `max = 180`、高上限 `max = 60`，避免在 4K/超宽屏上过度拉伸；模态框上限 `max = 72–80`）；当屏幕极小时将 `min` 钳制至可用空间以平滑退化，仅当可用内容宽或高 `< 1` 格时返回 `fits = false`。支持 `relative = "editor" | "win" | "cursor"`。
- 将 Devon 默认 `zindex` 层级序严格控制在 `100` 以下（Neovim 保留 `100` 给补全、`200` 给消息回滚、`250` 给命令行补全），内部有序为 **`layout < prompt < composer < confirm / select < help`**，支持宿主配置 `zindex_base` 并在浮于更高层宿主浮窗之上时相对抬升。
- 仅对 Devon 管理的 UI 窗格施加显式基线窗口选项（含 `winfixbuf = true`），绝不对 `role = "code"` 借入代码窗格施加。内部切换缓冲时安全解锁并恢复 `winfixbuf`，并在自动命令后复检窗口与实际缓冲。
- 提供按客户端作用域隔离的 `devon.close_all(opts?)`（传 `{ client = "..." }` 仅关闭该客户端实例；省略时拆卸全部 Devon 自有 scratch 窗格以配合 `:mksession`）。

### REQ-LAY-02 — 多分辨率方向切换、装饰栏降级梯、挂载与预览

- **方向切换链、迟滞防抖与缩放最大化：** 支持 `mode = "float" | "split"`（独立标签页采用 `:tabnew` + split 官方配方），提供 `orientation = "auto" | "horizontal" | "vertical" | "single"`、`breakpoints?` 与 `hysteresis`（默认 `4` 格，防止拖动 tmux 边框时反复重建窗口）。在 `"auto"` 下：若各窗格 `size.min` 宽度 + 边框能容纳则采用 `horizontal`；否则若各窗格 `size.min` 高度 + 装饰栏能容纳则切换为 `vertical` 上下堆叠（适配如 `70×55` 竖屏 tmux 窗格）；否则退化为 `single`（仅聚焦窗格可见，其余窗格 `winid = nil`，以 `switch_pane` / `cycle_pane` 切换）。派发 `layout:on("orientation", fn)`，并在 `v0.2.0` 已承诺中提供 `layout:toggle_zoom(name?)`（复用 `single` 模式，不硬编码默认快捷键）。每个已挂载控制台仅持有一个同时订阅 `VimResized` 与 `WinResized` 的可销毁监听器。
- **窗口稳定性与关闭分离：** 缩放与隐藏优先保持既有 `winid` 不变（`nvim_win_set_config`、`hide = true`、分屏原地调宽/高），仅在拓扑结构变化时重建窗口。通过预期窗口 ID 与重排代次分离内部拓扑变更与外部关闭（`q`、`:close`、`:only`、`:tabclose`）。仅在 Devon 主动关闭将导致**唯一标签页最后一个普通窗口**触发 `E444` 时补一个空白替代窗口，保留有意的 `:tabclose`、`:only` 与退出。按嵌套模态交互（`help -> confirm -> prompt`）记录来源 `(tabpage, winid)`，仅在仍持有焦点且来源有效时恢复焦点。
- **装饰栏五级降级梯与适配救援：** 由单一 Layer 1 `chrome` 组合器通过纯函数 `chrome.fit(slots, W)` 独占 `winbar` 与浮窗 `footer`：**L0**（`left + center + right`）-> **L1**（省去 `center`）-> **L2**（`right` 收缩为 `g? help`）-> **L3**（截断标题 + 计数）-> **L4**（仅截断标题）-> **L5**（单行无边框浮窗省略 `winbar` 防 `E36`）。**适配救援：** 若可见浮窗带配置边框无法容纳、但无边框时可容纳，则降级为 `border = "none"` 并在高度允许时将装饰栏移入 `winbar`。
- 类型化的 **`DevonWidget` 挂载协议**定义了 `attach(ctx)`、`detach(ctx?)`、`on_resize?(ctx)`、`selection_source?()` 与 `destroy()`。`DevonAttachmentContext` 提供 `pane`、`bufnr`、`winid?`、`generation`、`attachment?`、`role?` 与 `on_dispose`。解除挂载时，布局先执行清理钩子，再传入同一个上下文，控件可按窗口释放挂载，即使解除顺序与挂载顺序不同。内置控件与调用方自定义窗格在隐藏/显示、缩放、方向切换与窗口重绑时保留状态。
- **解耦动作与可复用预览：** 缓冲局部动作经 Layer 0 `DevonSelectionSource` 解析（零 Layer 1 -> Layer 2 反向依赖），拒绝重复 `(mode, key)`，共享缓冲按活跃窗口分发，`detach()` 仅还原 Devon 仍持有的映射与 `winbar`。在 `v0.2.0` 已承诺中提供可复用 `preview.follow` 控制器（支持渲染文档与不修改选项的只读借入文件缓冲及远程 `<C-d>/<C-u>` 滚动），并直接组合进带预览的 `confirm`。

<a name="widgets"></a>

## 7. 数据视图与交互控件

### REQ-WID-01 — 共享渲染内核、异步守卫、状态覆盖与事件

- 多行视图（`table`、`tree`、`help` 速查、`confirm` 主体与自定义窗格）统一构建于共享 Layer 0 `render` 内核之上，产出强类型 `DevonSpan` / `DevonLine` / `DevonDoc` 快照并独立计算文本差异、区间差异与身份差异。无变更渲染必须执行 **0** 次文本写入。单行或仅高亮变更不得触碰无关行、extmark 与命名标记。高频更新按事件循环 tick 至多合并渲染一次（支持 `batch(fn)`）。
- 返回句柄的构造函数在主循环同步执行并立即校验参数；异步数据投递统一经显式请求令牌（`guard:next()` / `is_current(token)`）与 `vim.in_fast_event()` 调度。
- `table`、`tree` 与 `log` 以非破坏性状态覆盖实现 `:set_state("ready" | "loading" | "empty" | "error", msg?: string | DevonFragment[])`，渲染真实文本与语义高亮且不绑定任何项目 ID。
- `table` 与 `tree` 派发合并去重后的 `on_cursor(id | nil, ctx)`（含 `winid`），在每个关联窗口内经 `winsaveview()` 保持光标身份与相对滚动偏移，提供 `:get(id)` 与可退订 `:on(event, fn) -> unsubscribe`，并在 `v0.2.0` 候选池支持多选（`toggle_mark`、`marked_ids`、1-based 闭区间 `ids_in_range` 与实时 Visual `line("v")`/`line(".")` `ctx.ids`）。

### REQ-WID-02 — 数据视图（`table`、`tree`、`log`、`kv`）

- **`table` 与 `tree`**共享行与文档引擎，触碰缓冲前拒绝重复 ID。调用方负责排序与过滤，并向 `:render()` 传入有序行或节点。`:get(id)` 读取最新已接受的数据，动作依据已渲染的屏幕行解析。每个窗口保留光标 ID 与视口偏移，同缓冲的视图按最窄可见参与窗口的宽度渲染。表格按 `min_width`、`priority` 与 `flex` 分配列宽。当最小列宽之和加分隔符超出可用宽度时，优先隐藏最低 `priority` 的列，向右侧装饰栏槽位提供着 `DevonDim` 的 `+N cols`，实际显示受装饰栏适配约束。完整数据仍可经 `:get(id)` 读取。自然列宽受 `width`/`max_width` 限制，盈余按 `flex` 分配，不足时压缩至 `min_width` 后以 `icons.truncate` 截断。树向 `format_node` 传入 `width` 与 `icons`。`v0.2.0` 计划承诺项包括 `tree:update_node(id, patch)`、右对齐真实文本 `columns`、`depth * indent` 超过宽度 40% 时将缩进收至 `1` 格，以及按节点代次守卫的懒加载 `on_expand(id, done)`。单元格 `match?: integer[]` 与 `ctx.col_id` 仍在候选池内。
- **`log`** 在自有日志首次写入前设局部 `undolevels = -1`，保留调用方出借展示缓冲的撤销历史。跨块拼接半行，经 `flush_ms` 批量刷写，剥离 ANSI 转义码并处理 `\r` 覆盖，同时限制**显示行数（`max_lines`）**、**待刷字节数**与**未换行半行长度**。顶部裁剪按窗口修正读者光标与 `topline`，仅开启跟随且处于末尾时自动滚底，销毁后忽略迟到追加。`v0.2.0` 计划新增带未读与截断指示的 `pause()`/`resume()`。可修改或流式富文档使用 `render`。
- **`kv.format`（`v0.2.0` 已承诺）：** Layer 0 `text` 中的纯格式化器（重导出为 `devon.kv.format`），将结构化键值与徽标（支持 `width`、`indent`）编译为强类型 `DevonDoc`，强制文本 + 颜色双编码徽标（`[stale]`、`[unknown]`、`[est]`）。

### REQ-WID-03 — 交互控件（`prompt`、`confirm`、`select`、`composer`）

类型化的 `DevonHandle` 与 `DevonConfirmHandle` 提供 `cancel()`、`close()`、`is_open()`、`on(event, fn)` 与 `update(patch)`。两个模态句柄均在清理并恢复适用的焦点后依次派发结果事件与 `"close"`，随后调用一次 `done(...)`。[模态事件签名与顺序](DESIGN.zh-CN.md#layer-2-widgets)

- **`prompt`：** 同时支持浮窗与嵌入式布局窗格（`opts.pane`）。同步返回 `DevonHandle`。固定 `filetype = "devon_prompt"`（附 `b:devon_role`/`b:devon_client`）。在 `on_lines` 文本锁（`E565`）外合并去重派发 `TextChangedI`/`TextChanged`/`TextChangedP`。`default` 预填时以 `startinsert!` 置光标于行尾且不触发初始 `on_change`。将 `<CR>` 视为**提交请求**：保持输入缓冲、焦点与插入态存活直至待处理的终端输入（含同批括号粘贴）应用完毕，期间忽略重复 `<CR>` 并响应取消/宿主销毁，随后读取实时行、按 `join_newlines`（默认 `" "`，不 trim 空白）拼接、作废待发 `on_change`、关闭、恢复有效焦点并恰好回调一次 `done(val | nil)`。妥善处理补全菜单 `<CR>`，显式映射 `i_<Esc>`、`n_<Esc>`、`n_q` 与 `i_<C-c>`。
- **`confirm`** 默认选中取消，仅在显式确认时调用 `done(true)`，其余退出均调用一次 `done(false)`。`cancel_on` 和 `bind` 各自独立生效。`bind` 以 `:render()` 传入的数据确定成员，ID 移除时取消，树节点因祖先折叠而隐藏时仅在 `cancel_on_hidden = true` 时取消。由外部过滤的表格若只需因后端删除而自动取消，应仅传后端控制的 `cancel_on` 令牌。等级 1 的 `update()` 修改展示内容，措辞变化时重新选中取消。可选 `mark_stale`、支持 `<C-d>/<C-u>` 滚动的组合 `preview`、扩展后的 `update()`、受令牌守卫的 `on_regenerate` 与 `arm_delay_ms` 均计划在 `v0.2.0` 提供。执行时必须由后端进行权威复核。确认短语可与 `prompt` 组合实现。
- **`select`（`v0.2.0` 候选池）：** 纯键盘控制台局部浮窗选择器（`j`/`k`/`<CR>`/`<Esc>`/`q`），跳过禁用项，恰好回调一次 `done(item | nil, idx | nil)` 并恢复有效焦点。
- **`composer`（评审/审批候选扩展包）：** 支持浮窗与嵌入式布局窗格的多行编辑器（保留原生撤销），支持可选纯展示 `context?: DevonFragment[]`，切换窗格或 `VimLeavePre` 同步调用 `on_persist(text)` 而不触发 `done`，正常退出区分 `{ status = "submitted", text = text }`、`{ status = "cancelled" }` 与 `{ status = "closed" }`。

<a name="feedback-integration"></a>

## 8. 宿主集成、进度反馈与能力协商

### REQ-INT-01

- 暴露 `devon.api_level`（单调累加的整数）、`devon.features`（等级 1 含 14 个稳定与 2 个实验性能力键）、零副作用 `devon.has(feature: string) -> boolean` 与便捷函数 `devon.require({ api = n, features = { ... } }) -> boolean, string?`。稳定特性发布后不得静默破坏，任何废弃至少提前一整个 API 等级通告。实验特性（如 `devon.testing`）显式标注且允许跨次版本演进。
- 暴露带明确合并语义的幂等 `devon.setup(opts?)` 供宿主初始化调用一次（配置 `border`、`help_key`、`icons`、`highlights`、`zindex_base`、`notify_sink`、`progress_sink`、`on_status_change`）。宿主默认值在打开/渲染时解析确保早于 `setup()` 加载的客户端自动生效；客户端可经 `DevonStyle` 按实例覆写，无需调用 `setup()`。
- 注册全部 21 个语义 `Devon*` 高亮组（至 `v1.0.0` 硬上限 24 个），默认以 `default = true` 链接至标准 Neovim 组并在惰性 `ColorScheme` augroup 内自动重连，支持全部三种 `highlights` 定制形式（链接字符串、属性表、`DevonThemeCtx` 函数）。
- 提供 `:checkhealth devon`，诊断 Neovim 版本兼容性、零依赖与无 `plugin/` 隔离、全局 `'winborder'`/`'clipboard'` 状态、当前 `api_level` 与 `stable`/`experimental` 特性、显式 RGB 缺 `cterm*` 警告、未知高亮键、`ambiwidth=double` 图标回退或 `"nerd"` 宽度提示以及宿主配置状态。

### REQ-INT-02

- **`notify(text, level?, opts?)`** 在无键时委托配置的 `notify_sink` 或当前 `vim.notify`。有键时同步更新 MRU 进度表，键使用客户端命名空间（如 `"<client>:probe"`），可带与 Neovim `0.12` 对齐的 `status`、`percent`、`title`、`source` 元数据。宿主回调在主循环投递，将当前 `WARN+` 终态项转发给通知接收方，并将每次仍有效的有键发布的独立快照投递给可选 `progress_sink(item)`。终态保留 `clear_after_ms`（默认 `3000` ms），到期时按键与代次校验。仅在变更或到期时触发 `User DevonStatus` 与节流后的 `on_status_change`（至多每 `100` ms 一次）。内置 Neovim `0.12+` `nvim_echo({ kind = "progress" })` 适配器计划在 `v0.2.0` 提供。版本下限升至 `0.12+` 后，MRU 存储可退役。
- **`status(opts?) -> string`** 与 **`status_items() -> DevonStatusItem[]`** 均为纯读取接口。`status()` 将换行替换为空格，将最近活跃消息与 `(+N)` 后缀适配到 `max_width` 显示格内（默认 `48`）。空闲或宽度非正时返回 `""`，`escape_statusline = true` 时在宽度适配后将字面 `%` 转义为 `%%` 一次。`status_items()` 返回独立的 MRU 顺序快照（空闲时为 `{}`）。

<a name="verification"></a>

## 9. 验证与质量门禁

### REQ-VER-01

| 验证层级 | 必选证据 |
| --- | --- |
| 离线无头（`0.11` / `0.12`） | 在网络隔离环境中验证 Neovim `0.11.0`、`0.12.0`、`0.12.6`，两个 `0.12` 版本额外验证附着 `ui2`（`vim._core.ui2`）+ `cmdheight = 0`。覆盖 Lua 语法、模块加载、能力查询、纯格式化器与状态读取零副作用、单次惰性高亮与 ColorScheme 初始化、迟到 `setup()` 高亮优先级、**6 点多分辨率矩阵**（`40×12`、`60×20`、`80×24`、`70×55`、`120×40`、`220×65`/`320×80`，含 `notermguicolors` 与 `ambiwidth=double` 下的 `"unicode"` / `"nerd"` 预设）、确定性渲染开销门禁（500 行无变更 0 写入、单行更新保留无关标记）、双窗口同缓冲与乱序 `detach(ctx)`、`WinResized`/`VimResized`、提示框文本锁安全、默认取消确认与模态事件顺序、日志行数/字节/半行上限、状态栏 `%` 转义及 `:checkhealth devon`。 |
| 实验性网格快照 | 通过 `devon.testing.grid()` 验证屏幕单元布局与装饰栏适配，与稳定契约分开报告。 |
| PTY / SSH（`mouse = ""` 与重绘） | 在真实本地 PTY 中验证同批括号粘贴 + `<CR>` 提交、补全菜单 `<CR>`、`i_<C-c>`/`<Esc>`、方向切换与缩放恢复，以及无隐式剪贴板查询的 `yank()`。真实 SSH 会话与输出字节指标单独提供证据。 |
| 宿主 / 独立客户端集成 | 用同一 level-1 控制台夹具分别验证独立模式与模拟 `azalea.nvim` 桥接（分别在客户端加载前后配置宿主），覆盖 `setup()` 的合并语义、加载顺序无关性、共享 `Devon*` 主题链接及状态栏进度集成。真实宿主和外部客户端运行单独提供证据。 |

### REQ-VER-02

在拉取请求中按离线无头、网格快照（实验）、PTY/SSH 与宿主/独立客户端四类分别报告命令、Neovim 版本及通过、失败或不可用原因。自 `v0.1.0` 起强制执行确定性渲染开销与多分辨率矩阵门禁，并在 `v1.0.0` 前基于可复现基线校准跨平台耗时与 SSH 字节指标。[Base UI 本地验收结果](ROADMAP.zh-CN.md#v010-exit-criteria)
