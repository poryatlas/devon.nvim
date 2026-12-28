<a name="contributing"></a>

# devon.nvim 贡献指南

[English](CONTRIBUTING.md) · **简体中文** · [返回 README](README.zh-CN.md)

将[受支持的 Neovim](README.zh-CN.md#readme-platforms) 加入 `PATH`，在仓库根目录运行 `sh tests/run.sh tests/test_entrypoint_theme.lua` 做快速离线检查。预期输出为 `PASS tests/test_entrypoint_theme.lua`。完整检查见[验证矩阵](#contributing-verification)。

<a name="contributing-hooks"></a>

## 本地 Git 钩子

在仓库根目录启用钩子，每个克隆只需配置一次。先用 `git config --local --get core.hooksPath` 记录原值。如需撤销，请恢复原值。若原先未设置，请运行 `git config --local --unset core.hooksPath`。再用同一查询命令确认。

```sh
git config --local core.hooksPath .githooks
```

- `.githooks/pre-commit` 阻止在游离 HEAD（detached HEAD）或 `main`/`master` 上直接提交（仅主分支可由 `DEVON_ALLOW_MAIN=1` 例外放行），验证作者和提交者身份，运行 `git diff --cached --check`，并检查暂存新增与类型变更中的禁止路径（含顶层 `plugin/` 与生成的 `doc/tags`）和敏感信息（包含加密的 PKCS#8 私钥）。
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

- 支持原生 **Neovim >= 0.12.0**（目标为 `0.12.x` 与 `0.13.x`，按两条次版本线滚动），保持**零第三方运行时依赖**、**无顶层 `plugin/` 目录**、**19 个核心模块（`v1.0.0` <= 20 个公共模块）**以及 **21 个规范 `Devon*` 令牌（`v1.0.0` 前硬上限 24）**。确保 `require("devon")`、`has()`、`require()`、格式化器 `text.compile`、`text.fit` 与 `kv.format` 及 `status()` 与 `status_items()` 均零副作用。仅在首次执行产生高亮的缓冲或窗口操作（或 `setup()`）时惰性注册 `default = true` 的 `Devon*` 高亮组与唯一 `ColorScheme` augroup。[核心边界](docs/PRD.zh-CN.md#core-boundaries)
- 绝不修改全局 `vim.o.winborder`、`vim.o.mouse` 或 `vim.o.clipboard`。可见浮窗按实例、`setup()`、非空只读 `vim.o.winborder`、`"rounded"` 的优先顺序解析边框，向每个浮窗显式传入 `border`（极小屏 fit rescue 可退化为 `"none"`），保持默认 `zindex < 100`，不覆写 `vim.ui.input` / `vim.ui.select` / `vim.notify`，不绑定 `<leader>`，动作默认 `nowait = false`，不遮蔽原生 `?` 反向搜索，不对 `role = "code"` 窗格施加焦点提示 `winhighlight`，也不引入 `winblend`、背景遮罩、动画/旋转加载、滚动条浮窗、竖向空行填充或每帧重绘 Lua 回调（`%{%v:lua...%}`）。[隔离规则](docs/PRD.zh-CN.md#isolation)
- 严格遵循 [8 条工程模式与 6 类禁止反模式](docs/DESIGN.zh-CN.md#engineering-patterns)：先规范化制表符与控制字节并按运行期 `strdisplaywidth()` / `ambiwidth` 测量图标槽位，再经 Layer 0 `render` 内核以 UTF-8 字节区间增量补丁写入真实缓冲行；显式 RGB 高亮配套 `cterm*` 回退且状态徽标采用文本+颜色双编码；以稳定 `id` 持久化树和表的选中与展开态；落实三元缓冲所有权（`owned`、`lent`、`borrowed` 及 `role = "code"`）；异步数据投递统一经请求令牌与 `vim.in_fast_event()` 守卫；将 `prompt` `<CR>` 作为防粘贴竞态的提交请求在文本锁外处理；`confirm` 默认选中取消，执行时须由后端复核。
- 全部代码按 [MIT 许可证](LICENSE) 洁净室独立实现。[docs/DESIGN.zh-CN.md](docs/DESIGN.zh-CN.md) 中引用的开源插件仅作为行为与架构参考，不得复制源码。
- 在 `lua/devon/types.lua` 中维护完整 LuaCATS（`---@class`）类型注解，并通过 `devon.api_level`、`stable`/`experimental` `devon.features`（第 1 级含 14 个稳定键，第 2 级含 24 个稳定键，两级各有 2 个实验键）、`devon.has(feature)` 与 `devon.require(...)` 增量演进能力。候选池能力须有具名消费方提交议题承诺接入后再启动实现。[宿主集成](docs/DESIGN.zh-CN.md#host-integration)

<a name="contributing-verification"></a>

## 验证与双语文档

使用 [CI 工作流](.github/workflows/ci.yml)和[004 验收矩阵](specs/004-v02-preview-telemetry/quickstart.md#matrix)。用 StyLua 2.1.0 检查全仓 Lua 文件的两空格缩进，用 `sh -n` 检查 POSIX 钩子和测试脚本。`v0.2.0` 固定验证 `0.12.0`、`0.12.7`、`0.13.0`。`0.12.6` 仍在目标线内，已退出固定抽样。先核验官方归档和配套运行时，再通过 `unshare -rn` 隔离网络，每条命令使用独立的主目录和 XDG 目录。默认测试须离线且可复现。

基点、试跑、候选和交付各用独立的干净检出。设置 `DEVON_PHASE=B`，从预先记录的完整提交号设置 `DEVON_EXPECTED_SHA`，将 `DEVON_NVIM_ROOT` 指向发行包解压目录的父目录。验收前后核对提交号和完整工作树状态，包括未跟踪的文件。在指南的隔离环境中用 `NVIM_BIN` 指定当前版本。004 矩阵每版六条命令，`results.tsv` 共 18 行。逐行核对退出状态和子用例。缺版本、漏跑用例、超时、信号中断或非零退出均判失败。

复核共享输入时，在两个窗口中分别测试留在原窗和切入另一窗，并对照同批与分批输入。复核资源清理时，交换客户端释放顺序，验证失败重试后仍保留原正文、视口和写入权。

| 验证层级 | 每版命令与证据 |
| --- | --- |
| 离线无头 | 运行 `sh tests/run.sh`（9/9，`--headless -u NONE -i NONE --noplugin`）。检查加载、查询、格式化和状态读取的纯度，惰性高亮、三种迟到主题覆盖、增量写入、标记、独立视口、缩放、文本锁、模态事件、有界日志、字面百分号及健康报告。 |
| 普通附着界面 | 运行 `"$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua plain`。验证实际输入、尺寸变化、预演批准和窗格放大。在 120×40 下与直接调用原生进度的对照组比较，确认 37% 的进度只显示一份并能成功撤下。 |
| 附着 ui2 | 运行 `"$NVIM_BIN" --headless -u NONE -i NONE --noplugin -l tests/test_ui2_driver.lua`，设置 `cmdheight = 0`。验证命令行覆盖、浮窗层级、提示粘贴、预演可见性、焦点及窗格放大。 |
| 实验网格 | 运行 `sh tests/run.sh tests/test_testing_grid_preview.lua`。分列原五组画面、单格往返、第 2 级新增内容、尺寸通知与句柄清理。 |
| 本地 PTY 与真实 SSH | 在 `mouse = ""` 下运行 `python3 tests/run_pty.py --nvim "$NVIM_BIN"`。分列原有 22/22、兼容补充 5/5、004 新增场景（12/12）与终端呼出场景（5/5）。保留同批粘贴与回车、补全、Ctrl-C、Esc、录制、搜索、复制、显式关闭、视口恢复和剪贴板隔离。验证预览滚动、批准、树单元格、共享日志暂停及窗格放大。另记真实 SSH 的终端设置与上下行字节。 |
| 原生真实场景、`tmux` 与升级探针 | 运行 `sh tests/check_nvim_compat.sh --nvim "$NVIM_BIN" --profile ci --mode strict --skip-existing`（串联 `tests/test_real_scenarios.lua`、`tests/test_compat_ui2.lua`、`tests/bench_baseline.lua` 与 `python3 tests/run_tmux_pty.py`，覆盖离线 `tmux` 缩放零空闲字节与原生 `:terminal` 共存）。将 `ci`/`stress` 档位、5 类负载写入次数与耗时、`vim.deprecate` 发现以及定时/手动[扩展基准与哨兵工作流](.github/workflows/compat-bench.yml)（`stress`、Neovim `nightly` 预警与 `macos-latest` 校准）与 PR 必过门禁、真实 SSH 分别报告。 |
| 独立客户端与宿主集成 | 运行 `sh tests/run.sh tests/test_matrix_host.lua`。分列未改动的[第 1 级客户端](tests/fixture_level1_console.lua)和[第 2 级客户端](tests/fixture_level2_console.lua)，每版各 3/3。覆盖不调 `setup()` 的独立模式、模拟宿主先加载和客户端先加载。核对配置合并、主题链接、进度、状态栏、健康报告、批准及清理。锁定版本的 `azalea.nvim`、真实客户端有无宿主的实测和 macOS 校准分别报告。 |

单跑网格和宿主不重复计入九套。[第 2 级验收](specs/004-v02-preview-telemetry/quickstart.md#stages)覆盖完整公开接口与回退行为。依赖 `confirm.preview` 的客户端在缺少此能力时必须停用执行。验证六档布局（`40×12`、`60×20`、`80×24`、`70×55`、`120×40`，超宽档同时测 `220×65` 与 `320×80`），并覆盖 `notermguicolors` 和 `ambiwidth=double` 下的 `"unicode"`、`"nerd"` 预设。

按[合并请求模板](.github/PULL_REQUEST_TEMPLATE.md)逐版、分层记录本地、合并请求和合入后 `main` 的结果。保留失败尝试，说明不可用的原因，将实际检出与事件修订逐一核对。交付提交号有变化时完整复跑本地验收。只在开发检出勾选任务。合入后才完成的检查按任务号带入下一主题分支或独立进度提交，引用[原交付记录](specs/003-neovim-013-compatibility/contracts/qualification.md#验收检出与进度记录)，保持受验修订不变。另选提交交付时须独立验收。

**支持历史。** [阶段 A](https://github.com/poryatlas/devon.nvim/pull/3#issuecomment-7648299863) 通过后，[独立治理修订](https://github.com/poryatlas/devon.nvim/pull/4)将[宪法](.specify/memory/constitution.md#governance)从 `1.0.2` 升至 `2.0.0`。修订 `30edc9549392b65a5d8a929d266154f3eabe6fd3` 的[阶段 B 通过记录](https://github.com/poryatlas/devon.nvim/pull/5#issuecomment-7650215813)确立了当前支持底线。`0.11` 用户可按[迁移说明](README.zh-CN.md#readme-platforms)固定到 A 或升级。

[历史结果](specs/004-v02-preview-telemetry/research.md)仅适用于记录中的修订。发布提交须重跑 004 验收矩阵。保留第 1 级进度的最近更新优先顺序、独立快照及按完整业务键和代次过期。仅宿主显式启用后才显示原生进度，业务状态仍由客户端掌握。

核对 `git rev-parse 'v0.2.1^{commit}'` 与[发布说明](https://github.com/poryatlas/devon.nvim/releases/tag/v0.2.1)中的完整提交 SHA。对于 `v0.1.0`，请比对 `git rev-parse 'v0.1.0^{commit}'` 与 [Base UI 发布验收](docs/ROADMAP.zh-CN.md#v010-exit-criteria)。下游锁文件使用核验过的提交。已发布的标签永不移动或删除。接口见 [`:help devon`](doc/devon.txt)。

在同一变更中同步更新 `README`、`docs/PRD`、`docs/DESIGN`、`docs/ROADMAP`、`CONTRIBUTING` 及其 `.zh-CN.md` 对应文档。保持章节顺序、稳定锚点、数字、LuaCATS 定义、API 契约和里程碑一致。检查全部相对链接和片段。使用 UTF-8，保留末尾换行，避免多余空白。使用通用示例和占位路径。

按 [SECURITY.md](SECURITY.md) 中的流程披露漏洞。

<a name="contributing-license"></a>

## 许可证

Copyright 2026 Pory Atlas。贡献采用 [MIT 许可证](LICENSE)。
