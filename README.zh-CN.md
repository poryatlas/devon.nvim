<p align="center">
  <img src="assets/banner.png" width="100%" alt="铁哑铃悬浮在卡那兹市得文公司总部上方">
</p>
<h1 align="center"><img src="assets/icon.png" width="72" height="72" align="middle" alt="圆章上的屋顶齿轮与铁哑铃的红眼">&nbsp;Devon.nvim</h1>
<p align="center">
  <strong>面向外部工具 Neovim 前端、SSH 安全、零依赖、带版本契约的原生 Lua UI 内核。</strong>
</p>
<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong> · <a href="#readme-quick-start">快速开始</a><br>
  <a href="docs/PRD.zh-CN.md">产品需求</a> · <a href="docs/DESIGN.zh-CN.md">架构与接口</a> · <a href="docs/ROADMAP.zh-CN.md">路线图</a> · <a href="CONTRIBUTING.zh-CN.md">贡献指南</a> · <a href="LICENSE">MIT 许可证</a>
</p>

`poryatlas/devon.nvim`（`require("devon")`）得名于宝可梦丰缘地区卡那兹市的得文公司（Devon Corporation）——宝可梦领航员、得文观测镜与得文零件的精密制造商。圆章上，铁哑铃从得文公司总部的屋顶后探出头来，露出标志性的红眼。[已发布的 `v0.2.1`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.1)（`api_level = 2`）兼容 [`v0.1.0`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.1.0) Base UI 客户端（`api_level = 1`）。

<a name="readme-quick-start"></a>

## 快速开始

用 [Neovim 0.12.x 或 0.13.x](#readme-platforms)（最低 0.12.0）和 POSIX shell 格式化一条延迟数据，无需安装插件或登录。

将 [v0.2.1 源码包](https://github.com/poryatlas/devon.nvim/archive/refs/tags/v0.2.1.zip)解压到新目录。进入包含 `lua/devon/` 的目录，即可离线运行以下示例。

```sh
nvim --headless -u NONE -i NONE --noplugin -l - <<'LUA'
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local ui = require("devon")
local doc = ui.kv.format({ { label = "Latency", value = "42ms" } })
print(doc.lines[1].text)
LUA
```

Neovim 输出 `Latency: 42ms` 后退出。新增的运行时路径仅对本次进程生效，现有配置保持不变。试用后可删除解压出的副本。

<a name="readme-design"></a>

## 项目设计

1. **精简零依赖原生内核。** 基于 **Neovim >= 0.12.0** 洁净室构建，零第三方运行时依赖，不提供顶层 `plugin/` 目录，并将 `v1.0.0` 公共模块严格控制在 **<= 20 个**以内。`require("devon")`、`devon.has()`、`devon.require()`、纯格式化器 `text.compile`、`text.fit` 与 `kv.format` 以及状态读取接口均无副作用。21 个 `default = true` 的 `Devon*` 高亮组（上限 24）与唯一 `ColorScheme` augroup 仅在首次产生高亮的操作（或 `setup()`）时惰性初始化。
2. **视觉质感、多分辨率适配与 SSH 隔离。** 在 `mouse = ""` 下完整可用且零空闲重绘。支持富样式标题（`DevonTitle`）、三种高亮自定义形态、`"ascii"` / `"unicode"` / 显式开启的 Nerd Font v3 `"nerd"` 图标预设（带运行期 `strdisplaywidth()` 与 `ambiwidth` 处理）、覆盖 `40×12` 至 `320×80` 终端的夹紧 `DevonSize` 尺寸、带迟滞的 `horizontal -> vertical -> single` 方向切换、L0–L5 chrome 降级与焦点提示以及真实文本增量补丁（`render`）。只读尊重 `vim.o.winborder`，绝不覆写 `vim.ui.input` / `vim.ui.select` / `vim.notify`，不绑定 `<leader>` 或遮蔽 `?`（展示窗格默认帮助键 `g?`，动作默认 `nowait = false`），拒绝动画、背景遮罩、`winblend`、滚动条浮窗与每帧重绘 Lua 回调。
3. **面向宿主与独立客户端的版本化单例。** 编辑器宿主（如 `poryatlas/azalea.nvim`）经 `devon.require(...)` 校验能力后调用一次 `devon.setup(...)`；独立工具客户端（如 `poryatlas/Hoopa` 的 `hoopa-ring.nvim`）将 `poryatlas/devon.nvim` 声明为依赖（不做源码内嵌），通过 `DevonStyle` 按实例定制外观，禁止调用 `setup()`，在无宿主与有宿主模式下行为一致。

<a name="readme-usage"></a>

## 宿主与独立客户端集成

如需长期使用，请先备份插件配置和锁文件，再将 `poryatlas/devon.nvim` 添加为依赖。`main` 分支跟踪开发进度。要在 `lazy-lock.json` 中锁定 [`v0.2.1`](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.1)，请使用 `main` 分支和提交 `4cf867648d1e94c5e165c9962f5eead3babe3e5f`。可在已获取标签的仓库中运行 `git rev-parse 'v0.2.1^{commit}'` 核对。

如需回退，请恢复原有配置和锁文件，再根据锁文件还原插件。重启 Neovim，确认已恢复到原提交，或确认运行时路径中已移除本次新增的副本。

如需锁定 `v0.1.0`，请在 `lazy-lock.json` 中使用 `main` 分支上 `v0.1.0` 标签指向的提交 [`edddb3b8d8ca78729a8a92ef063f3004d76e8c21`](https://github.com/poryatlas/devon.nvim/commit/edddb3b8d8ca78729a8a92ef063f3004d76e8c21)。可在已获取标签的 Devon 仓库中运行 `git rev-parse 'v0.1.0^{commit}'` 核对。

编辑器宿主先检查能力，再初始化一次。

```lua
local devon = require("devon")
if devon.require({ api = 1, features = { "status" } }) then
  devon.setup({
    border = "rounded",
    help_key = "g?",
    icons = vim.g.have_nerd_font and "nerd" or "unicode", -- 或 "ascii"（默认）/ 部分覆写表
    highlights = { DevonAccent = "Special" },
    progress_sink = devon.has("status.native_progress") and "native" or nil,
    on_status_change = function() vim.cmd.redrawstatus() end,
  })
end
```

宿主可显式选择原生进度或函数接收方。省略 `progress_sink` 保持原配置，第 2 级可传 `false` 关闭。若原生事件带 `data.devon.scope = "display"`，仅撤下显示，宿主不得据此取消任务。

独立客户端按需查询能力，无需调用 `setup()`。

```lua
local devon = require("devon")
local ok, err = devon.require({ api = 1, features = { "layout", "tree", "table", "status" } })
if not ok then
  vim.notify(err, vim.log.levels.ERROR)
  return
end
devon.notify("Probing endpoints...", vim.log.levels.INFO, { key = "client:probe" })
```

见[宿主与独立客户端集成契约](docs/DESIGN.zh-CN.md#host-integration)与 [`:help devon`](doc/devon.txt)。

<a name="readme-appearance"></a>

## 外观、主题与多分辨率适配

Devon 暴露 **21 个语义 `Devon*` 令牌**（`v1.0.0` 前硬上限 24）、**14 槽位图标目录**（默认 `"ascii"`、`"unicode"` 与显式开启的 Nerd Font v3 `"nerd"`）以及贯通窗口、布局、窗格与模态框的统一 **`DevonStyle`** 混入接口：

```lua
local devon = require("devon")

-- 宿主 setup 支持链接字符串、属性表（含 cterm 回退）与动态主题回调：
devon.setup({
  icons = { preset = "nerd", mark = "◆" }, -- 或 "ascii"（默认）/ "unicode" / "nerd"
  highlights = function(ctx)
    return {
      DevonBorderActive = "DiagnosticInfo", -- 1. 链接字符串
      DevonKey = { fg = "#89b4fa", ctermfg = 12, bold = true }, -- 2. 显式属性 + cterm 回退
      DevonTitleActive = ctx.truecolor and { fg = "#a6e3a1", ctermfg = 10, bold = true } or "Title", -- 3. 感知终端上下文
    }
  end,
})

-- 按实例 DevonStyle 定制（不改全局 setup()，窄屏到 4K 终端自动夹紧）：
local modal = devon.popup.new({
  title = { { " Routes ", "DevonTitleActive" }, { "(12) ", "DevonMuted" } },
  title_pos = "center",
  width = { ratio = 0.85, min = 60, max = 180 },
  height = { ratio = 0.8, min = 16, max = 60 },
  highlights = { DevonBorder = "DiagnosticWarn" }, -- 仅按实例重映射令牌名
})
```

详见[视觉质感、主题与图标需求](docs/PRD.zh-CN.md#visual-appearance)与 [Layer 0 样式和尺寸契约](docs/DESIGN.zh-CN.md#layer-0-core)。

<a name="readme-platforms"></a>

## Neovim 支持与验证

### 支持范围与迁移

**本修订要求 Neovim >= 0.12.0**。Devon 支持 `0.12.x` 和 `0.13.x`。[验证矩阵](docs/PRD.zh-CN.md#verification)固定为 `0.12.0`、`0.12.7`、`0.13.0`，三版均测试普通附着输入和 `ui2` 搭配 `cmdheight = 0`。`0.12.6` 仍在目标线内，已退出固定抽样。缓冲区局部自动命令继续使用 `buffer`。

**使用 `0.11` 时**，请升级到受支持的版本后再安装 `v0.1.0` 或 `v0.2.0`。如需保留 `0.11`，可固定到[阶段 A 验收记录](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863)中的 [`316cf0793f2a32bcbb6b05014eefa8dcf56a957f`](https://github.com/poryatlas/devon.nvim/commit/316cf0793f2a32bcbb6b05014eefa8dcf56a957f)。

运行 `:checkhealth devon` 查看已安装修订的要求。[阶段 B 通过记录](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813)确定了当前支持范围。[Base UI 结果](docs/ROADMAP.zh-CN.md#v010-exit-criteria)与阶段 B 的结果各自对应当时受验的提交。每个发布提交须单独按 [004 验收指南](specs/004-v02-preview-telemetry/quickstart.md#matrix)验证。

**客户端兼容性。** 第 2 级保留第 1 级的 14 个稳定键，新增 10 个，共 24 个。实验键仍为 `testing` 与 `testing.grid`。用 `devon.require({ api = 2, features = { "preview.follow", "kv" } })` 检查所需能力。用 `devon.has("actions")` 检查 `devon.help.attach()`，用 `devon.has("buf")` 检查 `devon.yank()`。缺少跟随时保留原详情，缺少 `confirm.preview` 时停用依赖预演的操作。稳定能力移除前至少提前一个完整 API 等级预告。

**关闭布局。** 展示窗格默认用 `q` 关闭、`g?` 打开帮助。借用代码窗格默认将两键留给编辑器。要恢复原关闭键，在布局上设置 `close_keys = { "q" }`，这会在命中的窗格接管原生 `q` 前缀，包括宏录制。设置 `close_keys = false` 或 `close_keys = {}` 可禁用整个布局的关闭键。单个窗格可设置 `help_key = "g?"` 或 `help_key = false`。原生 `?` 反向搜索保持可用。

**进度与会话。** 两个客户端应使用不同的进程级键，如 `alpha:build` 和 `beta:build`。即使 `source` 不同，同键也会替换旧任务。Devon 保留按最近更新排序的独立快照，仅让完整业务键和代次都匹配的终态过期。普通状态栏表达式直接返回 `devon.status()`。拼接格式串时用 `devon.status({ escape_statusline = true })` 转义一次，确保 `50%` 正确显示。保存会话前，宿主在主循环中为每个待清理的客户端调用 `devon.close_all({ client = "alpha" })`，处理清理错误后再决定是否保存。关闭窗口后，进度仍留在当前进程中。

**提示框草稿。** 提示框关闭时会销毁临时缓冲区。其他窗口不能通过 Devon 绑定该缓冲区。需要保留文本时，请在 `on_change` 或 `done` 回调中保存它。

<a name="readme-architecture"></a>

## 分层架构

`v0.2.0` 加入 `preview.lua`，共 **19 个核心模块**，另有类型文件 `types.lua` 和实验模块 `testing.lua`。`v1.0.0` 的公共模块上限为 20。入口提供 `devon.popup`、`devon.split` 与 `devon.help` 门面。

| 层级 | 模块 | 职责 |
| --- | --- | --- |
| **Layer 0 — 核心层** | `theme`、`style`、`text`、`render`、`buf`、`guard` | 21 个 `Devon*` 令牌（上限 24）+ 3 种高亮形态 + `"ascii"`/`"unicode"`/`"nerd"` 预设、`DevonStyle`/`DevonSize` 夹紧 + 只读 `winborder`（`zindex < 100`）、纯 `text.compile`/`text.fit`/`kv.format`、增量 `DevonDoc` 补丁器 + O(列数) 响应式列分配 + `DevonSelectionSource`、三元缓冲所有权 + `yank()`、请求/取消令牌与 tick 合并。 |
| **Layer 1 — 窗口层** | `win`（`popup`/`split`）、`layout`、`chrome`、`actions`（`help`）、`preview` | 跟随预览、缩放与嵌套布局、 保持 `winid` 的统一 `win` 引擎、多分辨率 `float`/`split` 布局（`orientation` + `hysteresis` 迟滞 + `DevonWidget` 挂载）、单一 `chrome` 归属（L0–L5 阶梯、fit rescue、焦点提示、`%l/%L`）、解耦 `actions` + 多列 `g?` 帮助。 |
| **Layer 2 — 控件层** | `table`、`tree`、`log`、`prompt`、`confirm` | 树遥测与懒展开、暂停日志与确认预演、共享行引擎的稳定 ID `table` 与 `tree`、响应式表格列、纯剥离有界 `log`、防粘贴竞态的浮窗或嵌入式 `prompt`，以及默认取消的 `confirm`。 |
| **Layer 3 — 宿主与反馈** | `init`、`status`、`health`、`testing`（`experimental`） | `setup()`、`api_level = 2`、24 个稳定与 2 个实验性 `features`、`has()`、`require()`、按客户端隔离的 `close_all(opts?)`、纯只读 `status()`/`status_items()` + 宿主 `progress_sink` 钩子 + `User DevonStatus`、`:checkhealth devon`、实验性无头 `testing` / `testing.grid()` 辅助。 |

见[完整架构设计与 LuaCATS 接口契约](docs/DESIGN.zh-CN.md)。

<a name="readme-roadmap"></a>

## 发布里程碑

| 版本 | 重点 |
| --- | --- |
| [v0.0.x](docs/ROADMAP.zh-CN.md#v00x) | 预发布底座验证（`api_level = 0`）：验证 `render`、三元所有权、`win`/双窗格 `layout`/`DevonWidget`、`chrome`/`actions` 及实验性无头 `testing.grid()`。 |
| [v0.1.0](docs/ROADMAP.zh-CN.md#v010) | **已发布。** 冻结 `api_level = 1` 核心底座、21 令牌 + 3 高亮形态、`"ascii"`/`"unicode"`/`"nerd"` 图标、`DevonStyle`/`DevonSize` 夹紧、L0–L5 chrome + 焦点提示、双窗格 `orientation`、核心控件（`table`、`tree`、`log`、`prompt`、`confirm`）、6 点分辨率矩阵及确定性渲染开销和本地 PTY 门禁。 |
| [v0.2.0](docs/ROADMAP.zh-CN.md#v020) | **面向 `azalea.nvim` 与 `hoopa-ring.nvim` 的第 2 级 API。** `preview.follow`、带 `mark_stale` 与刷新令牌的组合预览 `confirm`、`tree:update_node`/右对齐列/缩进收窄/懒展开 `on_expand`、`kv.format`、`log` 暂停/恢复、`layout:toggle_zoom()`、嵌套 `DevonLayoutBox` 及通过 `progress_sink` 显式启用的 `0.12+` 单向原生进度适配器。**候选池（按需拉动）。** `tabs`、多选、`ctx.col_id`、`sticky_header`、区块、`match`、`select`。 |
| [候选 Profile](docs/ROADMAP.zh-CN.md#candidate-profile) | 按需拉动的**评审 / 审批 Profile**：浮窗 + 嵌入式 `composer`、extmark `decor` + `m'`、`layout:set_root()` 及多窗口 `role = "code"` 差异验证（`:tabnew` + split 为文档配方）。 |
| [v1.0.0](docs/ROADMAP.zh-CN.md#v100) | 稳定 `v1` 契约、废弃策略、验证 `<= 20` 模块预算、Linux 耗时基线（附 macOS 与 PTY SSH 字节指标）、真实 `azalea.nvim` 锁定与 `>= 2` 独立消费方验证。 |
| [Future](docs/ROADMAP.zh-CN.md#future) | 在明确[红线边界](docs/ROADMAP.zh-CN.md#stop-lines)与[协同演进策略](docs/ROADMAP.zh-CN.md#co-evolution)内按需采纳上游 Neovim 新稳定 API。 |

<a name="readme-contributing"></a>

## 文档与贡献

- [产品需求](docs/PRD.zh-CN.md) · [English](docs/PRD.md)
- [架构与接口设计](docs/DESIGN.zh-CN.md) · [English](docs/DESIGN.md)
- [路线图](docs/ROADMAP.zh-CN.md) · [English](docs/ROADMAP.md)
- [贡献指南](CONTRIBUTING.zh-CN.md) · [English](CONTRIBUTING.md)
- [安全策略](SECURITY.md) · [仓库协作规范](AGENTS.md)
- [设置或恢复 Git 钩子](CONTRIBUTING.zh-CN.md#contributing-hooks) · [合并请求模板](.github/PULL_REQUEST_TEMPLATE.md)

<a name="readme-license"></a>

## 许可证

代码采用 [MIT 许可证](LICENSE)。Copyright 2026 Pory Atlas。

[横幅和图标](docs/DESIGN.zh-CN.md#naming)是 Pory Atlas 创作的宝可梦同人作品。代码许可不涵盖第三方角色或设计。
