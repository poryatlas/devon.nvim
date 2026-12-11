[English](ROADMAP.md) · **简体中文** · [返回 README](../README.zh-CN.md) · [产品需求](PRD.zh-CN.md) · [架构设计](DESIGN.zh-CN.md)

<a name="roadmap"></a>

# Devon.nvim 路线图

Devon.nvim 是**面向外部工具 Neovim 前端、SSH 安全、零依赖、带版本契约的原生 Lua UI 内核**。本分支在已验证的 `v0.0.x` 底座（`api_level = 0`）上实现了 `v0.1.0` Base UI（`api_level = 1`）。`v0.1.0` 发布标签仍待创建。

本路线图遵循三条治理规则：

1. **具名消费方拉动优先于预测性建设：** 承诺交付项优先服务已明确具名的真实消费方——`poryatlas/azalea.nvim`（`v0.1.0`）与 `poryatlas/Hoopa` 的 `hoopa-ring.nvim`（`v0.2.0` 承诺项）。候选池能力在有具名消费方提交议题并承诺接入前不进入实现。
2. **稳定性分层（`stable` 与 `experimental`）：** 稳定模块与 `devon.features` 项受单调累加 `api_level` 保护，移除前至少提前一整个 API 等级通告废弃；实验性接口（如 `devon.testing` 与 `testing.grid()`）单独标注，可在次版本间自由演进。
3. **硬性体积预算：** 将 `v1.0.0` 公共接口严格控制在 **<= 20 个公共模块** 与 **<= 24 个高亮令牌**（`v0.1.0` 为 21 个规范令牌）以内。

<a name="roadmap-overview"></a>

## 版本总览

| 版本 | 成果 | 下游里程碑对齐 |
| --- | --- | --- |
| [v0.0.x](#v00x) | 预发布底座验证（`api_level = 0`）：Layer 0 `render` 补丁器、三元缓冲所有权、`win`/双窗格 `layout`/`DevonWidget` 挂载、`chrome`/`actions` 及实验性无头 `testing.grid()` 验证。 | 面向写入 `lazy-lock.json` 前的 `azalea.nvim` 未锁定集成分支。 |
| [v0.1.0](#v010) | **本分支已实现。** 冻结 `api_level = 1` 核心底座、21 个 `Devon*` 令牌 + 3 种高亮形态、`"ascii"`/`"unicode"`/`"nerd"` 图标预设、`DevonStyle`/`DevonSize` 夹紧、L0–L5 `chrome` 阶梯 + 焦点提示、双窗格 `orientation` + 迟滞、响应式列分配、核心控件（`table`、`tree`、纯剥离 `log`、防粘贴竞态的 `prompt`、`confirm`）、Layer 3 接口 + 宿主 `progress_sink` 钩子、6 点分辨率矩阵及确定性渲染开销和本地 PTY 门禁。 | 发布后，`poryatlas/azalea.nvim` `v0.1` 可将不可变标签解引用后的提交 SHA 写入 `lazy-lock.json`。 |
| [v0.2.0](#v020) | **后续承诺项。** `preview.follow`、带 `mark_stale` 与刷新令牌的组合预览 `confirm`、`tree:update_node` + 右对齐附加列 + 缩进收窄 + 懒展开 `on_expand`、`kv.format`、`log` `pause()`/`resume()`、`layout:toggle_zoom()`、嵌套 `DevonBox` 竖屏翻转、内置 `0.12+` `progress_sink` 适配器。**候选池（按需拉动）。** `tabs`、多选/`ctx.ids`、`ctx.col_id`、`sticky_header`、`section = true`、`match`、`select`。 | 面向 `poryatlas/Hoopa`（`Hoopa v0.3` 的 `hoopa-ring.nvim`）与 `azalea.nvim` `v0.2+` 前端。 |
| [候选 Profile](#candidate-profile) | 按需拉动的**评审 / 审批 Profile**：浮窗 + 嵌入式 `composer`（`on_persist`、`VimLeavePre`）、extmark `decor` 锚点 + `m'` 导航、`layout:set_root()` 及多窗口 `role = "code"` 差异验证（`:tabnew` + split 以文档配方提供）。 | 仅在有具名评审/审批消费方承诺接入时启动。 |
| [v1.0.0](#v100) | 稳定 `v1` Lua/LuaCATS 契约、废弃策略、验证 `<= 20` 公共模块上限、校准 Linux 耗时基线（附报告 macOS 与 PTY SSH 字节指标）、真实 `azalea.nvim` 锁定与 `>= 2` 独立外部消费方验证。 | 对齐 `azalea.nvim` `v1.0` Base UI 契约冻结。 |
| [Future](#future) | 在[红线边界](#stop-lines)与[协同演进策略](#co-evolution)约束下，按需采纳上游 Neovim 新稳定窗口、extmark、`ui2` 与无障碍能力。 | 以隔离性、模块预算与 SSH 字节开销为准。 |

<a name="v00x"></a>

## v0.0.x — 预发布底座验证（`api_level = 0`）

<a name="v00x-deliverables"></a>

### 交付项

- 初始化 `stylua.toml`、`lua/devon/types.lua` 与覆盖 CI 验证目标 `0.11.0`、`0.12.0`、`0.12.6` 的 `tests/run.sh`。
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

Base UI 实现包含 **18 个核心模块**、仅提供类型的 `types.lua` 与实验性 `testing.lua`。

- 交付 [`:help devon`](../doc/devon.txt)（包含 `vim.g.have_nerd_font` 接线、文件图标 `DevonFragment` 组合、`blend()` 与 `:tabnew` + split 标签页工作区配方）、完整 `lua/devon/types.lua` 以及标注为 `experimental` 的 `devon.testing` 无头快照/网格/fast-event 辅助。
- 冻结 **Layer 0**（`theme`、`style`、`text`、`render`、`buf`、`guard`）：
  - **21 个惰性 `default = true` `Devon*` 令牌**（`v1.0.0` 前硬上限 24），支持全部 3 种 `setup({ highlights })` 形态（链接字符串、带 `cterm*` 健康警告的属性表、`pcall` 包裹的 `DevonThemeCtx` 回调）、默认追踪迟到 `setup()`、按实例令牌重映射（`DevonStyle.highlights`）与单一惰性 `ColorScheme` augroup。
  - **14 槽位图标目录**（上限 20），内置 `"ascii"`（默认）、`"unicode"` 与显式开启的 Nerd Font v3 `"nerd"` 预设（绝不自动探测）、部分覆写、运行期 `strdisplaywidth()` 对齐、`"unicode"` 在 `ambiwidth=double` 自动回落 `"ascii"` 及 `:checkhealth` 宽度提示。
  - **`DevonStyle` 与夹紧 `DevonSize`：** 统一 `title`（`DevonTitle`）、`title_pos`、水平 `padding`（浮窗 `1`、分屏 `0`，无行尾空格、无竖向空行填充）、只读 `vim.o.winborder` 回落链（`实例 > setup() > 非空 vim.o.winborder > "rounded"`）、`role = "code"` 与 `zindex < 100`。
  - 带制表符/控制字节规范化的纯 `text.compile` 与 `text.fit`；公开的 `render.apply` 增量补丁器 + 纯 O(列数) 响应式列宽分配器（`min_width`/`priority`/`flex`、`+N cols`）+ `DevonSelectionSource`；三元缓冲所有权 + `yank()`；请求/取消令牌 + 按 tick 合并。
- 冻结 **Layer 1**（`win`、`layout`、`chrome`、`actions` 及 `devon.popup`/`devon.split`/`devon.help` 门面）：
  - 统一 `win` 引擎在隐藏与缩放时保持 `winid`。双窗格响应式 `float`/`split` 布局支持 `orientation = "auto" | "horizontal" | "vertical" | "single"`、`breakpoints`、`hysteresis = 4`、`layout:on("orientation", fn)` 与带 `detach(ctx?)` 的 `DevonWidget` 挂载协议。`v0.1.0` 传入预留的 `root` 键时会报错。
  - 单一 `VimResized` + `WinResized` 监听器、预期窗口 ID 关闭分离、仅针对 Devon 主动关闭唯一标签页最后一窗的 `E444` 守卫与嵌套模态焦点栈。
  - 单一 `chrome` 归属层，自动映射带框浮窗（`title`/`footer`）与无框浮窗/分屏（`winbar`），落实纯 `chrome.fit` **L0–L5 降级阶梯**、极小屏 **fit rescue** 退框保护、合并 `WinEnter` 焦点提示（绝不触碰 `role = "code"` 的 `winhighlight`）以及仅溢出时显示的位置指示（`%l/%L`/`%P` 或合并底栏计数）。
  - 解耦 `actions`（默认 `nowait = false`、活跃窗口分发、按归属安全还原、`DevonKey`/`DevonMuted`/`DevonDim` 提示样式）+ 多列 `g?` 速查浮窗。
- 交付 **Layer 2 核心控件**（`table`、`tree`、`log`、`prompt`、`confirm`）：
  - 基于共享行列引擎的 `table` 与 `tree` 门面（`:mount`、`:get`、`:on`、`:batch`、`:set_state`、每窗口 `winsaveview()`、响应式列分配、向 `format_node` 透传 `width` 与 `icons`）。
  - 纯剥离多维有界流式 `log`（自有日志 `undolevels = -1`，限制显示 `max_lines` + 待刷字节 + 未换行半行长度，剥离 ANSI 并处理 `\r` 覆盖，按窗口保护阅读位置）。
  - 浮窗 + 可嵌入窗格 `prompt`（`filetype = "devon_prompt"`、等待同批括号粘贴应用的提交请求 `<CR>`、文本锁外 `on_change`、`i_<C-c>`）。
  - 默认取消的 `confirm`（`DevonConfirmHandle`、独立生效的 `cancel_on` 令牌与可选 `bind`）。两个模态句柄均在清理和恢复适用的焦点后派发终止事件，再调用 `done(...)`。`DevonConfirmHandle.mark_stale?` 延至 `v0.2.0`。[控件契约](DESIGN.zh-CN.md#layer-2-widgets)
- 交付 **Layer 3**（`init`、`status`、`health`、实验性 `testing`）：
  - 带合并语义的 `setup()` + 渲染期默认解析 + `progress_sink` 钩子、`api_level = 1`、`features`（14 个稳定与 2 个实验性能力键）、`has()`、`require()`、按客户端隔离的 `close_all(opts?)`、纯只读 `status()`/`status_items()` + 0.12 对齐字段 + `User DevonStatus` 及 `:checkhealth devon`（版本、隔离、缺失 `cterm*`、未知高亮键、`ambiwidth=double` 回落诊断）。
- 发布步骤待完成。以洁净室 MIT 实现发布不可变的 `v0.1.0` 标签（发布后永不替换或删除），供 `poryatlas/azalea.nvim` 将解引用提交 SHA 写入 `lazy-lock.json`。

<a name="v010-exit-criteria"></a>

### 验收条件

本地验收在网络隔离环境（`unshare -rn`）下使用 Neovim `0.11.0`、`0.12.0` 与 `0.12.6`。

| 本地检查 | 结果 |
| --- | --- |
| 离线无头 | 三个版本均通过 `tests/run.sh` 默认 9 个套件，覆盖 6 点分辨率与终端能力矩阵。单独的附着 UI 检查（`tests/test_ui2_driver.lua`）在 `0.12.0` 和 `0.12.6` 上通过 `ui2` + `cmdheight = 0` 验证。 |
| 实验性网格快照 | 三个版本均通过 `tests/test_testing_grid_preview.lua`。 |
| PTY / SSH | 真实本地 Neovim TUI 在每个版本上均通过 `tests/run_pty.py` 的全部 22 个用例。真实 SSH 会话与 SSH 字节指标仍待验证。 |
| 宿主 / 独立客户端 | 三个版本的 level-1 控制台夹具（`tests/test_matrix_host.lua`）均通过独立模式和模拟宿主分别在客户端加载前后调用 `setup()` 的两种模式。真实宿主与外部客户端集成仍待验证。 |

托管 CI 结果仍待确认。

- 在网络隔离 CI 中通过 Neovim `0.11.0`、`0.12.0`、`0.12.6`，并在**两个 `0.12` 版本上通过 `ui2`（`vim._core.ui2`，附着 UI）+ `cmdheight = 0`**。验证模块加载、能力查询、`text.compile`、`text.fit` 与状态读取零副作用、无顶层 `plugin/`、单次惰性高亮与 ColorScheme 初始化、先独立客户端后宿主 `setup()` 覆盖 3 种高亮形态的优先级、StyLua 格式及全套离线契约。
- 通过 **6 点多分辨率与终端能力矩阵**：`40×12`（普通单窗格夹紧为正内径并保留已配置边框、零崩溃；配套受限矩形夹具使带边框内径归零以验收 fit rescue `border -> "none"` + L4/L5 chrome）、`60×20`（单窗格 + 删列 `+N cols`）、`80×24`（经典 SSH 基线）、`70×55`（竖屏 tmux 分屏 -> 竖排方向）、`120×40`（标准双窗格横排）、`220×65` / `320×80`（4K 超宽屏 -> 浮窗夹紧 `max = 180` 居中），叠加 `notermguicolors`（16 色可读）与 `ambiwidth=double` 下的 `"unicode"`（自动回落 ASCII）与 `"nerd"`（运行时等宽组对齐 + `:checkhealth` 提示）。
- 通过**确定性渲染开销与状态保护门禁**：500 行无变更渲染执行 **0** 次文本写入；单行单元格或仅高亮更新不触碰无关行、extmark 与命名标记；有界 `log` 同时约束行数、待刷字节与未换行半行。
- 通过**多窗口、焦点与 PTY 门禁**，覆盖双窗口同缓冲独立视口与乱序 `detach(ctx)`、后台关闭不抢焦点、自定义 `DevonWidget` 详情窗格经历隐藏/显示/缩放/方向切换无损恢复，以及真实本地 PTY 的同批括号粘贴 + `<CR>`、补全菜单 `<CR>`、`i_<C-c>`/`<Esc>`、`mouse = ""` 与无隐式剪贴板查询的 `yank()`。
- 分别以独立无宿主模式（不调 `setup()`）与模拟 `azalea.nvim` 宿主桥接模式（客户端分别在 `setup()` 前后加载）运行同一 level-1 控制台夹具，并在后续版本中保持该夹具零改动通过。

<a name="v020"></a>

## v0.2.0 — 预览控制器、树形遥测与按需候选池（`api_level = 2`）

<a name="v020-deliverables"></a>

### 交付项

**承诺交付项（由 `poryatlas/azalea.nvim` 与 `poryatlas/Hoopa` `hoopa-ring.nvim` 拉动）：**

- 交付可复用的 Layer 1 **`preview.follow`** 控制器（`devon.preview.follow`），支持防抖、代次请求令牌、远程 `<C-d>/<C-u>` 滚动以及不修改选项的只读借入文件缓冲展示。
- 在 **`confirm`**（`has("confirm.preview")`）中组合 `preview`，提供 `handle:mark_stale(reason?)`、`handle:update({ preview?, message?, enabled?, reason? })`、带请求令牌的 `on_regenerate(handle, token)` 与可选 `arm_delay_ms`。
- 扩展 **`tree`**：`tree:update_node(id, patch)`、支持响应式列分配的右对齐真实文本 `columns`、树缩进自动收窄（`depth * indent > 40%` 时缩至 1 格并关闭竖线）以及按节点代次守卫的懒展开 `on_expand(id, done)`。
- 在 Layer 0 `text` 中交付纯格式化器 **`kv.format`**（重导出为 `devon.kv.format`，支持 `width`/`indent` 与文本+颜色双编码 `[stale]`/`[unknown]`/`[est]` 徽标）。
- 扩展 **`log`** 的 `:pause()`/`:resume()` 及未读与截断指示（纯剥离模式；可变流式文档使用 Layer 0 `render`，不由 `log` 承载）。
- 新增 **`layout:toggle_zoom(name?)`**（复用 `single` 模式，不硬编码默认快捷键）与支持竖屏自动翻转的嵌套 `root` / 三窗格布局。
- 交付轻量可选内置 **Neovim `0.12+` `progress_sink` 适配器**，将 `devon.notify` 单向镜像至原生 `nvim_echo({ kind = "progress" })` 并抑制重复显示。
- 增量升级 `api_level` 至 `2`，并通过 `devon.has(...)` / `devon.features` 暴露全部承诺能力。

**候选池（按需拉动：须由具名消费方提交议题承诺接入后方启动，并遵守 `<= 20` 模块预算）：**

- 绑定窗格并接入 `chrome` `left` 槽位的 **`tabs`**。
- 多选（`toggle_mark`、`marked_ids`、`ids_in_range`、实时 Visual `line("v")`/`line(".")` `ctx.ids`）、`ctx.col_id` 单元格级动作、`table` `sticky_header`、可折叠 `section = true` 区块头、单元格 `match?: integer[]`（`DevonMatch`）与控制台局部 **`select`**。

<a name="v020-exit-criteria"></a>

### 验收条件

- 验证 `confirm` 在 `漂移 A -> 刷新 A -> 漂移 B -> 迟到成功 A` 序列下的请求令牌隔离：确认项必须保持禁用直至刷新 B 成功，且执行期权威状态复核由后端保证。
- 验证 `preview.follow` 丢弃过期光标渲染、绝不改动借入文件缓冲的 `modifiable`/`filetype`、支持源窗格远程滚动；验证 `tree:update_node`、右对齐附加列与缩进收窄在 `WinResized`/`VimResized` 及 6 点分辨率矩阵下保持光标稳定与真实文本搜索复制有效。
- 验证 `layout:toggle_zoom()` 无损恢复原方向、`log` `pause()`/`resume()` 在暂停期内存有界、`0.12+` `progress_sink` 适配器无重复展示，以及 `v0.1.0` 夹具零回归。
- 任何从候选池晋升至 `v0.2.x` 的能力均须附带与其契约匹配的离线无头与 PTY 测试。

<a name="candidate-profile"></a>

## 候选 Profile — 评审 / 审批工作台（按需拉动）

本 Profile 取代原预测性的 `v0.3.0` 版本，仅在有具名代码评审或审批工作台消费方承诺接入时启动，且保持在 `<= 20` 公共模块预算之内。独立标签页工作区通过文档配方（`:tabnew` + `mode = "split"`）组合，不再单设 `mode = "tab"` 布局模式。

<a name="candidate-profile-deliverables"></a>

### 交付项

- 同时支持浮窗与嵌入式布局窗格（`opts.pane`）的多行 **`composer`**，保留原生撤销历史，接收纯展示 `context?: DevonFragment[]`，窗格切换与 `VimLeavePre` 同步调用 `on_persist(text)`（绝不触发 `done`），并返回 `{ status = "submitted", text = text }` / `{ status = "cancelled" }` / `{ status = "closed" }`。
- 轻量 **`decor`**（基于 extmark 的借入缓冲锚点 + `m'` 导航辅助）。
- **`layout:set_root(box)`** 运行期布局变体切换（不丢失已挂载控件状态）。
- 在多窗口 `role = "code"` 借入差异窗格上验证 `decor` 与 `set_root()` 协同。

<a name="candidate-profile-exit-criteria"></a>

### 验收条件

- 验证 `composer` 在切换窗格和 `VimLeavePre` 时同步调用 `on_persist` 且不触发 `done`，准确区分空提交（`{ status = "submitted", text = "" }`）、主动取消与未提交关闭，并在嵌入式与浮窗模式下行为一致。
- 验证两个差异窗口同时展示同一借入 `role = "code"` 代码缓冲时，经历 `decor` 挂载/卸载与 `layout:set_root()` 变体切换后完整保留 `diff`、`scrollbind`、用户折叠、诊断与原有映射，默认不绑定 `g?`，且不触碰焦点 `winhighlight`。

<a name="v100"></a>

## v1.0.0 — 稳定契约、预算校准与跨平台验证

<a name="v100-deliverables"></a>

### 交付项

- 冻结 `v1` 公共 Lua API、LuaCATS 类型、21 个 `Devon*` 语义高亮令牌（<= 24 上限）、**<= 20 个公共模块预算**以及正式的**增量兼容与废弃策略**（`api_level` 只增不减；稳定特性移除前须至少提前一整个 API 等级通告；`experimental` 特性单独区隔）。
- 校准并发布可复现的 Linux 耗时基线（500 行无变更渲染、单单元格编辑、仅高亮更新、重排、有界流式日志），同时报告 macOS 校准数据与 PTY SSH 输出字节指标。
- 完成与**真实 `poryatlas/azalea.nvim` 宿主锁定版本**的集成验证（覆盖真实加载顺序、配色方案、补全与状态栏交互），以及至少**两个独立外部消费方**（`poryatlas/Hoopa` 的 `hoopa-ring.nvim` 及另一独立外部消费方）在无宿主与有宿主双模式下的验证。

<a name="v100-exit-criteria"></a>

### 验收条件

- 记录可复现的耗时与 PTY SSH 字节测量结果，附带确切 Neovim 版本（`0.11.x` / `0.12.x`）、操作系统、运行环境与终端场景。
- 通过离线无头（含 6 点分辨率矩阵）、PTY / SSH 及真实宿主 + 多消费方集成套件，对历史 `v0.1.0`–`v0.2.0` 夹具零回归。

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

- **滚动两小版本底线：** 从 **Neovim >= 0.11.0**（`0.11.x` 与 `0.12.x`）起步；当 Neovim `0.13` 发布后，最低版本顺延至 `0.12` 并清理 `0.11` 兼容层。
- **`status` 兼容层退场：** Devon 内部 MRU 进度表（`status.lua`）用于在缺少原生 `Progress` 的 Neovim `0.11` 上提供桥接；当底线升至 `0.12+` 且原生 `nvim_echo({ kind = "progress" })` 与 `Progress` autocmd 覆盖宿主需求后，`0.11` 兼容层进入退场路径。
- **只读尊重 `'winborder'`：** 永不修改 `vim.o.winborder`，自动将用户非空 `vim.o.winborder` 作为宿主 `setup({ border })` 与 `"rounded"` 之间的回落值。
- **Neovim `0.12` `ui2`（`vim._core.ui2`）与 `cmdheight = 0` 就绪：** 自 `v0.1.0` 起在 CI 中保留 `0.12` `ui2`（附着本地 stdio UI）+ `cmdheight = 0` 检查行，确保浮窗层级、提示框 `<CR>` 与动态高度几何持续适配 Neovim 新消息 UI。
- **单一 `chrome` 归属：** 将标题、底栏、焦点提示与溢出计数统一收口至 Layer 1 `chrome`，使未来上游原生浮窗表面演进可在 Layer 1 内部平滑替换而不破坏调用方。[产品需求](PRD.zh-CN.md)
