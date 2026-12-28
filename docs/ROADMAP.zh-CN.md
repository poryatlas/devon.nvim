[English](ROADMAP.md) · **简体中文** · [返回 README](../README.zh-CN.md) · [产品需求](PRD.zh-CN.md) · [架构设计](DESIGN.zh-CN.md)

<a name="roadmap"></a>

# Devon.nvim 路线图

Devon.nvim 是**面向外部工具 Neovim 前端、SSH 安全、零依赖、带版本契约的原生 Lua UI 内核**。Base UI（`api_level = 1`）基于已验证的 `v0.0.x` 底座（`api_level = 0`）。[合并请求 #2](https://github.com/poryatlas/devon.nvim/pull/2) 已通过变基合入 `main`。[`v0.1.0`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.1.0) 发布后，[PR #8](https://github.com/poryatlas/devon.nvim/pull/8) 合入的 [`v0.2.0`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.0) 将 API 扩展至第 2 级。[`v0.2.1`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.1) 修复了从终端模式打开提示框时丢失输入的问题，保留第 2 级 API。

本路线图遵循三条治理规则：

1. **具名消费方拉动优先于预测性建设：** 承诺交付项优先服务已明确具名的真实消费方——`poryatlas/azalea.nvim`（`v0.1.0`）与 `poryatlas/Hoopa` 的 `hoopa-ring.nvim`（`v0.2.0` 承诺项）。候选池能力在有具名消费方提交议题并承诺接入前不进入实现。
2. **稳定性分层（`stable` 与 `experimental`）：** 稳定模块与 `devon.features` 项受单调累加 `api_level` 保护，移除前至少提前一整个 API 等级通告废弃；实验性接口（如 `devon.testing` 与 `testing.grid()`）单独标注，可在次版本间自由演进。
3. **硬性体积预算：** 将 `v1.0.0` 公共接口严格控制在 **<= 20 个公共模块** 与 **<= 24 个高亮令牌**（`v0.1.0` 为 21 个规范令牌）以内。

<a name="roadmap-overview"></a>

## 版本总览

| 版本 | 成果 | 下游里程碑对齐 |
| --- | --- | --- |
| [v0.0.x](#v00x) | 预发布底座验证（`api_level = 0`）：Layer 0 `render` 补丁器、三元缓冲所有权、`win`/双窗格 `layout`/`DevonWidget` 挂载、`chrome`/`actions` 及实验性无头 `testing.grid()` 验证。 | 面向写入 `lazy-lock.json` 前的 `azalea.nvim` 未锁定集成分支。 |
| [v0.1.0](#v010) | **已发布。** 冻结 `api_level = 1` 核心底座、21 个 `Devon*` 令牌 + 3 种高亮形态、`"ascii"`/`"unicode"`/`"nerd"` 图标预设、`DevonStyle`/`DevonSize` 夹紧、L0–L5 `chrome` 阶梯 + 焦点提示、双窗格 `orientation` + 迟滞、响应式列分配、核心控件（`table`、`tree`、纯剥离 `log`、防粘贴竞态的 `prompt`、`confirm`）、Layer 3 接口 + 宿主 `progress_sink` 钩子、6 点分辨率矩阵及确定性渲染开销和本地 PTY 门禁。 | `poryatlas/azalea.nvim` 已在 [`lazy-lock.json`](https://github.com/poryatlas/azalea.nvim/blob/be940f75149e4be367e3a0d54a120717058676d0/lazy-lock.json#L3) 中锁定该提交。 |
| [v0.2.0](#v020) | **第 2 级 API。** `preview.follow`、带 `mark_stale` 与刷新令牌的组合预览 `confirm`、`tree:update_node` + 右对齐附加列 + 缩进收窄 + 懒展开 `on_expand`、`kv.format`、`log` `pause()`/`resume()`、`layout:toggle_zoom()`、嵌套 `DevonLayoutBox` 竖屏翻转、内置 `0.12+` `progress_sink` 适配器。**候选池（按需拉动）。** `tabs`、多选/`ctx.ids`、`ctx.col_id`、`sticky_header`、`section = true`、`match`、`select`。 | 面向 `poryatlas/Hoopa`（`Hoopa v0.3` 的 `hoopa-ring.nvim`）与 `azalea.nvim` `v0.2+` 前端。 |
| [候选 Profile](#candidate-profile) | **评审 / 审批 Profile** 包含浮窗 + 嵌入式 `composer`（`on_persist`、`VimLeavePre`）、extmark `decor` 锚点 + `m'` 导航、`layout:set_root()` 及多窗口 `role = "code"` 差异验证（`:tabnew` + split 以文档配方提供）。 | 仅在有具名评审/审批消费方提交议题并承诺接入时启动。 |
| [v1.0.0](#v100) | 稳定 `v1` Lua/LuaCATS 契约、废弃策略、验证 `<= 20` 公共模块上限、校准 Linux 耗时基线（附报告 macOS 与 PTY SSH 字节指标）、真实 `azalea.nvim` 锁定与 `>= 2` 独立外部消费方验证。 | 对齐 `azalea.nvim` `v1.0` Base UI 契约冻结。 |
| [Future](#future) | 在[红线边界](#stop-lines)与[协同演进策略](#co-evolution)约束下，按需采纳上游 Neovim 新稳定窗口、extmark、`ui2` 与无障碍能力。 | 以隔离性、模块预算与 SSH 字节开销为准。 |

<a name="v00x"></a>

## v0.0.x — 预发布底座验证（`api_level = 0`）

<a name="v00x-deliverables"></a>

### 交付项

- 初始化 `stylua.toml`、`lua/devon/types.lua` 与覆盖原始 CI 验证目标 `0.11.0`、`0.12.0`、`0.12.6` 的 `tests/run.sh`。
- 在发布任何不可变 `v0.1.0` 标签前先行验证共享底座：Layer 0 `render`（`DevonSpan`/`DevonLine`/`DevonDoc` + 增量补丁 + `DevonSelectionSource`）、`buf` 三元挂载模式、`guard` 请求/取消令牌、Layer 1 统一 `win` 引擎 + 双窗格 `DevonLayout`/`DevonPane`/`DevonWidget` 挂载协议 + `chrome` 槽位 + `actions` 与 `DevonHandle`。
- 通过调用方自定义详情窗格与未锁定的 `azalea.nvim` 集成分支实战检验人体工学，确保冻结 `api_level = 1` 前消除布局/句柄/控件形状隐患。

<a name="v00x-exit-criteria"></a>

### 验收条件

- 验证 `require("devon")`、`has(unknown)` 与纯 `text.compile`/`text.fit` 零副作用、单次惰性高亮/ColorScheme 初始化，以及迟到宿主 `setup({ highlights = ... })` 更新 Devon 默认链接且保留用户/配色方案覆写。
- 确认 `v0.2.0` 在 `DevonPane` 与 `DevonWidget` 之上增量引入 Layer 1 `preview.follow` 无已知阻塞。
- 验证 `devon.testing` 屏幕单元快照辅助 `testing.grid()` 可在离线无头模式下确定性运行（标注为 `experimental`，不计入 `api_level`）。

<a name="v010"></a>

## v0.1.0 — 冻结核心底座、视觉质感与多分辨率 Base UI（`api_level = 1`）

<a name="v010-deliverables"></a>

### 交付项

Base UI 实现包含 **18 个核心模块**、仅提供类型的 `types.lua` 与实验性 `testing.lua`。 第 1 级拒绝布局的 `root` 以及确认框的 `preview`、`on_regenerate`、`arm_delay_ms`、`enabled` 与 `reason`。[第 2 级 API](#v020)实现了 `toggle_zoom`、`mark_stale` 与 `has_children` 按需展开。

- 交付 [`:help devon`](../doc/devon.txt)（包含 `vim.g.have_nerd_font` 接线、文件图标 `DevonFragment` 组合、`blend()` 与 `:tabnew` + split 标签页工作区配方）、完整 `lua/devon/types.lua` 以及标注为 `experimental` 的 `devon.testing` 无头快照/网格/fast-event 辅助。
- 冻结 **Layer 0**（`theme`、`style`、`text`、`render`、`buf`、`guard`）：
  - **21 个惰性 `default = true` `Devon*` 令牌**（`v1.0.0` 前硬上限 24），支持全部 3 种 `setup({ highlights })` 形态（链接字符串、带 `cterm*` 健康警告的属性表、`pcall` 包裹的 `DevonThemeCtx` 回调）、默认追踪迟到 `setup()`、按实例令牌重映射（`DevonStyle.highlights`）与单一惰性 `ColorScheme` augroup。
  - **14 槽位图标目录**（上限 20），内置 `"ascii"`（默认）、`"unicode"` 与显式开启的 Nerd Font v3 `"nerd"` 预设（绝不自动探测）、部分覆写、运行期 `strdisplaywidth()` 对齐、`"unicode"` 在 `ambiwidth=double` 自动回落 `"ascii"` 及 `:checkhealth` 宽度提示。
  - **`DevonStyle` 与夹紧 `DevonSize`：** 统一 `title`（`DevonTitle`）、`title_pos`、水平 `padding`（浮窗 `1`、分屏 `0`，无行尾空格、无竖向空行填充）、只读 `vim.o.winborder` 回落链（`instance > setup() > non-empty vim.o.winborder > "rounded"`）、`role = "code"` 与 `zindex < 100`。
  - 带制表符/控制字节规范化的纯 `text.compile` 与 `text.fit`；公开的 `render.apply` 增量补丁器 + 纯 O(列数) 响应式列宽分配器（`min_width`/`priority`/`flex`、`+N cols`）+ `DevonSelectionSource`；三元缓冲所有权 + `yank()`；请求/取消令牌 + 按 tick 合并。
- 冻结 **Layer 1**（`win`、`layout`、`chrome`、`actions` 及 `devon.popup`/`devon.split`/`devon.help` 门面）：
  - 统一 `win` 引擎在隐藏与缩放时保持 `winid`。双窗格响应式 `float`/`split` 布局支持 `orientation = "auto" | "horizontal" | "vertical" | "single"`、`breakpoints`、`hysteresis = 4`、`layout:on("orientation", fn)` 与带 `detach(ctx?)` 的 `DevonWidget` 挂载协议。`v0.1.0` 传入预留的 `root` 键时会报错。
  - 单一 `VimResized` + `WinResized` 监听器、预期窗口 ID 关闭分离、仅针对 Devon 主动关闭唯一标签页最后一窗的 `E444` 守卫与嵌套模态焦点栈。
  - 单一 `chrome` 归属层，自动映射带框浮窗（`title`/`footer`）与无框浮窗/分屏（`winbar`），落实纯 `chrome.fit` **L0–L5 降级阶梯**、极小屏 **fit rescue** 退框保护、合并 `WinEnter` 焦点提示（绝不触碰 `role = "code"` 的 `winhighlight`）以及仅溢出时显示的位置指示（`%l/%L`/`%P` 或合并底栏计数）。
  - 解耦 `actions`（默认 `nowait = false`、活跃窗口分发、按归属安全还原、`DevonKey`/`DevonMuted`/`DevonDim` 提示样式）+ 多列 `g?` 速查浮窗。
- 交付 **Layer 2 核心控件**（`table`、`tree`、`log`、`prompt`、`confirm`）：
  - 基于共享行列引擎的 `table` 与 `tree` 门面（`:mount`、`:get`、`:on`、`:batch`、`:set_state`、每窗口 `winsaveview()`、响应式列分配、向 `format_node` 透传 `width` 与 `icons`）。
  - 纯剥离多维有界流式 `log`（自有日志 `undolevels = -1`，限制显示 `max_lines` + 待刷字节 + 未换行半行长度，剥离 ANSI 并处理 `\r` 覆盖，按窗口保护阅读位置）。
  - 清理客户端时保护共享草稿，按窗口归还宿主视口。提示框的临时草稿仅供当前提示框使用。
  - 浮窗 + 可嵌入窗格 `prompt`（`filetype = "devon_prompt"`、等待同批括号粘贴应用的提交请求 `<CR>`、文本锁外 `on_change`、`i_<C-c>`）。
  - 默认取消的 `confirm`（`DevonConfirmHandle`、独立生效的 `cancel_on` 令牌与可选 `bind`）。两个模态句柄均在清理和恢复适用的焦点后派发终止事件，再调用 `done(...)`。`DevonConfirmHandle.mark_stale?` 延至 `v0.2.0`。[控件契约](DESIGN.zh-CN.md#layer-2-widgets)
- 交付 **Layer 3**（`init`、`status`、`health`、实验性 `testing`）：
  - 带合并语义的 `setup()` + 渲染期默认解析 + `progress_sink` 钩子、`api_level = 1`、`features`（14 个稳定与 2 个实验性能力键）、`has()`、`require()`、按客户端隔离的 `close_all(opts?)`、纯只读 `status()`/`status_items()` + 与 0.12 对齐的 `DevonStatusItem` 字段 + `User DevonStatus` 及 `:checkhealth devon`（版本、隔离、缺失 `cterm*`、未知高亮键、`ambiwidth=double` 回落诊断）。
- 以 MIT 许可证发布洁净室实现。保留不可变的 `v0.1.0` 标签，供下游锁定到同一提交。

<a name="v010-exit-criteria"></a>

### 验收条件

**v0.1.0 发布验收。** 不可变标签指向 [`edddb3b8d8ca78729a8a92ef063f3004d76e8c21`](https://github.com/poryatlas/devon.nvim/commit/edddb3b8d8ca78729a8a92ef063f3004d76e8c21)。[PR #6 合并前 CI](https://github.com/poryatlas/devon.nvim/actions/runs/49133528716) 与[合入后 CI](https://github.com/poryatlas/devon.nvim/actions/runs/49136789262) 均通过全部四项作业。[发布说明](https://github.com/poryatlas/devon.nvim/releases/tag/v0.1.0) 单列标签对应提交的离线复验结果，包含为宿主接入补测的 `0.12.6`。

**历史验收。** Base UI 原始本地验收在网络隔离环境（`unshare -rn`）下使用 Neovim `0.11.0`、`0.12.0` 与 `0.12.6`。

| 本地检查 | 结果 |
| --- | --- |
| 离线无头 | 三个版本均通过 `tests/run.sh` 默认 9 个套件，覆盖 6 点分辨率与终端能力矩阵。单独的附着 UI 检查（`tests/test_ui2_driver.lua`）在 `0.12.0` 和 `0.12.6` 上通过 `ui2` + `cmdheight = 0` 验证。 |
| 实验性网格快照 | 三个版本均通过 `tests/test_testing_grid_preview.lua`。 |
| PTY / SSH | 真实本地 Neovim TUI 在每个版本上均通过 `tests/run_pty.py` 的全部 22 个用例。真实 SSH 会话与 SSH 字节指标仍待验证。 |
| 宿主 / 独立客户端 | 三个版本的 level-1 控制台夹具（`tests/test_matrix_host.lua`）均通过独立模式和模拟宿主分别在客户端加载前后调用 `setup()` 的两种模式。真实宿主与外部客户端集成仍待验证。 |

[托管 CI](https://github.com/poryatlas/devon.nvim/actions/runs/48902305405) 已在 `78bba658f044a5e92e723da65f62178da1071ff2` 上通过上述三版验证。[五版过渡阶段](#co-evolution)另在 [`316cf0793f2a32bcbb6b05014eefa8dcf56a957f`](https://github.com/poryatlas/devon.nvim/commit/316cf0793f2a32bcbb6b05014eefa8dcf56a957f) 通过本地与托管验证，见[阶段 A 验收结论](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863)。

- 运行全套离线契约与 StyLua 检查。验证模块加载、能力查询、`text.compile`、`text.fit` 与状态读取零副作用，无顶层 `plugin/`，高亮与 `ColorScheme` 仅惰性初始化一次，并验证迟到的宿主 `setup()` 对三种高亮形态的优先级。
- 通过 **6 点多分辨率与终端能力矩阵**：`40×12`（普通单窗格夹紧为正内径并保留已配置边框、零崩溃；配套受限矩形夹具使带边框内径降至 `0`以验收 fit rescue `border -> "none"` + L4/L5 chrome）、`60×20`（单窗格 + 删列 `+N cols`）、`80×24`（经典 SSH 基线）、`70×55`（竖屏 tmux 分屏 -> 竖排方向）、`120×40`（标准双窗格横排）、`220×65` / `320×80`（4K 超宽屏 -> 浮窗夹紧 `max = 180` 居中），叠加 `notermguicolors`（16 色可读）与 `ambiwidth=double` 下的 `"unicode"`（自动回落 ASCII）与 `"nerd"`（运行时等宽组对齐 + `:checkhealth` 提示）。
- 通过**确定性渲染开销与状态保护门禁**：500 行无变更渲染执行 **0** 次文本写入；单行单元格或仅高亮更新不触碰无关行、extmark 与命名标记；有界 `log` 同时约束行数、待刷字节与未换行半行。
- 通过**多窗口、焦点与 PTY 门禁**，覆盖双窗口同缓冲独立视口与乱序 `detach(ctx)`、后台关闭不抢焦点、自定义 `DevonWidget` 详情窗格经历隐藏/显示/缩放/方向切换无损恢复，以及真实本地 PTY 的同批括号粘贴 + `<CR>`、补全菜单 `<CR>`、`i_<C-c>`/`<Esc>`、`mouse = ""` 与无隐式剪贴板查询的 `yank()`。
- 分别以独立无宿主模式（不调 `setup()`）与模拟 `azalea.nvim` 宿主桥接模式（客户端分别在 `setup()` 前后加载）运行同一 level-1 控制台夹具，并在后续版本中保持该夹具零改动通过。

<a name="v020"></a>

## v0.2.0 — 预览控制器、树形遥测与按需候选池（`api_level = 2`）

<a name="v020-deliverables"></a>

### 交付项

**面向 `poryatlas/azalea.nvim` 与 `poryatlas/Hoopa` 的 `hoopa-ring.nvim` 提供第 2 级 API。** 新增 `preview.lua` 后共有 19 个核心模块，仅含类型的 `types.lua` 和实验性 `testing.lua` 单列。沿用原有 21 个语义高亮。

- `devon.preview.follow` 观察表格或树的选择来源，显示 `lines`、`doc` 或已加载的 `bufnr` 前核验提交快照、请求与挂载。可从来源窗按 `<C-d>`、`<C-u>` 滚动，借入文件保持原样。
- `confirm.preview` 接纳含目标与版本的 `DevonReviewPreview`，借入文件时另须提供 `changedtick`。通过 `handle:mark_stale(reason?)`、`on_regenerate(handle, token)` 和 `handle:update({ preview = spec, enabled = true }, token)` 刷新。当前预演可读后才开始计算 `arm_delay_ms`。执行前复核 `handle:approved()` 返回的 `DevonReview`。
- `tree:update_node(id, patch)` 按 ID 更新标签、高亮、遥测单元格和业务数据。辅助列默认右对齐。缩进超过净宽 40% 时每层收窄至 1 格并隐藏引导线。折叠保留 `on_expand(id, done)` 成功加载的结果，整树刷新时更换 `load_key` 可使该分支失效。
- Layer 0 `text` 中的纯函数 `devon.kv.format` 在含 `indent` 的 `width` 内先为徽标文字和颜色留位。仅余一格时，`[stale]`、`[unknown]`、`[est]` 分别显示 `S`、`?`、`E`，放不全的自定义徽标显示 `>`。
- `log:pause()` 对所有读者暂停流式写入，保留各项容量限制。`log:resume()` 返回 `{ unread = n, truncated = boolean }`，保持每位读者的位置。可变文档使用 `render`。
- `layout:toggle_zoom(name?)` 复用单窗格模式，无默认键。支持最多三个平铺窗格，或在 `root` 传入嵌套的 `DevonLayoutBox`。竖屏重排后按当前尺寸还原。
- 宿主选择 `progress_sink = "native"` 后，带键进度经 `nvim_echo` 单向显示。传函数替换适配器，传 `false` 关闭接收方。仅任务所有者决定任务何时结束。
- `api_level = 2` 兼容第 0、1 级的合法请求，原有 14 项稳定能力新增 10 项，共 24 项稳定、2 项实验。用 `devon.has` 或 `devon.require` 查询具体键名。新增键为 `preview.follow`、`confirm.preview`、`tree.update_node`、`tree.columns`、`tree.on_expand`、`kv`、`log.pause`、`layout.toggle_zoom`、`layout.root`、`status.native_progress`。

**候选池**仅在具名消费方提交议题并承诺接入后启动，遵守 `<= 20` 个公共模块预算。

- 绑定窗格并接入 `chrome` `left` 槽位的 **`tabs`**。
- 多选（`toggle_mark`、`marked_ids`、`ids_in_range`、实时 Visual `line("v")`/`line(".")` `ctx.ids`）、`ctx.col_id` 单元格级动作、`table` `sticky_header`、可折叠 `section = true` 区块头、单元格 `match?: integer[]`（`DevonMatch`）与控制台局部 **`select`**。

<a name="v020-exit-criteria"></a>

### 验收条件

[T050](../specs/004-v02-preview-telemetry/tasks.md#t050) 记录了 [PR #8](https://github.com/poryatlas/devon.nvim/pull/8) 合入后对 `5b5bad7` 的验收。标签对应提交的验收见[发布说明](https://github.com/poryatlas/devon.nvim/releases)。

通过同一修订的公开 API 验证 [35 组场景](../specs/004-v02-preview-telemetry/quickstart.md#cases)。每个固定版本分别运行[逐字保留的第 1 级客户端](../tests/fixture_level1_console.lua)与[第 2 级客户端](../tests/fixture_level2_console.lua)。每套在独立、宿主先、客户端先三种顺序均须通过 3/3。缺跟随时保留自定义详情，缺预演时禁用依赖预演的变更。检查两种退出顺序和各自的进度过期。本地、合并请求、合入后和真实客户端结果分列。

| 承诺项 | 验收操作与预期结果 |
| --- | --- |
| `preview.follow` | 首次订阅与窗格重挂时主动读取当前选择。模型更新时即作废旧请求，覆盖同 ID 内容变化和画面尚未提交的情况。画面提交后核对内容、请求令牌与挂载代次，无需再次移动光标即可显示当前选择。A → B → A、重绘失败、删除重建、焦点重定向与迟到响应均不得交付旧内容。从源窗格远程滚动时保留借用文件的文本、`modifiable` 与 `filetype`。 |
| `confirm` | 开始刷新 A，再触发漂移 B 并启动刷新 B，随后收到 A 的迟到成功。刷新期间持续禁用确认，直至 B 成功且可选延迟结束。重置为取消，执行时由后端复核。 |
| `tree` | 展开两个节点，将其中一个折叠后删除重建。迟到的 `on_expand` 结果不能重开已折叠节点、填充重建节点或使另一节点失效。在 `WinResized`、`VimResized` 与六档布局下，`tree:update_node` 按 ID 保留选择。缩进超过可用宽度 40% 时缩至一格并隐藏引导线，右对齐列仍为可搜索复制的真实文本。 |
| 缩放与嵌套 | 调用 `layout:toggle_zoom()` 后调整所属标签页尺寸，验证嵌套三窗格在竖屏下翻转为竖排。还原时按最新可用空间布局，仍能容纳时恢复原方向，保留焦点窗格、选中 ID 和各窗口视口。 |
| `log` | 在 `pause()` 期间逐项触发溢出。显示行数、排队字节及未换行片段均有界。`resume()` 报告未读与截断情况。 |
| `kv.format` | 分别在两种 `ambiwidth` 设置下用宽字符和组合字符验证窄屏排版。保留 UTF-8 边界和带颜色的可读徽标文字，确认零副作用。 |

**Neovim `0.12+` 原生进度**

- 仅宿主显式启用后才显示原生进度。缺省、空串或保留值 `"nvim"` 的来源显示为 `"devon"`，未完成任务默认 `"running"`。仅有 `done = true` 时撤下旧显示，不推断成功。保留第 1 级快照。
- 区分 `percent` 缺省（未知）与显式 `0`。进度达到 100% 的 `running` 任务仍处于活动状态。原生取消请求也不改变该状态，直到任务方报告 `cancel` 等终态。
- 同一任务连续更新复用消息 ID，新任务复用业务键时换用新 ID。分别验证适配器未启用、显示失败与返回无效 ID 三种情况。`status()` 与 `status_items()` 仍遵守第 1 级顺序与过期规则。验证默认状态栏不重复显示同一进度，每条终态 `WARN+` 通知只送达一次。

**候选池**

每项晋升的能力均须通过离线无头与 PTY 测试。

- 切换 `tabs` 并换绑窗口，当前标签及动作跟随窗格。多选须与原生多光标共存。排序过滤后，标记和 Visual 操作按业务 ID 定位，跳过固定表头与分区标题。
- 在不同实际字宽下，`ctx.col_id` 命中显示列，`DevonMatch` 范围仅覆盖目标 UTF-8 字节。控制台局部 `select` 跳过禁用项，只完成一次，保留 `vim.ui.select` 和全局映射。

<a name="candidate-profile"></a>

## 候选 Profile — 评审 / 审批工作台（按需拉动）

具名评审或审批消费方须提交议题并承诺接入，方可启动本候选方案。该方案未排入 `v0.3.0`，受 `<= 20` 个公共模块预算约束。独立标签页使用文档中的 `:tabnew` + `mode = "split"` 配方。

<a name="candidate-profile-deliverables"></a>

### 交付项

- 同时支持浮窗与嵌入式布局窗格（`opts.pane`）的多行 **`composer`**，保留原生撤销历史，接收纯展示 `context?: DevonFragment[]`，窗格切换与 `VimLeavePre` 同步调用 `on_persist(text)`（绝不触发 `done`），并返回 `{ status = "submitted", text = text }` / `{ status = "cancelled" }` / `{ status = "closed" }`。
- 轻量 **`decor`**（基于 extmark 的借入缓冲锚点 + `m'` 导航辅助）。
- **`layout:set_root(box)`** 运行期布局变体切换（不丢失已挂载控件状态）。
- 在多窗口 `role = "code"` 借入差异窗格上验证 `decor` 与 `set_root()` 协同。

<a name="candidate-profile-exit-criteria"></a>

### 验收条件

- 分别以浮窗和嵌入窗格运行 `composer`。检查原生撤销，切换窗格及 `VimLeavePre` 时须同步调用 `on_persist`，不提交也不触发 `done`。空提交（`{ status = "submitted", text = "" }`）、主动取消与关闭须返回不同结果。
- 在 `DiffUpdated` 结束后先复核请求、标签页、窗口与缓冲区，再调用 `layout:set_root()`。过期请求不改变布局，有效切换保留已挂载控件状态。在共享借用 `role = "code"` 缓冲区的两个差异窗口中验证 `decor` 锚点与 `m'` 导航。挂载、切换及卸载须保留文本、撤销、`diff`、`scrollbind`、折叠、诊断、映射和 `winhighlight`。默认保留 `q` 和 `g?`。
- 宿主在保存会话前清理该客户端。重启 Neovim 并重新加载会话，验证用户文件重新打开，临时窗格不会作为文件恢复，已保存草稿仍可读取且未提交。

<a name="v100"></a>

## v1.0.0 — 稳定契约、预算校准与跨平台验证

<a name="v100-deliverables"></a>

### 交付项

- 冻结 `v1` 公共 Lua API、LuaCATS 类型、21 个 `Devon*` 语义高亮令牌（<= 24 上限）、**<= 20 个公共模块预算**以及正式的**增量兼容与废弃策略**（`api_level` 只增不减；稳定特性移除前须至少提前一整个 API 等级通告；`experimental` 特性单独区隔）。
- 校准并发布可复现的 Linux 耗时基线（500 行无变更渲染、单单元格编辑、仅高亮更新、重排、有界流式日志），同时报告 macOS 校准数据与 PTY SSH 输出字节指标。
- 完成与**真实 `poryatlas/azalea.nvim` 宿主锁定版本**的集成验证（覆盖真实加载顺序、配色方案、补全与状态栏交互），以及至少**两个独立外部消费方**（`poryatlas/Hoopa` 的 `hoopa-ring.nvim` 及另一独立外部消费方）在无宿主与有宿主双模式下的验证。

<a name="v100-exit-criteria"></a>

### 验收条件

- 使用发布时生效的支持矩阵，通过含六档布局的离线无头检查、本地 PTY 测试与真实 SSH 测试，单列实验性网格快照结果。在下一 API 等级原样跑通 `v0.1.0` 与 `v0.2.0` 客户端夹具，核对能力查询、移除前至少一个完整 API 等级的废弃通告及模块与高亮数量。
- 发布五类负载可复现的 Linux 基线和 macOS 校准结果。真实 SSH 上下行字节与本地 PTY 输出分别记录，附确切 Neovim 版本、操作系统、运行环境、终端设置与命令。
- `hoopa-ring.nvim` 与至少另一个独立外部客户端均须在独立运行和接入真实锁定版 `azalea.nvim` 两种模式下通过集成测试。逐模式记录修订、加载顺序、配色方案、补全和状态栏交互结果。

<a name="future"></a>

## Future — 上游 Neovim 演进

<a name="future-deliverables"></a>

### 交付项

- 在受支持发布线稳定后，按需采纳上游 Neovim 新窗口、extmark、`ui2` 与无障碍能力，同时保持公共接口极简与增量兼容。

<a name="future-exit-criteria"></a>

### 验收条件

- 任何新增能力均须遵守零外部运行时依赖、零全局 UI 劫持、洁净室 MIT 许可、`<= 20` 公共模块纪律与向后兼容的 `api_level` / `has()` / `require()` 检查。

<a name="stop-lines"></a>

## 红线边界（明确不做）

Devon.nvim 拒绝破坏 SSH 字节克制、16 色可读性或内核体积纪律的特性：

- **不做全能插件套件：** 不做模糊选择器框架、浮动通知弹窗 UI、终端窗格管理器（含 `buftype = "terminal"` / `nvim_open_term` 日志模式）、`oil.nvim` 风格可编辑缓冲变更引擎、对话 UI 框架，也不在 `log` 内做可变历史重写（可变流式文档使用 Layer 0 `render`）。
- **不做 CSS 或模板引擎：** 不引入 CSS/Flexbox/响应式 DSL、格式字符串模板语言或响应式虚拟 DOM / 信号存储。
- **不做高开销或脆弱视觉噱头：** 不做动画与旋转加载定时器、背景遮罩窗口、`winblend` 透明、独立滚动条浮窗、竖向空行填充、每帧重绘 Lua 回调（`winbar` 内 `%{%v:lua...%}` 或 Lua `statuscolumn`）、纯背景色胶囊徽标、内置颜色 `blend()` 工具、Nerd Font 自动探测或内置文件类型图标库（显式开启的 `"nerd"` 仅覆盖 Devon 自身的 14 个 UI 装饰槽位，文件/领域图标经 `DevonFragment[]` 组合），且 `v1.0.0` 前 `Devon*` 高亮令牌绝不超过 24 个。

<a name="co-evolution"></a>

## Neovim 协同演进与退场策略

**阶段 B 要求 Neovim >= 0.12.0**，目标支持线为 `0.12.x` 和 `0.13.x` 的正式版。`0.12.6` 退出固定抽样，仍在目标线内。[迁移说明](../README.zh-CN.md#readme-platforms)介绍如何按修订查找交付记录。实测结论仅适用于受验提交。

| 阶段 | 固定样本（均验证普通附着输入 `plain`） | 实际附着 `ui2` 与 `cmdheight = 0` |
| --- | --- | --- |
| A · 已验收 | `0.11.0`、`0.12.0`、`0.12.6`、`0.12.7`、`0.13.0` | 三个 `0.12` 版本及 `0.13.0` |
| B · 本修订 | `0.12.0`、`0.12.7`、`0.13.0` | 全部三个版本 |

- **阶段 A** 从 `0.11.0` 起覆盖 `0.11.x` 和 `0.12.x`，在原三版基础上增加 `0.12.7` 和 `0.13.0`。其中仅 `0.13.0` 在 A 的目标线外。[已验收修订](#v010-exit-criteria)在五版上均通过 Base UI 验收与新增回归，包括 `0.11.0` 的普通附着输入与缩放检查。
- **治理修订**通过 [PR #4](https://github.com/poryatlas/devon.nvim/pull/4) 合入 `main` 后生效，合入提交 [`13f2036deed0e46f2f28cc4a45df97d288326bbf`](https://github.com/poryatlas/devon.nvim/commit/13f2036deed0e46f2f28cc4a45df97d288326bbf) 已核实为 B 独立分支的基点。[宪法](../.specify/memory/constitution.md#governance)从 `1.0.2` 修订至 `2.0.0`，上游发版不再自动触发底线变更或第 1 级进度存储退役。
- **阶段 B** 仅可退役已证实只服务于 `0.11` 的适配。保留 `0.12.0` 所需的 `buffer` 写法、分屏缩放、目标标签页测量和命名标记恢复。保留 `status.lua` 的第 1 级进度契约，包括最近更新优先、独立快照及按完整业务键和代次过期。
- **验收**要求两个阶段分别提交[四层结果](../CONTRIBUTING.zh-CN.md#contributing-verification)。每个固定样本均须运行 Base UI 验收和新增回归，验证普通附着界面下的按键和缩放。每个适用版本还须在附着 `ui2` 下验证浮窗层级、提示框 `<CR>` 与几何尺寸。合并请求和合入后 CI 均须通过，逐次记录实际检出。本地干净检出的矩阵和合入后 CI 必须在同一个 `main` 最终提交上通过，修订变化时重跑本地验收。
- **正式支持线**已按[交付契约](../specs/003-neovim-013-compatibility/contracts/qualification.md#交付记录与支持生效)切换。获授权维护者发布的[阶段 B 验收记录](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813)对应 `30edc95`。沿用该支持范围的每个发布提交均须单独验收。
- 展示窗格默认使用 `q` 和 `g?`，借用代码窗格默认将两键留给编辑器。显式设置 `close_keys = { "q" }` 可恢复关闭快捷键，将 `close_keys` 设为 `false` 或 `{}` 可禁用关闭键。
- 保持 `vim.o.winborder` 只读，非空时在宿主 `setup({ border })` 与 `"rounded"` 之间作为回落值。原生 UI 演进时，仍由 Layer 1 `chrome` 统一管理标题、底栏、焦点提示与溢出计数。[产品需求](PRD.zh-CN.md)
