[English](PRD.md) · **简体中文** · [返回 README](../README.zh-CN.md) · [架构设计](DESIGN.zh-CN.md) · [路线图](ROADMAP.zh-CN.md)

<a name="prd"></a>

# Devon.nvim 产品需求

<a name="product-scope"></a>

## 1. 产品范围与当前状态

`poryatlas/devon.nvim`（`require("devon")`）得名于宝可梦丰缘地区卡那兹市的得文公司（Devon Corporation）。[项目图标](../assets/icon.png)中，得文公司总部的屋顶上方露出铁哑铃的红眼。代码采用 [MIT 许可证](../LICENSE)，Copyright 2026 Pory Atlas。[PR #2](https://github.com/poryatlas/devon.nvim/pull/2) 已通过原三版托管检查并合入，在已验证的 `v0.0.x` 底座（`api_level = 0`）上实现了 `v0.1.0` Base UI（`api_level = 1`）。[`v0.1.0`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.1.0) 发布后，[PR #8](https://github.com/poryatlas/devon.nvim/pull/8) 合入的 `v0.2.0` 新增第 2 级 API，19 个核心模块中包括 `preview.lua`。仅提供类型的 `types.lua` 和实验性 `testing.lua` 单列。

Devon.nvim 是**面向外部工具 Neovim 前端的、SSH 安全、零依赖、带版本契约的原生 Lua UI 内核**（首批具名消费方为编辑器宿主 `poryatlas/azalea.nvim` 与 `poryatlas/Hoopa` 的独立控制前端 `hoopa-ring.nvim`）：

1. **小而克制的高质感内核。** 提供共享多行文档渲染器、多分辨率自适应窗口与布局引擎、单一装饰栏与解耦动作分发、稳定 ID 表格与树、防粘贴竞态与防文本锁的过滤框、默认取消的确认弹窗，以及克制的借入代码缓冲支持——将 `v1.0.0` 公共模块体量严格控制在 **<= 20 个模块**以内。第 2 级增加确认预演。
2. **作为版本化依赖的宿主无关复用。** 由于 Devon 采用进程级单例（唯一高亮注册表与唯一进度存储），定位为插件依赖而非内联拷贝代码。独立工具客户端直接 `require("devon")`，通过 `DevonStyle` 按实例定制外观，在宿主调用一次 `devon.setup()` 后自动继承全局主题链接、颜色、图标、边框与状态栏进度集成。

<a name="core-boundaries"></a>

## 2. 平台下限与核心边界

### REQ-CORE-01

**阶段 B 要求 Neovim >= 0.12.0**，目标支持线为 `0.12.x` 和 `0.13.x` 的正式版。[固定验证样本](#verification)为 `0.12.0`、`0.12.7` 和 `0.13.0`。`0.12.6` 退出固定抽样，仍在目标线内。

根据[治理修订](../.specify/memory/constitution.md#governance)，维护者发布[阶段 B 验收记录](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813)后，正式支持线已从[阶段 A](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863)的 `0.11.x` 和 `0.12.x` 切换至 `0.12.x` 和 `0.13.x`。

`0.11` 用户可固定到 [A 的已验收提交](https://github.com/poryatlas/devon.nvim/commit/316cf0793f2a32bcbb6b05014eefa8dcf56a957f)，或升级到目标线内的正式版后使用 B。第 1 级客户端沿用现有 API 和进度语义，包括最近更新优先、独立快照和按完整业务键与代次过期。按提交查询验收结果的方法见[迁移说明](../README.zh-CN.md#readme-platforms)。

- 直接使用 `0.12.0` 已提供的原生 API，包括 `vim.text.diff`、`vim.validate`、数组 `hl_group` extmark、`nvim_open_win`、`winfixbuf`、`WinResized` 和只读 `'winborder'`。不引入 `0.10` 兼容层。仅可退役已证实只服务于 `0.11` 的适配。
- 保留 `0.12.0` 所需的分屏缩放、所属标签页测量和命名标记恢复。缓冲区局部 `nvim_create_autocmd` 一律使用 `buffer` 字段（绝不使用 `buf`），且绝不将 `buffer` 与 `pattern` 混用。
- 在调用运行时 `strdisplaywidth()` 测量显示宽度前，显式规范化控制字节、CR/LF 与表格内制表符（遵循 `ambiwidth` 与 `setcellwidths()`；代码/日志场景有意保留制表符时按目标窗口实际起始列测量）。为 `icons.truncate`（默认 ASCII `>`）预留空间并安全处理 0/1 格预算，高亮严格落在最终文本行的 UTF-8 字节区间 `[start_byte, end_byte)`，未截断原始值保留供详情视图与 `yank()` 使用。

### REQ-CORE-02

Devon.nvim 必须严守洁净室、零依赖、体量上限与显式停止线边界：

| 边界项 | 约定 |
| --- | --- |
| 零运行时依赖 | 仅依赖 Neovim 内置 Lua 与 Vim API；不依赖任何第三方库（`nui.nvim`、`plenary.nvim`、图标包）或特定插件管理器。 |
| 零副作用加载与纯格式化器 | 不提供顶层 `plugin/` 目录。`require("devon")`、`devon.has()`、`devon.require()`、格式化器 `text.compile`、`text.fit` 与 `kv.format` 以及状态读取接口均不修改全局选项、不注册高亮或自动命令、不启动定时器且无任何 I/O。 |
| 惰性高亮初始化 | 若宿主尚未调用 `setup()`，则在首次执行产生高亮的缓冲写入或窗口打开操作时惰性注册 `default = true` 的 `Devon*` 高亮组与唯一 `ColorScheme` augroup。迟到的 `setup({ highlights = ... })` 可替换 Devon 内置默认链接，同时保留用户或配色方案已定义的高亮。 |
| 洁净室 MIT 与体量预算 | 全部模块按 [MIT 许可证](../LICENSE) 洁净室实现，并将 `v1.0.0` 公共模块严格控制在 **<= 20 个**以内。[docs/DESIGN.zh-CN.md](DESIGN.zh-CN.md) 中引用的开源项目仅作行为参考。 |
| 显式非目标与停止线 | 不替代全局 `vim.ui.input`、`vim.ui.select`、`vim.notify` 或命令行/消息 UI；不构建通用选择器框架、通知弹窗 UI、终端管理器、`oil.nvim` 风格可编辑缓冲变更计划引擎、AI 对话框框架、CSS/Flexbox/响应式 DSL、响应式虚拟 DOM/信号存储、动画或旋转加载定时器、全屏遮罩窗/`winblend`、滚动条浮窗、每次重绘求值的 Lua 状态栏/状态列回调（`%{%v:lua...%}`）、子进程执行器、HTTP/RPC 客户端、鉴权层、配置合并引擎、自定义 diff 算法或业务领域状态持久化。 |

<a name="isolation"></a>

## 3. 全局 UI、终端与生命周期隔离

### REQ-ISO-01

Devon.nvim 严禁劫持全局编辑器选项、全局 UI 入口或用户键位空间：

- **全局 `'winborder'` 隔离（只读尊重）：** 绝不修改 `vim.o.winborder`。可见浮窗的默认边框按严格优先级解析：**单实例 `border` -> 宿主 `setup({ border })` -> 非空只读 `vim.o.winborder` -> `"rounded"`**，并为每一个浮窗显式传入 `border`（结构透明浮窗始终传入 `"none"`）。仅在极小屏幕触发适配救援（§6）时才将可见浮窗边框降级为 `"none"`。边框占格按实际占用边缘计算（含非对称自定义边框）。
- 不覆写 `vim.ui.input`、`vim.ui.select` 或 `vim.notify`，不修改 `vim.o.mouse` 或 `vim.o.clipboard`，不隐式读写 `+`、`*` 寄存器。缓冲局部动作默认 `nowait = false`，保留 `gg`、`g?` 等多键序列。禁止绑定 `<leader>`、`<SID>`，普通、可视和操作符等待模式下拒绝展开后以 `?` 开头的所有按键。安装前整批检查动作、帮助键和关闭键，冲突时保留原映射。
- 展示窗格默认以 `q` 关闭，帮助键采用宿主配置或 `g?`。借入窗格（`role = "code"` 或 `borrowed_readonly`）不继承这两个快捷键，保留用户映射、宏录制（`qa`）、适用版本的原生跟随（`q=`）和反向搜索。布局显式设 `close_keys = { "q" }` 后仅在命中窗格接管该前缀并关闭一次，设为 `false` 或 `{}` 则禁用关闭键。借入代码窗格可显式设置 `help_key` 开启帮助，设为 `false` 或 `""` 则禁用。
- **离线与定时器纪律：** 零网络 I/O、零子进程派生。全局常驻自动命令组仅限惰性创建的 `ColorScheme` augroup；实例级自动命令（`VimResized`、`WinResized`、`WinClosed`、`WinEnter`、`TabClosed`、`VimLeavePre`）按已挂载实例创建并随 `destroy()` 销毁。严禁后台轮询或动画定时器，仅允许显式事件驱动且随清理取消的一次性定时器。

### REQ-ISO-02

全部交互流程必须在纯键盘 SSH（`mouse = ""`）下完整可用，零空闲重绘且所有权边界清晰：

- 将所有可供搜索与复制的内容（标签、ID、徽标、右对齐附加列、摘要、日志）写入真实缓冲行，保证原生 `/`、`yy` 与 Visual 选择完整可用；严禁用虚拟文本覆盖空行承载主数据内容。
- 将**缓冲生命周期**、**文本写权限**与**窗口所有权**分离为三种显式挂载模式：
  1. 对于**自有 scratch 缓冲**，Devon 管理生命周期、选项与唯一名称（`devon://...#n`，支持自定义 `filetype` 及 `b:devon_role`、`b:devon_client`）。展示缓冲保持 `modifiable = false`。自有 `prompt` 打开期间可编辑，关闭或销毁时锁定。候选 `composer` 也须遵守此规则。
  2. **调用方出借的独占展示缓冲：** 调用方持有缓冲生命周期，显式授权单个 Devon 渲染器独占文本写入权。`destroy()` 时绝不删除该缓冲，也不意外清空既有撤销历史。
  3. 对于**借入的代码或预览缓冲**（`role = "code"`），调用方或用户持有文本、撤销历史、`modifiable`、`filetype` 和编辑器选项（`diff`、`scrollbind`、`number`、`signcolumn`、`statuscolumn`）。Devon 不改动这些内容，也不施加基线 UI 窗口选项、焦点提示 `winhighlight` 或 `winfixbuf = true`。允许多个按命名空间隔离的纯装饰挂载并存。拆卸时仅清理 Devon 仍持有的 extmark、自动命令、映射与 `winbar`。
- 提供 `yank(text, opts?)` 辅助显式复制未填充、未截断的原始值。默认写入无名寄存器 `"`，绕过 `'clipboard'` 重定向。仅在显式指定时写入 `+` 或 `*`，绝不读取剪贴板。

<a name="visual-appearance"></a>

## 4. 视觉美感、主题、颜色与图标

### REQ-VIS-01 — 富文本标题、装饰栏质感、焦点区分与留白

- `popup`、`split`、`layout`、窗格与模态控件共用 `DevonStyle`，支持富文本片段标题（`DevonTitle = string | DevonFragment[]`）、`title_pos`（`"left" | "center" | "right"`，模态框默认 `"center"`，面板默认 `"left"`）、`border`、水平留白 `padding`、`width`/`height`（`DevonSize`）、`icons`、单实例 `highlights` 令牌重映射与 `zindex_base`。浮窗默认左侧 `1` 格空格，右侧仅预留宽度，不写尾随空格。分屏默认留白 `0` 格。禁止插入垂直空行。
- 有边框浮窗使用原生 `title` 片段、`title_pos` 和 `footer`。无边框浮窗与分屏在空间允许时使用 `winbar`。标题与页脚先经 `text.fit()` 裁剪。两处都须按原文显示 `~/repo $HOME 50%`，即使截断也不展开路径、变量或重复显示百分号。
- **活跃/非活跃焦点视觉区分：** 在多窗格布局（>= 2 个可见窗格）中，通过按 tick 合并的 `WinEnter` 更新区分聚焦窗格——浮窗仅改写 Devon 持有的 `FloatBorder:DevonBorder[Active]` 与 `FloatTitle:DevonTitle[Active]`，分屏使用原生 `WinBar`/`WinBarNC` 与 `DevonTitleActive`——绝不触碰 `role = "code"` 窗格的 `winhighlight`。
- **按键提示与位置指示：** 紧凑按键提示以 `{ key, "DevonKey" }` + `{ " " .. desc, "DevonMuted" }` 渲染，并以 `DevonDim` 色的 `icons.hint_sep` 连接。仅在内容高度超过窗口时展示滚动位置指示——`winbar` 使用零 Lua 开销的原生 `%l/%L`（表/树）或 `%P`（日志/详情），浮窗 `footer` 通过按 tick 合并的 `CursorMoved` 仅在文本变化时更新 `12/80`。严禁使用 `%{%v:lua...%}` 每帧回调、全屏遮罩窗、`winblend`、滚动条浮窗或动画定时器。

### REQ-VIS-02 — 高亮令牌、颜色配置与图标预设

- **有界语义令牌体系（21 个令牌，至 `v1.0.0` 硬上限 24 个）：** 注册 21 个语义 `Devon*` 令牌（`DevonNormal`、`DevonBorder`、`DevonBorderActive`、`DevonTitle`、`DevonTitleActive`、`DevonFooter`、`DevonCursorLine`、`DevonHeader`、`DevonAccent`、`DevonKey`、`DevonDim`、`DevonMatch`、`DevonOk`、`DevonWarn`、`DevonError`、`DevonInfo`、`DevonMuted`、`DevonStale`、`DevonUnknown`、`DevonEstimated`、`DevonMark`）。内置默认始终为纯链接，保证真彩主题与 16 色 / `notermguicolors` SSH 终端均清晰可读。状态徽标强制文本 + 颜色双编码。
- **三种高亮定制形式与单实例重映射：** `setup({ highlights = ... })` 必须同时支持（1）链接字符串（`"DiagnosticOk"`）、（2）显式 `nvim_set_hl` 属性表（`fg`/`bg`/`bold`/`italic`/`reverse`/`ctermfg`/`ctermbg`；只配 RGB 未配 `cterm*` 时在 `:checkhealth devon` 发出警告）、（3）动态回调函数 `fun(ctx: DevonThemeCtx): table`（惰性求值并在 `ColorScheme` 自动重算，经 `pcall` 保护，出错时回退默认并在 `:checkhealth` 记录）。单实例 `DevonStyle.highlights` 支持**令牌名称重映射**（`{ DevonBorder = "MyBorder" }`），不修改全局高亮定义，也不调用 `nvim_win_set_hl_ns`。未知高亮键忽略并在 `:checkhealth` 提示以保持向前兼容。
- **内置图标预设与 `ambiwidth` 格宽契约：** 内置三套预设——`"ascii"`（确定性默认，通用 SSH 与 `ambiwidth=double` 安全）、`"unicode"`（无 emoji 展示属性的清晰框线与几何符号）以及 `"nerd"`（显式可选的 Nerd Font v3 预设，采用稳定的 Font Awesome BMP PUA 与框线字符，绝不自动探测）——并支持局部表覆写（`DevonIconsSpec`），覆盖 14 个 UI 装饰语义槽位（硬上限 20：树折叠 `expanded`/`collapsed`/`leaf`、`indent_guide`、`mark`、`truncate`、`separator`、`hint_sep`、`prompt`、`ok`/`warn`/`error`/`info`/`loading`）。文件类型与领域图标库（如 `mini.icons`、`nvim-web-devicons`）保留在零依赖内核之外，调用方可通过 `format_node`、`cells` 或 `DevonTitle` 的 `DevonFragment[]` 自然组合；`vim.g.have_nerd_font` 接入与 `blend()` 作为 `doc/devon.txt` 配方提供。每个槽位按运行时 `strdisplaywidth()`（尊重 `setcellwidths()`）实测，同组槽位（如折叠符号）自动对齐最宽格宽；`"unicode"` 槽位在 `ambiwidth=double` 下格宽变化时自动回退至 `"ascii"`，并在 `:checkhealth` 报告 `"unicode"` 回退或 `"nerd"` 配合 `ambiwidth=double` 且未设 `setcellwidths()` 的宽度提示。`loading` 永远为静态符号。

<a name="consumer-scenarios"></a>

## 5. 目标消费场景

### REQ-USE-01

[验收条件](#future-acceptance)区分了对具名消费方的承诺与候选功能。每个候选项（含评审工作台）都须由具名消费方提交议题并承诺接入。

| 消费方 / 场景原型 | 拉动状态 | 核心需求 | 所需工具包能力 |
| --- | --- | --- | --- |
| **A. `poryatlas/azalea.nvim`**（编辑器宿主基础 UI） | **具名消费方（`v0.1.0`）** | 纯键盘 SSH 交互；自有与出借多语言表格/树；防粘贴竞态与防文本锁的局部过滤框；默认取消确认弹窗；并发 MRU 单行状态栏进度与一次性通知委托；聚焦过滤框期间响应缩放与实时日志追加；显式 `yank()`。 | `theme`、`style`、`text`、`render`、`buf`、`guard`、`win`（`popup`/`split`）、`layout`、`chrome`、`actions`（`help`）、`table`、`tree`、`log`、`prompt`、`confirm`、`status`、`require()`、`:checkhealth devon` |
| **B. `poryatlas/Hoopa` — `hoopa-ring.nvim`**（守护进程与多路由/遥测控制台） | **具名消费方（`v0.2.0`）** | SSH/tmux 多视图控制台（可折叠分组/节点树、连接表、健康/配额摘要、实时日志），可取消探测配合单节点 `tree:update_node` 与右对齐延迟列，主从 `preview.follow`，带漂移刷新令牌的预演差异确认框 `confirm`，窗格临时最大化，双编码 `kv.format` 摘要，日志 `pause()`/`resume()`。 | `preview.follow`、`confirm.preview` + 刷新令牌 + `handle:update()`、`tree:update_node` + 右对齐附加列 + 懒展开 `on_expand`、`kv.format`、`log` `pause()`/`resume()`、`layout:toggle_zoom()`、多分辨率方向切换与自适应列 |
| **C. 分层配置与资源控制平面** | **需求拉动候选（`v0.2.0` 候选池）** | 单元格级开关矩阵（`ctx.col_id`）、多选批量动作（`ctx.ids`）、可折叠区块、匹配高亮、控制台局部 `select`、绑定窗格的 `tabs`。 | 须有具名消费方提交议题并承诺接入。 |
| **D. 评审 / 审批工作台** | **需求拉动候选（评审/审批扩展包）** | 借入多窗口 `role = "code"` 差异窗格（采用 `:tabnew` + split 配方）、基于 extmark 的 `decor` 锚点 + `m'` 导航、浮窗与嵌入式 `composer`（`on_persist`、`VimLeavePre`）、运行期 `layout:set_root()`。 | 须有具名评审或审批消费方提交议题并承诺接入。 |

<a name="window-layout"></a>

## 6. 窗口、多分辨率布局、装饰栏、动作与预览

### REQ-LAY-01 — 窗口、钳制尺寸与层级

- 以统一内部窗口引擎（`win`）支撑 `popup` 与 `split` 句柄，幂等提供 `open()`、`hide()`、`show()`、`update(cfg)`、`focus()`、`is_open()`、`bufnr()`、`winid()`、`set_chrome()` 与 `destroy()`。允许开放字符串 `role` 名称并内置预设（`"panel"`、`"detail"`、`"prompt"`、`"confirm"`、`"select"`、`"help"`、`"composer"`、`"code"`）。
- 支持带上下限钳制的响应式尺寸 **`DevonSize`**（`number | "auto" | { ratio?, cells?, min?, max? }`）及合理角色默认值（如控制台浮窗宽上限 `max = 180`、高上限 `max = 60`，避免在 4K/超宽屏上过度拉伸；模态框上限 `max = 72–80`）；当屏幕极小时将 `min` 钳制至可用空间以平滑退化，仅当可用内容宽或高 `< 1` 格时返回 `fits = false`。支持 `relative = "editor" | "win" | "cursor"`。
- 将 Devon 默认 `zindex` 层级序严格控制在 `100` 以下（Neovim 保留 `100` 给补全、`200` 给消息回滚、`250` 给命令行补全），内部有序为 **`layout < prompt < composer < confirm / select < help`**，支持宿主配置 `zindex_base` 并在浮于更高层宿主浮窗之上时相对抬升。
- 仅对 Devon 管理的 UI 窗格施加显式基线窗口选项 `win_opts`（含 `winfixbuf = true`），绝不对 `role = "code"` 借入代码窗格施加。内部切换缓冲时安全解锁并恢复 `winfixbuf`，并在自动命令后复检窗口与实际缓冲。
- 宿主在 `:mksession` 前于主循环调用 `devon.close_all({ client = "example-a" })`，释放该客户端注册的实例（含借入视图），保留调用方的缓冲、其他客户端和进度。无参调用仅关闭 Devon 自有临时实例。清理失败时由宿主决定是否保存。Devon 不接管会话钩子或选项。

### REQ-LAY-02 — 多分辨率方向切换、装饰栏降级梯、挂载与预览

- 在 `mode = "float" | "split"` 下，使用一至三个平铺的 `panes`，或单独传入 `DevonLayoutBox` 类型的嵌套 `root`。叶名必须唯一，最多三叶。第 1 级仅支持一至两个平铺窗格。`orientation = "auto"` 优先尝试原拓扑，再沿另一轴平铺，有嵌套时还可沿原轴平铺。多窗排列均放不下时仅显示一窗。固定的 `"horizontal"`、`"vertical"` 和 `"single"` 不自动翻转。遵守最小尺寸、边框、`breakpoints` 和 `hysteresis`（默认 `4` 格）。
- `layout:toggle_zoom(name?)` 复用单窗格模式，无默认按键。换名切换放大对象，再传同名或省略名称则按最新空间还原。隐藏窗格报告 `winid = nil`。保留 `switch_pane`、`cycle_pane` 和 `layout:on("orientation", fn)`。
- 每个已挂载控制台仅持有一组可销毁的监听器，含 `VimResized` 和 `WinResized`。布局、独立浮窗和分屏均按所属标签页计算可用空间。命令行、状态栏或标签栏占行持续变化时无需手动缩放即可生效。只扣除实际占用的行，覆盖式命令行不额外占行。后台页最迟在重新显示时完成复核，不抢焦点。仅修改标题时，后台 23 行浮窗仍为 23 行。
- 空间恢复后保留选择、视口和焦点。单轴调整分屏须保持另一轴与无关窗口稳定，不调用已弃用的缩放接口。Neovim `0.13` 在 `DiffUpdated` 期间可能拒绝同步调整布局。打开失败时保留原错误或拒绝返回值，不残留局部布局。调用方可用 `vim.schedule()` 在事件结束后复查客户端、请求、标签页、窗口、缓冲和挂载权属，仍有效时仅打开一次，过期即丢弃。
- **窗口稳定性与关闭分离：** 缩放与隐藏优先保持既有 `winid` 不变（`nvim_win_set_config`、`hide = true`、分屏原地调宽/高），仅在拓扑结构变化时重建窗口。通过预期窗口 ID 与重排代次分离内部拓扑变更与外部关闭（`q`、`:close`、`:only`、`:tabclose`）。仅在 Devon 主动关闭将导致**唯一标签页最后一个普通窗口**触发 `E444` 时补一个空白替代窗口，保留有意的 `:tabclose`、`:only` 与退出。按嵌套模态交互（`help -> confirm -> prompt`）记录来源 `(tabpage, winid)`，仅在仍持有焦点且来源有效时恢复焦点。
- 由单一 Layer 1 `chrome` 组合器独占 `winbar` 和浮窗 `footer`。纯函数 `chrome.fit(slots, W)` 依次降级，涵盖 **L0**（`left + center + right`）、**L1**（省去 `center`）、**L2**（`right` 收缩为 `g? help`）、**L3**（截断标题与计数）、**L4**（仅截断标题）和 **L5**（单行无边框浮窗省略 `winbar`，防止 `E36`）。只有去掉边框才能保留正内径时，才将配置的边框降级为 `"none"`，高度允许时将装饰栏移入 `winbar`。
- 类型化的 **`DevonWidget` 挂载协议**定义了 `attach(ctx)`、`detach(ctx?)`、`on_resize?(ctx)`、`selection_source?()` 与 `destroy()`。`DevonAttachmentContext` 提供 `pane`、`bufnr`、`winid?`、`generation`、`attachment?`、`role?` 与 `on_dispose`。解除挂载时，布局先执行清理钩子，再传入同一个上下文，控件可按窗口释放挂载，即使解除顺序与挂载顺序不同。内置控件与调用方自定义窗格在隐藏/显示、缩放、方向切换与窗口重绑时保留状态。
- 缓冲局部动作通过 Layer 0 `DevonSelectionSource` 解析，Layer 1 不导入 Layer 2。拒绝重复的 `(mode, key)`。共享缓冲优先匹配当前窗口订阅，再查显式缓冲订阅。未命中的视图保留原生按键、映射、计数和寄存器行为。换绑或乱序卸载时保留用户新映射，仅还原 Devon 仍持有的映射和 `winbar` 值。
- `devon.preview.follow(source, target_pane, render_fn, opts?)` 在专用详情窗格中跟随表格或树的当前选择。订阅和重挂时立即读取已提交的选择，模型变化即作废旧请求。`render_fn(id, ctx, done)` 返回一份 `DevonPreviewSpec`，从 `lines`、`doc` 和已加载的 `bufnr` 中选一项，也可稍后调用 `done(spec)`。只接受首次完成。`debounce_ms` 默认 0，`scroll_keys = false` 关闭来源窗的 `<C-d>` 和 `<C-u>`。控制器提供 `:scroll(delta)` 与 `:destroy()`，保留借入文件及其他读者的视图。

<a name="widgets"></a>

## 7. 数据视图与交互控件

### REQ-WID-01 — 共享渲染内核、异步守卫、状态覆盖与事件

- 多行视图（`table`、`tree`、`help` 速查、`confirm` 主体与自定义窗格）统一构建于共享 Layer 0 `render` 内核之上，产出强类型 `DevonSpan` / `DevonLine` / `DevonDoc` 快照并独立计算文本差异、区间差异与身份差异。无变更渲染必须执行 **0** 次文本写入。单行或仅高亮变更不得触碰无关行、extmark 与命名标记。高频更新按事件循环 tick 至多合并渲染一次（支持 `batch(fn)`）。
- 返回句柄的构造函数在主循环同步执行并立即校验参数；异步数据投递统一经显式请求令牌（`guard:next()` / `is_current(token)`）与 `vim.in_fast_event()` 调度。
- `table`、`tree` 与 `log` 以非破坏性状态覆盖实现 `:set_state("ready" | "loading" | "empty" | "error", msg?: string | DevonFragment[])`，渲染真实文本与语义高亮且不绑定任何项目 ID。
- `table` 与 `tree` 合并去重派发含 `winid` 的 `on_cursor(id | nil, ctx)`，经 `winsaveview()` 保持各窗口光标 ID 与相对滚动偏移，提供 `:get(id)` 和 `:on("cursor", fn) -> unsubscribe`。多选（`toggle_mark`、`marked_ids`、从 1 开始的闭区间 `ids_in_range`、按实时可视选择 `line("v")`/`line(".")` 取得 `ctx.ids`）仍属 `v0.2.0` 候选池。第 2 级的选择来源增加 `source.snapshot(winid?, prior?)` 和支持幂等退订的 `source.observe(fn)`。原动作仍可使用 `id_at` 与 `item_at`。

### REQ-WID-02 — 数据视图（`table`、`tree`、`log`、`kv`）

- **`table` 与 `tree`**共享行与文档引擎，触碰缓冲前拒绝重复 ID。调用方负责排序与过滤，并向 `:render()` 传入有序行或节点。`:get(id)` 读取最新已接受的数据，动作依据已渲染的屏幕行解析。每个窗口保留光标 ID 与视口偏移，同缓冲的视图按最窄可见参与窗口的宽度渲染。表格按 `min_width`、`priority` 与 `flex` 分配列宽。当 `sum(min_width) + separators` 超出可用宽度时，优先隐藏优先级最低的列，并向右侧装饰栏槽位提供 `DevonDim` 高亮的 `+N cols` 提示，空间允许时显示。完整数据仍可经 `:get(id)` 读取。自然列宽受 `width`/`max_width` 限制，盈余按 `flex` 分配，不足时压缩至 `min_width` 后以 `icons.truncate` 截断。树向 `format_node` 传入 `width` 与 `icons`。单元格匹配与 `ctx.col_id` 仍在候选池。
- `tree:update_node(id, patch)` 仅接纳 `label`、`hl`、`columns` 与不透明的 `data`，按已声明的列 ID 整格替换。非法补丁整份拒绝，更新后重算相关祖先汇总。辅助列默认以真实文本右对齐。`depth * indent` 超过净宽 40% 时，每层改用一个空格并隐藏引导线。
- 配置 `on_expand(id, done)` 后，标有 `has_children = true` 且缺少有效列表的节点在有效展开时请求一次。用 `done(children)` 或 `done(nil, err)` 完成。折叠撤销待办，成功数据（含空列表）继续有效。需要使某分支失效时，在完整 `:render()` 中更换该节点的 `load_key`。未提供显式子列表且路径仍展开时立即补取。重排和遥测更新保留其他请求。
- **`log`** 在自有日志首次写入前设局部 `undolevels = -1`，保留调用方出借展示缓冲的撤销历史。跨块拼接半行，经 `flush_ms` 批量刷写，剥离 ANSI 转义码并处理 `\r` 覆盖，同时限制**显示行数（`max_lines`）**、**待刷字节数**与**未换行半行长度**。顶部裁剪按窗口修正读者光标与 `topline`，仅开启 `follow` 且处于末尾时自动滚底，销毁后忽略迟到追加。`:pause()` 暂停同一日志所有读者的流式写入，三项上限继续生效。`:resume()` 一次合并并恢复各读者的位置，返回 `{ unread = n, truncated = boolean }`。未读数包括暂停期间完成但已丢弃的行。重复恢复返回 `{ unread = 0, truncated = false }`。可变文档使用 `render`。
- **`devon.kv.format(items, opts?)`** 纯函数按每项一行返回 `DevonDoc`。`width` 含 `indent`，先为徽标文字和颜色留位再裁剪正文。放不下完整徽标时，`[stale]`、`[unknown]`、`[est]` 分别显示 `S`、`?`、`E`，其他徽标显示 `>`。零宽时每项保留一个空行。

### REQ-WID-03 — 交互控件（`prompt`、`confirm`、`select`、`composer`）

类型化的 `DevonHandle` 与 `DevonConfirmHandle` 提供 `cancel()`、`close()`、`is_open()`、`on(event, fn)` 与 `update(patch)`。两个模态句柄均在清理并恢复适用的焦点后依次派发结果事件与 `"close"`，随后调用一次 `done(...)`。[模态事件签名与顺序](DESIGN.zh-CN.md#layer-2-widgets)

- **`prompt`** 以浮窗或嵌入式窗格（`opts.pane`）打开，同步返回 `DevonHandle`。设置 `filetype = "devon_prompt"`、`b:devon_role` 和 `b:devon_client`。在 `on_lines` 文本锁（`E565`）外合并去重派发 `TextChangedI`、`TextChanged` 和 `TextChangedP`。预填 `default` 时以 `startinsert!` 置光标于行尾，不触发初始 `on_change`。显式映射 `i_<Esc>`、`n_<Esc>`、`n_q` 和 `i_<C-c>`。
  - 将 `<CR>` 视为提交请求。保持缓冲、焦点与插入态直至待处理输入（含同批括号粘贴）应用完毕。期间忽略重复 `<CR>` 并响应取消或所属窗口销毁，随后读取实时行。按 `join_newlines`（默认 `" "`）拼接且保留空白，作废待发 `on_change`，关闭并恢复有效焦点，再调用一次 `done(val | nil)`。
  - 浮动和嵌入提示框独占各自的临时草稿。Devon 在接纳绑定前拒绝其他窗口使用该草稿。清理某个客户端时，须保留其他客户端已接纳的普通可编辑草稿及其编辑权。
  - 补全菜单打开时，`<CR>` 只接受或关闭补全，提交须另按一次。嵌入模式只可接管可见的受管展示窗格，暂停其控件、动作和关闭键，成功归还窗格后才能提交。权属变化时保留接替者并取消提交。
- **`confirm`** 必须指定标题，打开、更改措辞或更换预演时预选取消。保留第 1 级对 `title`、`message`、`confirm_label` 和 `cancel_label` 的更新。第 2 级的 `preview` 使用 `DevonReviewPreview`，含 `review = { id = "A", name = "Route A", version = "v1" }`，借入文件还须提供原 `changedtick`。只有名称、当前预演与选项同时可见且 `arm_delay_ms` 到期后才允许批准。
  - 漂移时调用 `handle:mark_stale(reason?)`，可选的 `on_regenerate(handle, token)` 接收刷新令牌。只有当前的 `handle:update({ preview = spec, enabled = true }, token)` 通过校验才能恢复批准。`handle:update({ enabled = false, reason = message })` 撤销待办。肯定结果冻结 `DevonReview`，在 `done(true)` 内及关闭后可经 `handle:approved()` 读取副本。即使列表已改选其他项，后端也须复核原目标、版本和权限。
  - `cancel_on` 与 `bind` 独立生效。成员以 `:render()` 已接受的数据为准，画面尚未更新时也一样。移除 ID 会使所有绑定原目标的请求永久失效，即使随即重建同一 ID。持续在籍的同 ID 更新仍有效。因祖先折叠而隐藏的节点仅在 `cancel_on_hidden = true` 时触发取消。若外部过滤时需要保留弹窗，仅传后端控制的 `cancel_on`。外部来源须同步报告每次失效，合并通知时须在失效当刻撤销本次请求的令牌。
  - `<CR>` 提交候选选择。清理界面、恢复焦点直至最后一次可重入查询返回期间，持续观察成员和令牌。交付前如遇撤销、来源或所属窗口失效、措辞变更或待更新、无法确认授权，均按取消处理。最终判定与首个结果事件之间不执行外部代码。首个结果事件开始时决定生效。仅持续有效的主动确认得到 `confirm() → close(true) → done(true)`，其余退出均为 `cancel() → close(false) → done(false)`。随后逐项退订外部观察者，各一次。报错时仍完成交付和清理，再传播首错。短语确认可组合 `prompt`。后端必须在执行时重新校验。
- **`select`** 属于 `v0.2.0` 候选池，提供纯键盘操作的控制台局部浮窗选择器（`j`/`k`/`<CR>`/`<Esc>`/`q`）。跳过 `disabled` 项，恰好回调一次 `done(item | nil, idx | nil)` 并恢复有效焦点。
- **`composer`（评审/审批候选扩展包）：** 支持浮窗与嵌入式布局窗格的多行编辑器（保留原生撤销），支持可选纯展示 `context?: DevonFragment[]`，切换窗格或 `VimLeavePre` 同步调用 `on_persist(text)` 而不触发 `done`，正常退出区分 `{ status = "submitted", text = text }`、`{ status = "cancelled" }` 与 `{ status = "closed" }`。

<a name="feedback-integration"></a>

## 8. 宿主集成、进度反馈与能力协商

### REQ-INT-01

- `devon.api_level` 单调累加。`devon.has(feature: string) -> boolean` 与 `devon.require({ api = n, features = { ... } }) -> boolean, string?` 均为纯查询，后者解释失败原因。第 1 级兼容第 0 级，`devon.features.stable` 列出 14 项稳定能力（`render`、`buf`、`guard`、`win`、`layout`、`chrome`、`actions`、`table`、`tree`、`log`、`prompt`、`confirm`、`status`、`health`）。移除稳定能力至少提前一个完整 API 等级通告废弃。2 项实验能力（`testing`、`testing.grid`）允许跨次版本演进。
- 第 2 级保留原有 14 项稳定能力，新增 10 项，共 24 项。新增项为 `preview.follow`、`confirm.preview`、`tree.update_node`、`tree.columns`、`tree.on_expand`、`kv`、`log.pause`、`layout.toggle_zoom`、`layout.root`、`status.native_progress`。2 项实验能力仍单列。[LuaCATS 类型](../lua/devon/types.lua)须与可用方法同步。兼容多个版本时先查等级，再查具体键。缺少跟随能力可沿用自定义详情窗格，缺少确认预演时停用对应操作。

```lua
local ui = require("devon")
local ok, reason = ui.require({ api = 2, features = { "confirm.preview", "kv" } })
if not ok then
  return nil, reason
end
local doc = ui.kv.format({
  { label = "Latency", value = "85ms", badge = { text = "[est]" } },
}, { width = 28, indent = 2 })
```

- 宿主通过幂等的 `devon.setup(opts?)` 设置 `border`、`help_key`、`icons`、`highlights`、`zindex_base`、`notify_sink`、`progress_sink` 和 `on_status_change`。未传的配置沿用原值，传入 `icons` 或 `highlights` 时整项替换。两种加载顺序均在打开或渲染时解析默认值。独立客户端无需 `setup()` 即可按实例覆写 `DevonStyle`。
- 注册全部 21 个语义 `Devon*` 高亮组（至 `v1.0.0` 硬上限 24 个），默认以 `default = true` 链接至标准 Neovim 组并在惰性 `ColorScheme` augroup 内自动重连，支持全部三种 `highlights` 定制形式（链接字符串、属性表、`DevonThemeCtx` 函数）。
- `:checkhealth devon` 分列运行版本、本修订最低要求、目标支持线和固定样本。预发布版和开发版低于同号正式版。低于底线时报错并建议升级，对 `0.11` 正式版另提示可固定的 A 提交。未知构建、达到底线的非正式版及高于目标线的正式版给出警告。两条目标线内的正式版均报告正常，包括矩阵外的 `0.12.6` 和矩阵内的 `0.13.0`。列入矩阵本身不能证明实测通过。
- 完整报告包含零依赖与 `plugin/` 隔离检查、全局 `'winborder'` 和 `'clipboard'`、`api_level`、两类能力、宿主配置，以及当次显式 RGB 缺 `cterm*`、未知高亮键、`ambiwidth=double` 回退或 `"nerd"` 宽度提示。反复查询健康报告和帮助须保留宿主设置。

### REQ-INT-02

- **`notify(text, level?, opts?)`** 无键时委托 `notify_sink` 或当前 `vim.notify`。有键时同步更新进程内共享进度，最近更新的排在最前。用 `alpha:build` 和 `beta:build` 等不同键区分客户端。完整键相同会替换当前条目，即使 `source` 不同。关闭窗格、退订和 `close_all()` 均不清除进度。进程退出后不恢复进度。
- 宿主回调在主循环投递。每次仍有效的发布向可选的 `progress_sink(item)` 和 `status_items()` 提供独立快照，两者的 `updated_at` 一致（发布时的单调时钟整数毫秒），同毫秒按发布先后排序。保留可选的 `title`、`source`、`status` 与 `percent`。运行中须区分未知（`nil`）、`0` 和 `100`。仅 `done = true` 或状态 `success`、`failed`、`cancel` 表示完成。
- 当前 `WARN+` 终态项仍转发给通知接收方。仅终态项按 `clear_after_ms` 过期（默认 `3000` 毫秒，`0` 表示投递后移除）。延迟回调和过期均按键与代次校验。过期不调用任何接收方。变更或过期触发 `User DevonStatus`，`on_status_change` 回调间隔至少 `100` 毫秒。
- 宿主用 `setup({ progress_sink = "native" })` 显式启用单向原生进度，传函数替换适配器，传 `false` 清除接收方。健康报告以 `progress_sink: native` 表示已启用。仅在原生显示端，缺省、空串或保留值 `"nvim"` 的来源映射为 `"devon"`，未完成任务默认 `"running"`。仅有 `done = true` 时撤下旧显示，不推断成功。显示撤销不决定业务结果。同一任务复用私有消息 ID。清理未获确认时，下次相关发布或显式配置先重试清理，再创建新显示。
- **`status(opts?) -> string`** 与 **`status_items() -> DevonStatusItem[]`** 均为纯读取。后者按 MRU 顺序返回独立快照（空闲时为 `{}`）。`status()` 将换行替换为空格，将最新文本与 `(+N)` 计数裁剪至 `max_width` 显示格（默认 `48`），不自动追加 `percent`。空闲或宽度非正时返回 `""`。状态栏表达式直接返回原串。拼接格式串时，设 `escape_statusline = true`，在裁剪后将 `%` 转义为 `%%` 一次。两种用法均原样显示 `50%`。状态栏由宿主控制。

<a name="verification"></a>

## 9. 验证与质量门禁

### REQ-VER-01

对[阶段 B 的固定样本](#core-boundaries)（`0.12.0`、`0.12.7` 和 `0.13.0`）逐版执行四层验证，本地测试使用干净、网络隔离的用户环境。三版均验证普通附着界面下的按键与缩放（`plain`），另测实际附着的 `ui2`（`vim._core.ui2`）与 `cmdheight = 0`。

| 验证层级 | 必选证据 |
| --- | --- |
| 离线无头 | 运行原有 9 套及新增回归，检查 Lua 语法、加载与能力查询、格式化和状态读取的纯度、高亮与 ColorScheme 单次惰性初始化、后调用 `setup()` 的优先级、双窗口同缓冲的独立视图、乱序 `detach(ctx)`、`WinResized` 与 `VimResized`、提示框文本锁安全、确认默认取消与事件顺序、日志上限、状态栏 `%` 及 `:checkhealth devon`。 |
| 实验性网格快照 | 原五组画面与新增 `devon.testing.grid()` 检查分列，覆盖宽字、组合字、控件、装饰栏与恢复。可用区域 `3×3 → 1×1 → 3×3` 往返时同一格正文始终可见，只有首尾显示原边框。区分画面偏差、助手故障和资源清理失败。 |
| 本地 PTY 与 SSH | 本地 PTY 分列原有 22 项、兼容补充 5 项与第 2 级 12 项。覆盖 `mouse = ""` 下的纯键盘操作、同批括号粘贴与 `<CR>`、补全、`i_<C-c>` 与 `<Esc>`、折叠与恢复、宏录制、反向搜索、适用版本的跟随，以及无隐式剪贴板查询的 `yank()`。真实 SSH 会话、终端设置及双向字节数单列。 |
| 宿主与独立客户端集成 | [第 1 级原样例](../tests/fixture_level1_console.lua)逐字保留，与[第 2 级样例](../tests/fixture_level2_console.lua)分别验证独立运行及模拟 `azalea.nvim` 宿主在客户端前、后初始化。每版每套须通过 3/3。验证帮助、主题切换、收日志时输入、清理重试、两种退出顺序和进度独立到期。须在 2 秒内读取本次完整健康报告（含末尾诊断）。真实客户端与宿主联调结果单列。 |

执行**六档分辨率矩阵**，覆盖 `40×12`、`60×20`、`80×24`、`70×55`、`120×40` 和超宽档的两个尺寸（`220×65`、`320×80`），叠加 16 色 `notermguicolors`、`ambiwidth=double`、`"unicode"` 回退与 `"nerd"` 对齐。500 行无变更时文本写入为零。单行和仅高亮更新须保留无关行、标记、extmark 与视图。

实验助手 `testing.with_size()` 在受控的 `80×24 → 90×26 → 80×24` 往返中，静默时不发缩放通知，启用时只发两次完整通知。报错或尺寸被拒时也须恢复尺寸。原页仍存活时恢复被自动夹紧的 `cmdheight`，观察到主动写入或最终值不同则保留改动。屏蔽事件后重写同值与未写入无法区分。单独追踪 Devon 自有资源，检查泄漏、重复工作、空闲重启和迟到投递。

### REQ-VER-02

四层分别报告修订、环境、精确版本与命令、场景数、结论和未验原因。保留失败、正常对照和同条件复测。任务进度与干净的验收检出分开维护。合并请求和合入后的推送均须通过托管检查，分别记录实际检出。本地干净检出的矩阵和合入后 CI 必须在同一个 `main` 最终提交上通过，修订变化时重跑本地验收。[Base UI 与阶段 A 历史结果](ROADMAP.zh-CN.md#v010-exit-criteria)和 B 证据分开保留。

<a name="future-acceptance"></a>

## 10. 里程碑与验收条件

### REQ-NEXT-01 — `v0.2.0` 第 2 级 API

[第 2 级 API](ROADMAP.zh-CN.md#v020)面向 `azalea.nvim` 与 `hoopa-ring.nvim`。用同一修订的公开入口验证全部 [35 组场景](../specs/004-v02-preview-telemetry/quickstart.md#cases)。本地、合并请求、合入后及外部联调结果分别记录。

| 能力与触发条件 | 可观察结果 |
| --- | --- |
| `preview.follow` 首次订阅、选择变化或窗格重挂 | 立即读取当前选择。模型变化后即使画面尚未提交也须作废旧请求。画面提交时核对内容、请求与挂载代次。同 ID 更新、A → B → A、重绘失败、折叠、删除重建均不得交付旧内容。无需再次移动光标即可显示最新有效选择。远程滚动与焦点重定向须保留借入缓冲，作用于当前视图。 |
| `confirm.preview` 输入发生漂移 | 拒绝过期或误投的回复。当前展示可读并且等待结束前保持预选取消。列表改选 B 后，仍仅将获批的 A 送至后端一次。 |
| `tree:update_node` 与 `has_children` 按需展开 | 各节点独立跟踪 `on_expand(id, done)`，迟到响应不得重新打开已折叠分支或写入接替节点。缩进超过可用宽度 40% 时收窄至 1 格并关闭引导线。六档布局下右对齐真实文本列均可搜索复制，选择保持稳定。 |
| 宿主在 `0.12+` 显式启用从 `progress_sink` 到 `nvim_echo` 的单向原生进度适配器 | 定义 `source`、`status` 的显示默认值。对照省略字段与显式传入约定默认值的结果，覆盖 `done = true`，不改写快照。区分未知、零与运行中的 100%，区分取消请求与已取消。任务内复用原生消息 ID，重建任务须换 ID。未启用、显示失败或 ID 无效时仍按原顺序与保留期查询进度。默认状态栏进度与终态告警各自不重复展示。 |
| `layout:toggle_zoom(name?)` 或嵌套三窗格 `root` 变化 | 复用单窗格模式，不预设缩放键。恢复或竖屏重排时按所属页最新空间布局，恢复焦点、按 ID 选中的项目和视口。 |
| 持续输入期间 `log:pause()` 再 `log:resume()` | 暂停期间同时限制显示行数、排队字节和半行长度。恢复后报告截断与未读。 |
| 窄屏与两种歧义字宽下的 `kv.format` | 无副作用地返回有效 UTF-8 文本，徽标文字在配色之外仍清晰可读。 |

### REQ-NEXT-02 — 候选项与稳定版

| 里程碑与进入条件 | 可观察结果 |
| --- | --- |
| [候选池](ROADMAP.zh-CN.md#v020-deliverables)须有具名消费方提交议题并承诺接入 | 晋升项均通过离线与 PTY 验证。标签切换保留窗格身份。多选与原生多光标共存，排序过滤后仍按稳定 ID 操作。固定表头与分区不得误选为数据。列定位与匹配范围遵守实际格宽和 UTF-8 边界。局部 `select` 不改变全局 UI。 |
| [评审与审批工作台](ROADMAP.zh-CN.md#candidate-profile)须有具名消费方提交议题并承诺接入 | 差异刷新后，`decor` 与 `layout:set_root()` 保留共享代码、独立视图、折叠、诊断与用户映射。浮窗与嵌入模式下保存草稿均不触发提交。空提交、主动取消和关闭结果各异。保存会话并完整重启后，用户文件恢复，临时窗格不得变成文件。 |
| [`v1.0.0` 契约冻结](ROADMAP.zh-CN.md#v100-exit-criteria)采用届时支持矩阵 | 复跑第 1 级与第 2 级历史客户端样例，验证增量兼容与一个完整 API 等级的废弃预告期，遵守 20 个模块与 24 个令牌上限。发布可复现的 Linux 延迟基线、macOS 校准、真实 SSH 字节数、锁定版 `azalea.nvim` 以及至少两个独立外部客户端各自有无该宿主的实测结果。 |
