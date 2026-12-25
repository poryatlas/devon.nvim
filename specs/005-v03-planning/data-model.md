# 005 报告数据模型 · 场景、指标与版本体检记录

[需求规格](spec.md) · [场景契约](contracts/native-scenarios.md) · [技术方案](plan.md) · [分阶段任务](tasks.md) · [验收指南](quickstart.md)

本文定义测试脚本与双层 CI 输出的报告字段，用于横向对比不同 Neovim 版本（`0.12.0`、`0.12.7`、`0.13.0`、`nightly`）与平台（Linux / macOS）的结果。这些结构**仅存在于测试报告和 CI 产物中**，不向 `lua/devon/` 运行时增加任何公开类型或持久化机制。

<a name="scenario-run"></a>

## 1. 场景运行记录 `ScenarioRun`

每次在特定 Neovim 版本与档位下执行一个场景，产出一条 `ScenarioRun`：

| 字段 | 说明与约束 |
| --- | --- |
| `ScenarioRun.scenario` | 场景编号与名称（`S1`–`S6`）及测试层（`headless` / `attached_plain` / `attached_ui2` / `pty` / `tmux` / `grid`）。 |
| `ScenarioRun.profile` | 规模档位（`ci` 或 `stress`）与运行范围（`local_trial` / `local_delivery` / `ci_pr` / `ci_push` / `ci_nightly` / `ci_macos`）。 |
| `ScenarioRun.environment` | 实际 `nvim --version` 首行、匹配 runtime、目标提交完整 SHA、操作系统与架构、`$TERM`、是否隔离网络、`tmux` 版本（如适用）。 |
| `ScenarioRun.status` | `pass` / `fail` / `unavailable` / `advisory_warn`。超时、缺解析器、缺 `tmux` 或身份校验失败绝不得标为 `pass`。 |
| `ScenarioRun.assertions` | 硬断言通过数/总数、实际执行命令、退出码与失败摘要（失败时保留原样）。 |

<a name="metric-sample"></a>

## 2. 性能与字节采样 `MetricSample`

每次性能基准或终端字节观测产出一条 `MetricSample`，关联所属 `ScenarioRun`：

| 字段 | 说明与约束 |
| --- | --- |
| `MetricSample.workload` | 负载标识（`noop_500`、`single_cell_edit`、`highlight_only`、`layout_relayout`、`bounded_log_burst`、`S1_preview`、`S2_tree`、`S3_log_table`、`S4_tmux`）。 |
| `MetricSample.buf_writes` | 确定性缓冲区文本写入次数（`on_lines` 实测计数，无变更和仅高亮更新必须为 `0`）。 |
| `MetricSample.elapsed_ms` | 多次迭代中位数耗时（毫秒）与迭代次数，用于同环境跨版本趋势对比，不作云端 PR 硬门禁。 |
| `MetricSample.pty_bytes_active` | 操作期真实 PTY 或 `tmux` 输出总字节数（不适用时记 `null`）。 |
| `MetricSample.pty_bytes_idle` | 空闲稳定窗口内真实 PTY 或 `tmux` 输出字节数（`S4` 必须为 `0`，不适用时记 `null`）。 |

<a name="compat-finding"></a>

## 3. 版本升级兼容发现 `CompatFinding`

当探针在任意 Neovim 版本（尤其是 `0.13.x` / `nightly`）上捕获到弃用警告、行为漂移或异常时，产出一条 `CompatFinding`：

| 字段 | 说明与约束 |
| --- | --- |
| `CompatFinding.severity` | `hard_failure`（功能或契约破坏）、`deprecation`（命中 `vim.deprecate`）、`behavior_note`（需评估的上游非破坏性行为差异，如 `nightly` 诊断文案或非契约布局微调）。 |
| `CompatFinding.source` | 精确出处（如 `lua/devon/...` 调用栈、`health` 诊断项、或上游/环境外部来源），区分 Devon 自身责任与外部原因。 |
| `CompatFinding.nvim_version` | 首次复现的精确 Neovim 版本与构建标识，注明是否在固定支持样本范围内。 |
| `CompatFinding.disposition` | `fix_required`（进入兼容修复）、`track_for_future`（记录供未来版本适配）、`env_external`（环境/上游外部原因），附最小复现命令。 |

## 分层记录红线

- **严禁混表**：本地试验、本地干净交付、PR CI、合入后主干 CI、`nightly` 哨兵、`macos-latest` 校准与真实跨机 SSH 的记录分别保存，禁止跨修订借用历史通过记录。
- **保留原始失败**：重试或修复后另增记录，不覆盖原有失败；`nightly` 哨兵或 `stress` 档的预警不自动改写 [阶段 B 支持线](../../docs/ROADMAP.zh-CN.md#co-evolution)。
