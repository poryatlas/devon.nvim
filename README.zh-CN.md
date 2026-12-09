<p align="center">
  <img src="assets/icon.png" width="72" height="72" alt="得文公司总部">
</p>
<h1 align="center">Devon.nvim</h1>
<p align="center">
  <strong>面向外部工具 Neovim 前端、SSH 安全、零依赖、带版本契约的原生 Lua UI 内核。</strong>
</p>
<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong><br>
  <a href="docs/PRD.zh-CN.md">产品需求</a> · <a href="docs/DESIGN.zh-CN.md">架构与接口</a> · <a href="docs/ROADMAP.zh-CN.md">路线图</a> · <a href="CONTRIBUTING.zh-CN.md">贡献指南</a> · <a href="LICENSE">MIT 许可证</a>
</p>

`poryatlas/devon.nvim`（`require("devon")`）得名于宝可梦丰缘地区卡那兹市的得文公司（Devon Corporation）——宝可梦领航员、得文观测镜与得文零件的精密制造商。图标描绘了得文公司总部与探头的铁哑铃。当前已完成并验证 `v0.0.x`（`api_level = 0`）预发布底座，正准备推进 `v0.1.0`（`api_level = 1`）Layer 2 控件实现。

<a name="readme-design"></a>

## 项目设计

1. **精简零依赖原生内核。** 基于 **Neovim >= 0.11.0** 洁净室构建，零第三方运行时依赖，不提供顶层 `plugin/` 目录，并将 `v1.0.0` 公共模块严格控制在 **<= 20 个**以内。`require("devon")`、`devon.has()` 与纯格式化器（`text.compile`、`text.fit`、`kv.format`）零副作用；21 个 `default = true` 的 `Devon*` 高亮组（上限 24）与唯一 `ColorScheme` augroup 仅在首次产生高亮的操作（或 `setup()`）时惰性初始化。
2. **视觉质感、多分辨率适配与 SSH 隔离。** 在 `mouse = ""` 下完整可用且零空闲重绘。支持富样式标题（`DevonTitle`）、三种高亮自定义形态、`"ascii"` / `"unicode"` / 显式开启的 Nerd Font v3 `"nerd"` 图标预设（带运行期 `strdisplaywidth()` 与 `ambiwidth` 处理）、覆盖 `40×12` 至 `320×80` 终端的夹紧 `DevonSize` 尺寸、带迟滞的 `horizontal -> vertical -> single` 方向切换、L0–L5 chrome 降级与焦点提示以及真实文本增量补丁（`render`）。只读尊重 `vim.o.winborder`，绝不覆写 `vim.ui.input` / `vim.ui.select` / `vim.notify`，不绑定 `<leader>` 或遮蔽 `?`（默认帮助键 `g?`，动作默认 `nowait = false`），拒绝动画、背景遮罩、`winblend`、滚动条浮窗与每帧重绘 Lua 回调。
3. **面向宿主与独立客户端的版本化单例。** 编辑器宿主（如 `poryatlas/azalea.nvim`）经 `devon.require(...)` 校验能力后调用一次 `devon.setup(...)`；独立工具客户端（如 `poryatlas/Hoopa` 的 `hoopa-ring.nvim`）将 `poryatlas/devon.nvim` 声明为依赖（不做源码内嵌），通过 `DevonStyle` 按实例定制外观，禁止调用 `setup()`，在无宿主与有宿主模式下行为一致。

<a name="readme-usage"></a>

## 计划中的集成方式

编辑器宿主（先检查能力，再初始化调用一次）：

```lua
local devon = require("devon")
if devon.require({ api = 1, features = { "status" } }) then
  devon.setup({
    border = "rounded",
    help_key = "g?",
    icons = vim.g.have_nerd_font and "nerd" or "unicode", -- 或 "ascii"（默认）/ 部分覆写表
    highlights = host_theme_links,
    on_status_change = redraw_statusline,
  })
end
```

独立工具客户端（零宿主耦合，禁止调用 `setup()`）：

```lua
local devon = require("devon")
local ok, err = devon.require({ api = 1, features = { "layout", "tree", "table", "status" } })
if not ok then
  vim.notify(err, vim.log.levels.ERROR)
  return
end
devon.notify("Probing endpoints...", vim.log.levels.INFO, { key = "client:probe" })
```

见[宿主与独立客户端集成契约](docs/DESIGN.zh-CN.md#host-integration)。

<a name="readme-appearance"></a>

## 外观、主题与多分辨率适配

Devon 暴露 **21 个语义 `Devon*` 令牌**（`v1.0.0` 前硬上限 24）、**14 槽位图标目录**（默认 `"ascii"`、`"unicode"` 与显式开启的 Nerd Font v3 `"nerd"`）以及贯通窗口、布局、窗格与模态框的统一 **`DevonStyle`** 混入接口：

```lua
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

API 最低要求为 **Neovim >= 0.11.0**，面向 `0.11.x` 与 `0.12.x` 发布线（CI 验证目标为 `0.11.0`、`0.12.0`、`0.12.6`，另增 `0.12` `ui2` + `cmdheight = 0` 检查行），采用滚动两小版本底线（`0.13` 发布后顺延至 `0.12`）。全部缓冲局部自动命令统一使用 `buffer`，不携带 `0.10` 兼容层。验证按离线无头（`0.11`/`0.12`，含 `40×12`–`320×80` 6 点分辨率矩阵、`notermguicolors` 与 `ambiwidth=double`）、实验性网格快照、PTY / SSH（`mouse = ""`、括号粘贴 + `<CR>`、无隐式剪贴板查询的 `yank()`）及宿主 / 独立客户端集成四类分别报告。见[验证与质量门禁](docs/PRD.zh-CN.md#verification)。

<a name="readme-architecture"></a>

## 分层架构

`v0.1.0` + `v0.2.0` 承诺交付内核包含 **19 个已承诺核心模块**（`v0.1.0` 为 18 个、`v0.2.0` 新增 `preview.lua`，严格控制在 **`v1.0.0` <= 20 个公共模块**上限内），`devon.popup`、`devon.split`、`devon.help` 与 `devon.kv.format` 由 `init.lua` 直接重导出：

| 层级 | 模块 | 职责 |
| --- | --- | --- |
| **Layer 0 — 核心层** | `theme`、`style`、`text`、`render`、`buf`、`guard` | 21 个 `Devon*` 令牌（上限 24）+ 3 种高亮形态 + `"ascii"`/`"unicode"`/`"nerd"` 预设、`DevonStyle`/`DevonSize` 夹紧 + 只读 `winborder`（`zindex < 100`）、纯 `text.compile`/`text.fit`/`kv.format`、增量 `DevonDoc` 补丁器 + O(列数) 响应式列分配 + `DevonSelectionSource`、三元缓冲所有权 + `yank()`、请求/取消令牌与 tick 合并。 |
| **Layer 1 — 窗口层** | `win`（`popup`/`split`）、`layout`、`chrome`、`actions`（`help`）、`preview` | 保 `winid` 统一 `win` 引擎、多分辨率 `float`/`split` 布局（`orientation` + 迟滞 + `toggle_zoom` + `DevonWidget` 挂载）、单一 `chrome` 归属（L0–L5 阶梯、fit rescue、焦点提示、`%l/%L`）、解耦 `actions` + 多列 `g?` 帮助、可复用 `preview.follow` 控制器（`v0.2.0` 承诺项）。 |
| **Layer 2 — 控件层** | `table`、`tree`、`log`、`prompt`、`confirm` | 共享引擎稳定 ID `table`/`tree`（响应式列分配、`v0.2.0` 的 `tree:update_node` + 懒展开 `on_expand`）、纯剥离多维有界 `log`（`v0.2.0` 的 `pause`/`resume`）、防粘贴浮窗/嵌入式 `prompt`、默认取消与组合预览 `confirm`。按需候选：`tabs`、`select`、`composer`、`decor`。 |
| **Layer 3 — 宿主与反馈** | `init`、`status`、`health`、`testing`（`experimental`） | `setup()`、单调累加 `api_level`、`stable`/`experimental` `features`、`has()`、`require()`、按客户端隔离的 `close_all(opts?)`、纯只读 `status()`/`status_items()` + `0.12+` `progress_sink` + `User DevonStatus`、`:checkhealth devon`、实验性无头 `testing` / `testing.grid()` 辅助。 |

见[完整架构设计与 LuaCATS 接口契约](docs/DESIGN.zh-CN.md)。

<a name="readme-roadmap"></a>

## 发布里程碑

| 版本 | 重点 |
| --- | --- |
| [v0.0.x](docs/ROADMAP.zh-CN.md#v00x) | 预发布底座验证（`api_level = 0`）：验证 `render`、三元所有权、`win`/双窗格 `layout`/`DevonWidget`、`chrome`/`actions` 及实验性无头 `testing.grid()`。 |
| [v0.1.0](docs/ROADMAP.zh-CN.md#v010) | 冻结 `api_level = 1` 核心底座、21 令牌 + 3 高亮形态、`"ascii"`/`"unicode"`/`"nerd"` 图标、`DevonStyle`/`DevonSize` 夹紧、L0–L5 chrome + 焦点提示、双窗格 `orientation`、核心控件（`table`、`tree`、`log`、`prompt`、`confirm`）、6 点分辨率矩阵及确定性渲染开销/PTY 门禁（解除 `azalea.nvim` `v0.1` 阻塞）。 |
| [v0.2.0](docs/ROADMAP.zh-CN.md#v020) | **承诺项（`azalea.nvim` + `hoopa-ring.nvim`）：** `preview.follow`、组合预览 `confirm` + 刷新令牌、`tree:update_node`/右对齐列/缩进收窄/懒展开 `on_expand`、`kv.format`、`log` 暂停/恢复、`layout:toggle_zoom()`、嵌套 `DevonBox`、`0.12+` `progress_sink`。**候选池（按需拉动）：** `tabs`、多选、`ctx.col_id`、`sticky_header`、区块、`match`、`select`。 |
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

在仓库根目录启用 Git 钩子。

```sh
git config --local core.hooksPath .githooks
```

<a name="readme-license"></a>

## 许可证

[MIT 许可证](LICENSE)。Copyright 2026 Pory Atlas。
