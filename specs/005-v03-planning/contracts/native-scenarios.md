# 005 场景、探针与指标契约 · 保持 API Level 2

[需求规格](../spec.md) · [调研](../research.md) · [数据模型](../data-model.md) · [技术方案](../plan.md) · [验收指南](../quickstart.md)

本文约定 005 新增的纯原生真实场景套件、版本升级探针与双层 CI 所依赖的公开 API 表面、数据规模档位、断言红线和结构化报告格式。本轮**不新增任何 Devon 公共方法、能力键、核心模块或第三方运行时依赖**。

<a name="api"></a>

## 1. 保持不变的公开 API 表面（Level 2）

以 [lua/devon/init.lua](../../../lua/devon/init.lua)、[lua/devon/types.lua](../../../lua/devon/types.lua)、[doc/devon.txt](../../../doc/devon.txt) 和 [tests/fixture_level2_console.lua](../../../tests/fixture_level2_console.lua) 核对，所有真实场景仅通过公开 API 驱动，禁止调用私有内部字段：

| 分类 | 精确能力键 |
| --- | --- |
| 继承的 14 项稳定能力 | `render`、`buf`、`guard`、`win`、`layout`、`chrome`、`actions`、`table`、`tree`、`log`、`prompt`、`confirm`、`status`、`health` |
| 第 2 级新增 10 项，共 24 项稳定能力 | `preview.follow`、`confirm.preview`、`tree.update_node`、`tree.columns`、`tree.on_expand`、`kv`、`log.pause`、`layout.toggle_zoom`、`layout.root`、`status.native_progress` |
| 独立列出的 2 项实验能力 | `testing`、`testing.grid`（不计入稳定等级） |

- 保留第 0、1、2 级 `devon.require()` / `devon.has()` 语义、`require("devon")` 零副作用加载、以及 21 个规范 `Devon*` 高亮令牌。
- 场景验证必须同时覆盖“独立无 `setup()` 运行”和“宿主调用一次 `setup()` 后运行”两种合法用法，但均基于纯原生 Neovim，不引入任何第三方插件。

<a name="profiles"></a>

## 2. 六大场景的数据规模档位与硬断言契约

所有样本由离线确定性生成器（固定种子、零网络、零外部仓库依赖）在临时目录或内存缓冲中构造，分 **`ci`（PR 必过确定性中规模档）** 与 **`stress`（定时/手动高压基准档）** 两档：

| 场景 | `ci` 档规模 | `stress` 档规模 | 必须满足的确定性硬断言 |
| --- | --- | --- | --- |
| **S1 · 大代码 + 内置 Tree-sitter** | 1,500 行 C 文件 + 600 行 Diff（启用内置 `c`/`diff` parser 与 TS 折叠） | 8,000 行 C 文件 + 2,500 行 Diff | 解析器必须真实启用；快速切换选中项迟到回写 = 0；远程滚动生效；卸载后原文件文本、TS parser、折叠、extmark、撤销历史与窗口选项 100% 原样保留。 |
| **S2 · 大规模深层级文件树** | 600 节点、16 层嵌套、2 列附加遥测 | 3,000 节点、20 层嵌套、2 列附加遥测 | 窄屏 `60×20`/`80×24` 触发 40% 缩进收窄为 1 格并隐藏引导线；并发 `on_expand` 与中途折叠无脏数据；`batch` + `update_node` 保留光标 ID、无变更 0 写入、单行不碰无关行。 |
| **S3 · 海量 Commit 表 + 高频流式日志** | 1,000 条 commit + 4,000 行流式日志 | 8,000 条 commit + 30,000 行流式日志 | `prompt` 实时过滤（含括号粘贴）无 `E565` 且不丢字；Diff 预览同步；`log` 行数/字节/半行三上限生效、`pause()`/`resume()` 返回准确计数、历史阅读位置不跳走、`undolevels = -1`。 |
| **S4 · 真实 `tmux` 缩放与字节开销** | 隔离 `tmux -L`、`TERM=tmux-256color`，4 步连续缩放（`120×40` → `70×55` → `40×12` → `220×65`） | 同左，叠加 16 色（`notermguicolors`）与 `ambiwidth=double` 双轮循环 | 独立空配置启动（`-f /dev/null`）；纯键盘 `mouse=""` 操作全通；无残留浮窗/越界报错；**空闲观测窗输出严格 = 0 字节**；记录操作期字节数。 |
| **S5 · 版本升级敏感区与弃用探针** | 固定支持样本（`0.12.0`/`0.12.7`/`0.13.0`，`--mode strict`） | 任意自定义 `NVIM_BIN`（含 `nightly`，`--mode nightly`） | 固定样本上 Devon 自身触发 `vim.deprecate` = 0（违例非 0 退出）；`:checkhealth devon` 无错误；`ui2` + `cmdheight=0`（独立 `tests/test_compat_ui2.lua`）、只读 `winborder`、多窗 `diff`/`DiffUpdated` 与借用键位隔离全通；`nightly` 模式下仅硬失败非 0，仅新增弃用返回 0 并输出 `::warning::` 与 `advisory_warn`。 |
| **S6 · 原生 `:terminal` 共存与兼容** | 1 个相邻短命原生 `:terminal` 窗口，覆盖 `t`/`nt` 模式与 `popup`/`split`/`prompt`/`confirm`/`close_all()` | 叠加并发缩放与嵌套模态 | Devon 运行时不派生子进程；相邻 `:terminal` 作业与缓冲不被关闭或篡改；`preview` 100% 拒绝 `buftype = "terminal"`；`prompt`/`confirm` 从 `t` 或 `nt` 模式关闭后焦点稳定回到原 `:terminal` 窗口且停留在 `nt` 模式（不自动重入 `t` 模式）。 |

<a name="metrics"></a>

## 3. 5 类性能负载基线契约

严格对齐 [ROADMAP.zh-CN.md](../../../docs/ROADMAP.zh-CN.md#v100-deliverables) 的五类核心负载，由独立基准脚本离线运行：

1. **500 行无变更渲染**（`noop_500`）：硬断言 `buf_writes == 0`（利用 `nvim_buf_attach` `on_lines` 计数）。
2. **单单元格编辑**（`single_cell_edit`）：硬断言仅修改目标行，无关行与命名标记未变动。
3. **仅高亮更新**（`highlight_only`）：硬断言 `buf_writes == 0`，仅更新目标命名空间 extmark。
4. **多档布局重排**（`layout_relayout`）：跨 `120×40` → `70×55` → `60×20` → `120×40` 连续重排，硬断言视口与选中 ID 保留。
5. **有界流式日志突发写入**（`bounded_log_burst`）：连续灌入含 ANSI 与 `\r` 的突发数据块，硬断言最终行数、待刷字节与半行长度均在上限内。

**门禁与趋势分离**：上述确定性计数与状态断言为 PR 硬门禁；毫秒耗时（`elapsed_ms`，建议取多次迭代中位数）与终端操作期字节数（`pty_bytes_active`）记录为基线趋势，不作为共享 CI runner 的绝对超时红线。

<a name="probe"></a>

## 4. `vim.deprecate` 探针与报告输出契约

- 探针在加载测试前包裹 `vim.deprecate`，先完整透传原生调用，再记录 `{ name, alternative, version, plugin, backtrace }`。
- 通过堆栈路径区分 **Devon 自身触发**（命中 `lua/devon/`）与 **上游/测试环境外部触发**，避免误报。
- 体检脚本支持 `--mode strict|nightly` 与报告输出路径，产出机读 **JSON**（每条记录字段见 [data-model.md](../data-model.md)）与人读 **Markdown 摘要**（可直接追加至 `$GITHUB_STEP_SUMMARY`）。`strict` 模式下任何硬失败或 Devon 自身弃用均返回非 0；`nightly` 模式下仅硬失败返回非 0，仅新增弃用警告输出 `::warning::` 注解并将状态标为 `advisory_warn`（退出码 0），两种情况均须上传报告 artifact。
- 若实测发现 Devon 自身缺陷（包括固定版本失败、新增弃用警告或 `:terminal` `nt` 回落异常），**保留原始失败输出和最小复现命令并另开独立 `fix/` PR 修复**，绝不在本分支修改运行时代码或放宽断言掩盖问题。
