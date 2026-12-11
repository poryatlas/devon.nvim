<a name="contributing"></a>

# devon.nvim 贡献指南

[English](CONTRIBUTING.md) · **简体中文** · [返回 README](README.zh-CN.md)

<a name="contributing-hooks"></a>

## 本地 Git 钩子

在仓库根目录启用钩子。每个克隆只需配置一次。

```sh
git config --local core.hooksPath .githooks
```

- `.githooks/pre-commit` 阻止在游离 HEAD（detached HEAD）或 `main`/`master` 上直接提交（`main`/`master` 除非设置 `DEVON_ALLOW_MAIN=1`），验证作者和提交者身份，运行 `git diff --cached --check`，并检查暂存新增与类型变更中的禁止路径（含顶层 `plugin/` 与生成的 `doc/tags`）和敏感信息（包含加密的 PKCS#8 私钥）。
- `.githooks/commit-msg` 对整条提交信息校验严格 UTF-8 并拒绝非法控制字节，并在首行检查 Conventional Commits 1.0 格式，标题最多 100 个 Unicode 字符，建议 72 个以内。`Merge `、`Revert `、`fixup! ` 和 `squash! ` 前缀通过 UTF-8 和 100 字符上限检查后可跳过格式检查。
- `.githooks/pre-push` 按仓库 Git 对象格式（`sha1` 或 `sha256`）自动推导全零对象 ID，禁止所有分支上的非快进更新（强制推送），无条件禁止移动或删除已发布的 `refs/tags/*` 标签（下游锁文件会固定标签的提交 SHA），无条件禁止删除 `refs/heads/main` 和 `refs/heads/master`，并阻止直接推送到 `refs/heads/main` 和 `refs/heads/master`。仅维护者极少数初始化或发布维护可使用钩子覆盖项 `DEVON_ALLOW_MAIN=1` 对 `main` 或 `master` 执行快进更新。

<a name="contributing-branches"></a>

## 主题分支与分支保护

在独立主题分支或该分支上的隔离 `git worktree` 开发，禁止在游离 HEAD 上提交。存在 `origin/main` 后，从 `origin/main` 创建分支并按变更内容命名，例如 `feat/table-byte-extmarks`、`fix/prompt-textlock` 或 `docs/api-contract`。在尚未产生首个提交的空仓库中，可先创建初始主题分支（`git checkout -b feat/initial-scaffold`），或由维护者在极少数初始化场景下通过 `DEVON_ALLOW_MAIN=1` 在 `main` 上初始化。发起以 `main` 为目标的拉取请求。不要在 `main` 或 `master` 上直接开发或推送，禁止强制推送，也禁止替换或删除已发布的版本标签。

通过审查和 CI 后，采用 **Squash and merge** 或 **Rebase and merge**。合并后的提交标题应符合下文的提交规范。

保护 `main`，以及存在的 `master`，并保护 `v*` 发布标签不被删除或替换。要求通过拉取请求合并、获得审查批准、通过 CI 并保持线性历史。禁止强制推送和删除分支，并对管理员应用同样规则。

<a name="contributing-identity"></a>

## 作者与提交者身份

将 `user.name` 和 `user.email` 设为你希望公开的身份。如需隐藏个人地址，使用仓库托管平台提供的隐私提交地址。钩子拒绝空白或占位身份、`root`，以及仅在主机本地有效或保留占位的地址（`@localhost`、`.localhost`、`.localdomain`、`.local`、`.invalid` 与 `@example.{com,org,net}`）。

在 `~/.gitconfig` 中使用 `includeIf`，将设置限定到你的检出目录。将示例路径替换为实际的克隆位置。

```gitconfig
[includeIf "gitdir:~/src/devon.nvim/"]
    path = ~/.gitconfig-devon
```

在被包含的文件中设置身份及可选的 `devon.allowedEmailPattern`，也可通过 `git config --local --edit` 为单个克隆设置。钩子对作者和提交者使用同一生效规则。

提交前检查生效的身份。可选用 SSH 或 GPG 为提交签名。

```sh
git var GIT_AUTHOR_IDENT
git var GIT_COMMITTER_IDENT
```

<a name="contributing-files"></a>

## 本地文件与凭据

- 本地覆盖不纳入 Git，包括 `local.lua`、`devon.local.*`、`*.local`、`*.local/`、`*.local.*` 和 `*.local.*/`。
- 保持仓库无顶层 `plugin/`，临时文件和生成的状态保留在本地，包括 `.nvimlog`、`*.log`、`nvim-pack-lock.json`、`.acceptance/`、`.backups/`、`state/`、`cache/`、`*.shada`、`*.shada.tmp.*`、`Session.vim`、`doc/tags` 和交换文件（`*.sw[a-p]`、`*~`）。
- `.env`、密钥和凭据不纳入 Git。文档、测试夹具和共享诊断中的机器专用路径、私有仓库、主机名和身份应使用占位值。

钩子检查强制加入暂存区的路径（包括顶层 `plugin/` 与 `doc/tags`），以及符号链接变成普通文件的类型变更。它扫描暂存新增内容中的私钥（包含加密 PKCS#8 私钥）、令牌、Webhook 和 URL 内的凭据。CI 优先扫描已跟踪文件树和拉取请求的提交区间（含合并提交相对各父提交的解决差异）。

提交前检查暂存区。

```sh
git status --short
git diff --cached --name-status
git diff --cached --check
git diff --cached
```

<a name="contributing-commits"></a>

## 提交信息规范

遵循 Conventional Commits 1.0，用简短的祈使句概括变更，作用域可省略。标题最多 100 个字符，建议 72 个以内。

```text
fix(prompt): dispatch on_change outside textlock
```

| 类型 | 用途 |
| --- | --- |
| `feat` | 新增功能。 |
| `fix` | 修复缺陷。 |
| `docs` | 修改文档。 |
| `refactor` | 在保持行为一致的前提下重构代码。 |
| `test` | 新增或修改测试。 |
| `perf` | 改善性能。 |
| `build` | 调整构建或依赖。 |
| `ci` | 调整持续集成。 |
| `chore` | 处理日常维护。 |
| `revert` | 撤销先前的变更。 |

建议作用域包括 `core`、`theme`、`style`、`text`、`render`、`buf`、`guard`、`win`、`popup`、`split`、`layout`、`chrome`、`actions`、`help`、`preview`、`tabs`、`table`、`tree`、`log`、`kv`、`prompt`、`confirm`、`select`、`composer`、`decor`、`status`、`health`、`testing`、`docs`、`ci` 和 `repo`。每次提交包含一个逻辑变更。破坏性变更在标题冒号前加 `!`，或使用 `BREAKING CHANGE:` 脚注。

<a name="contributing-contracts"></a>

## 开发约定

将变更限定在[产品需求](docs/PRD.zh-CN.md)、[架构设计与接口契约](docs/DESIGN.zh-CN.md)和[路线图](docs/ROADMAP.zh-CN.md)（含[红线边界](docs/ROADMAP.zh-CN.md#stop-lines)）的范围内。

- 面向原生 **Neovim >= 0.11.0**（覆盖 `0.11.x` 与 `0.12.x`，滚动两小版本底线，CI 验证目标为 `0.11.0`、`0.12.0`、`0.12.6` 及 `0.12` `ui2` + `cmdheight = 0`），保持**零第三方运行时依赖**、**无顶层 `plugin/` 目录**、**`v1.0.0` <= 20 个公共模块**以及 **21 个规范 `Devon*` 令牌（`v1.0.0` 前硬上限 24）**。确保 `require("devon")`、`has()`、`require()`、格式化器 `text.compile` 与 `text.fit` 及 `status()` 与 `status_items()` 均零副作用。仅在首次执行产生高亮的缓冲或窗口操作（或 `setup()`）时惰性注册 `default = true` 的 `Devon*` 高亮组与唯一 `ColorScheme` augroup。[核心边界](docs/PRD.zh-CN.md#core-boundaries)
- 绝不修改全局 `vim.o.winborder`、`vim.o.mouse` 或 `vim.o.clipboard`。可见浮窗按 `实例 > setup() > 非空只读 vim.o.winborder > "rounded"` 解析边框并向每个浮窗显式传入 `border`（极小屏 fit rescue 可退化为 `"none"`），保持默认 `zindex < 100`，不覆写 `vim.ui.input` / `vim.ui.select` / `vim.notify`，不绑定 `<leader>`，动作默认 `nowait = false`，不遮蔽原生 `?` 反向搜索，不对 `role = "code"` 窗格施加焦点提示 `winhighlight`，也不引入 `winblend`、背景遮罩、动画/旋转加载、滚动条浮窗、竖向空行填充或每帧重绘 Lua 回调（`%{%v:lua...%}`）。[隔离规则](docs/PRD.zh-CN.md#isolation)
- 严格遵循 [8 条工程模式与 6 类禁止反模式](docs/DESIGN.zh-CN.md#engineering-patterns)：先规范化制表符与控制字节并按运行期 `strdisplaywidth()` / `ambiwidth` 测量图标槽位，再经 Layer 0 `render` 内核以 UTF-8 字节区间增量补丁写入真实缓冲行；显式 RGB 高亮配套 `cterm*` 回退且状态徽标采用文本+颜色双编码；以稳定 `id` 持久化树和表的选中与展开态；落实三元缓冲所有权（`owned`、`lent`、`borrowed` 及 `role = "code"`）；异步数据投递统一经请求令牌与 `vim.in_fast_event()` 守卫；将 `prompt` `<CR>` 作为防粘贴竞态的提交请求在文本锁外处理；确认弹窗默认选中取消且执行期权威复核由后端负责。
- 全部代码按 [MIT 许可证](LICENSE) 洁净室独立实现。[docs/DESIGN.zh-CN.md](docs/DESIGN.zh-CN.md) 中引用的开源插件仅作为行为与架构参考，不得复制源码。
- 在 `lua/devon/types.lua` 中维护完整 LuaCATS（`---@class`）类型注解，并通过 `devon.api_level`、`stable`/`experimental` `devon.features`（等级 1 含 14 个稳定与 2 个实验性能力键）、`devon.has(feature)` 与 `devon.require(...)` 增量演进能力。候选池能力须有具名消费方提交议题承诺接入后再启动实现。[宿主集成](docs/DESIGN.zh-CN.md#host-integration)

<a name="contributing-verification"></a>

## 验证与双语文档

从 `v0.1.0` 起采用 [CI 工作流](.github/workflows/ci.yml) 定义的验收矩阵。使用 StyLua 以两个空格缩进格式化全仓 Lua 文件，对变更的 POSIX 钩子和测试脚本运行 `sh -n`。`tests/run.sh` 默认通过 `nvim --headless -u NONE -i NONE --noplugin` 运行 9 个套件。在网络隔离环境中用 `0.11.0`、`0.12.0` 与 `0.12.6` 运行这些套件，并在 `0.12.0` 与 `0.12.6` 上另跑 `ui2` 驱动。默认测试须完全离线且结果可复现。任何涉及 `layout`、`chrome` 或 `style` 的变更均须验证 **6 点多分辨率矩阵**（`40×12`、`60×20`、`80×24`、`70×55`、`120×40`、`220×65`/`320×80`，叠加 `notermguicolors` 与 `ambiwidth=double` 下的 `"unicode"` / `"nerd"` 预设）。

在拉取请求里按层级分别记录命令、版本以及通过、失败或不可用的结果。说明检查或版本不可用的原因。

| 验证层级 | 覆盖范围 |
| --- | --- |
| 离线无头（`0.11` / `0.12`） | 模块加载、能力查询、`text.compile`、`text.fit` 与状态读取零副作用、单次惰性高亮与 ColorScheme 初始化、覆盖 3 种形态的迟到 `setup()` 高亮优先级、6 点多分辨率矩阵 + `notermguicolors` + `ambiwidth=double`、`0.12` `ui2`（`vim._core.ui2`，附着 UI）+ `cmdheight = 0`、确定性渲染开销与标记保护门禁、双窗口同缓冲与乱序 `detach(ctx)`、`WinResized`/`VimResized`、提示框文本锁安全、默认取消确认与模态事件顺序、日志行数/字节/半行上限、状态栏 `%` 转义及 `:checkhealth devon`。 |
| 网格快照（`experimental`） | 经 `devon.testing.grid()` 执行屏幕单元布局与 chrome 适配断言；在 `devon.testing` 保持 `experimental` 期间与稳定契约套件分开报告。 |
| PTY / SSH（`mouse = ""` 与重绘） | 使用 `tests/run_pty.py` 在真实本地 PTY 中验证纯键盘导航、同批括号粘贴 + `<CR>` 提示框提交、补全菜单 `<CR>`、`i_<C-c>`/`<Esc>`、窗口方向/缩放折叠与恢复，以及无隐式剪贴板查询的 `yank()`。真实 SSH 及其输出字节指标在可用时单独报告。 |
| 宿主 / 独立客户端集成 | 用同一 level-1 控制台夹具分别验证独立模式（不调 `setup()`）与模拟 `azalea.nvim` 桥接（分别在客户端加载前后配置宿主）。验证 `devon.setup()` 的合并语义、语义主题链接与状态栏/进度集成。真实宿主和外部客户端运行结果在可用时单独报告。 |

见 [Base UI 本地验收结果](docs/ROADMAP.zh-CN.md#v010-exit-criteria)与 [`:help devon`](doc/devon.txt)。

在同一变更中同步更新 `README`、`docs/PRD`、`docs/DESIGN`、`docs/ROADMAP`、`CONTRIBUTING` 及其 `.zh-CN.md` 对应文档。保持章节顺序、稳定锚点、数字、LuaCATS 定义、API 契约和里程碑一致。检查全部相对链接和片段。使用 UTF-8，保留末尾换行，避免多余空白。使用通用示例和占位路径。

按 [SECURITY.md](SECURITY.md) 中的流程披露漏洞。

<a name="contributing-license"></a>

## 许可证

Copyright 2026 Pory Atlas。贡献采用 [MIT 许可证](LICENSE)。
