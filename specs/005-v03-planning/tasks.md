# 005 分阶段任务 · 原生真实场景套件与双层 CI 实施清单

**已澄清对齐，待批准实施** 2026-12-25 · [需求规格](spec.md) · [调研](research.md) · [场景契约](contracts/native-scenarios.md) · [数据模型](data-model.md) · [技术方案](plan.md) · [验收指南](quickstart.md)

以下 18 项均为**评审通过后的实施任务**，本轮仅做规划，全部保持未勾选。`[P]` 仅标记修改不同文件且无前置依赖的可并行任务。按 [spec.md 已确认决策](spec.md#decision)，本分支严格不修改 `lua/devon/` 运行时代码，实测发现运行时缺陷时一律保留最小复现并另开独立 `fix/` PR 修复；合入 `main` 后不创建新版本标签。

## 阶段一 · 基线核对与公共基础（前置）

- [X] T001 对照 [spec.md 已确认决策](spec.md#decision) 核实 5 项边界（`:terminal` 回落 `nt`、本分支零运行时修改、暂不接入 `lua-language-server`、合入不打新标签、`nightly` 退出码分流），检查工作树基线（`3d1275d`）及本地三版 Neovim 与 `tmux` 就绪状态，结果记录在 `specs/005-v03-planning/plan.md` 实施注记。
- [X] T002 [P] 新建 `tests/helpers/scenario_gen.lua`，按 [场景规模契约](contracts/native-scenarios.md#profiles) 实现 100% 离线确定性生成器（大 C/Diff 文件、多层级含 CJK 目录树、海量 Commit 表与含 ANSI/`\r`/半行的突发流日志），支持 `ci` 与 `stress` 两档。
- [X] T003 [P] 新建 `tests/helpers/compat_probe.lua`，按 [探针契约](contracts/native-scenarios.md#probe) 与 [data-model.md](data-model.md) 实现 `vim.deprecate` 拦截（区分 `lua/devon/` 与外部来源）、`on_lines` 写入计数，以及 JSON / Markdown 摘要输出器，显式校验并序列化 [data-model.md](data-model.md) 定义的全部 14 个受约束字段：`ScenarioRun.scenario`、`ScenarioRun.profile`、`ScenarioRun.environment`、`ScenarioRun.status`、`ScenarioRun.assertions`、`MetricSample.workload`、`MetricSample.buf_writes`、`MetricSample.elapsed_ms`、`MetricSample.pty_bytes_active`、`MetricSample.pty_bytes_idle`、`CompatFinding.severity`、`CompatFinding.source`、`CompatFinding.nvim_version`、`CompatFinding.disposition`。
- [X] T004 核对 `tests/run.sh` 与现有 9 套离线无头测试基线，在 `tests/test_real_scenarios.lua` 建立统一入口、`DEVON_PROFILE=ci|stress` 解析、纯原生“无 `setup()` / 单次 `setup()`”双模式切换，以及内置 Tree-sitter 解析器预检（全版本必检 `c`/`lua`，`0.13.0+` 另必检 `diff`，缺必检解析器直接失败，禁止静默降级）。

**退出条件**　数据生成器、探针与报告输出器在三版固定 Neovim 上零错误加载，无任何第三方依赖或网络请求。

## 阶段二 · US1 三大高频原生场景与性能基线（P1，首个独立切片）

**目标**　在纯原生 Neovim 离线跑通 S1–S3 与 5 类核心负载基线，可直接独立验收。

- [X] T005 [US1] 在 `tests/test_real_scenarios.lua` 实现 **S1 · 大代码 + 原生 Tree-sitter 预览与借用**（覆盖 `ci`/`stress` 两档及无 `setup()` / 单次 `setup()` 双模式）：加载生成的大 C 与 Diff 文件，启用内置 `vim.treesitter.start()` 与 Tree-sitter 折叠，接入 `preview.follow` 验证快速切换防抖与 0 迟到回写、`<C-d>`/`<C-u>` 远程滚动及卸载后原缓冲零破坏，按 [data-model.md](data-model.md) 写入 `ScenarioRun.scenario`、`ScenarioRun.status` 与 `MetricSample.elapsed_ms`。
- [X] T006 [US1] 在 `tests/test_real_scenarios.lua` 实现 **S2 · 大规模深层级文件树**（覆盖 `ci`/`stress` 两档及双模式）：验证 `60×20`/`80×24` 窄屏下 40% 缩进收窄与隐藏引导线、并发 `on_expand` 与折叠中途取消、`batch()` + `tree:update_node()` 高频更新下光标 ID 稳定、无变更 0 写入与单行不碰无关行，按 [data-model.md](data-model.md) 写入 `ScenarioRun.assertions` 与 `MetricSample.buf_writes`。
- [X] T007 [US1] 在 `tests/test_real_scenarios.lua` 实现 **S3 · 海量 Commit 表 + 高频流式日志**（覆盖 `ci`/`stress` 两档及双模式）：覆盖 `table` + `prompt` 实时过滤（含括号粘贴）联动内置 `diff` Tree-sitter 预览，以及 `log` 万行级 ANSI/`\r`/半行突发写入与 `pause()`/`resume()` 三维有界和阅读位置保护，按 [data-model.md](data-model.md) 写入 `ScenarioRun.scenario` 与 `MetricSample.workload`（`S3_log_table`）。
- [X] T008 [P] [US1] 新建 `tests/bench_baseline.lua`，按 [5 类性能负载契约](contracts/native-scenarios.md#metrics) 与 [data-model.md](data-model.md) 实现 `noop_500`、`single_cell_edit`、`highlight_only`、`layout_relayout`、`bounded_log_burst` 基准测量，记录 `MetricSample.workload` 与 `MetricSample.elapsed_ms` 并硬断言 `MetricSample.buf_writes`，在 `ci`/`stress` 两档输出结构化 JSON 与 Markdown 报告。

**独立验收点（MVP）**　T005–T008 完成后，在 `0.12.0`、`0.12.7`、`0.13.0` 离线通过 SC-001 与 SC-002，即可作为首个可独立评审的切片交付。

## 阶段三 · US2 真实 `tmux` 与原生 `:terminal` 共存（P1）

**目标**　在离线独立 `tmux` 会话和原生 PTY 下验证真实终端缩放、空闲 0 字节以及 `:terminal` 共存兼容。

- [X] T009 [P] [US2] 新建 `tests/run_tmux_pty.py` 的 **S4 离线 `tmux` 缩放与字节观测**模块：预检 `tmux` 可用性（缺失显式失败），使用独立 `tmux -L` socket 与 `-f /dev/null` 启动原生 Neovim（`TERM=tmux-256color`、`mouse=""`），覆盖真彩、16 色（`notermguicolors`）与 `ambiwidth=double`，连续执行 `tmux resize-pane`（横屏→竖屏→极小屏退框→宽屏），按 [data-model.md](data-model.md) 记录 `MetricSample.pty_bytes_active` 并硬断言 `MetricSample.pty_bytes_idle` 为 `0`。
- [X] T010 [US2] 在 `tests/run_tmux_pty.py` 扩展 **S6 原生 `:terminal` 共存与兼容**用例：由测试驱动在原生 Neovim 启动短命 `:terminal` 窗格（Devon 运行时零子进程），在 `t` / `nt` 模式下执行浮窗、分屏、`toggle_zoom()`、`prompt`、`confirm`、`close_all()` 及非法 `preview` 传入终端缓冲测试；硬断言用户终端存活、无残留与无孤儿进程，且 `prompt`/`confirm` 从 `t` 或 `nt` 模式关闭后焦点稳定回到原 `:terminal` 窗口并停留在 `nt` 模式（不自动重入终端输入态）。
- [X] T011 [US2] 整理 S6 实测记录至 `specs/005-v03-planning/research.md` 补充记录：若实测在固定支持样本暴露 [lua/devon/prompt.lua](../../lua/devon/prompt.lua)、[lua/devon/confirm.lua](../../lua/devon/confirm.lua) 或 [lua/devon/win.lua](../../lua/devon/win.lua) 的真实缺陷，按 [data-model.md](data-model.md) 记录 `CompatFinding.severity`、`CompatFinding.source`、`CompatFinding.disposition` 与最小复现命令，另开独立 `fix/` PR 修复（不在本分支修改运行时代码）。

## 阶段四 · US3 Neovim 版本升级兼容探针与一键体检（P2）

**目标**　面向未来 Neovim `0.13.x` / `0.14+` 升级提供标准化体检入口，同时保持原有 `tests/test_ui2_driver.lua` 零改动。

- [X] T012 [US3] 在 `tests/test_real_scenarios.lua` 补充 **S5 离线升级敏感区**（只读 `winborder`、多窗 `diff`/`DiffUpdated` 并发重排、借用键位隔离、`:mksession` 清理与 `:checkhealth devon`），并新建 `tests/test_compat_ui2.lua`（复用 `tests/helpers/attached_ui.lua` 与 `tests/helpers/compat_probe.lua`，保持 `tests/test_ui2_driver.lua` 零改动）执行附着 `plain` 与 `ui2` + `cmdheight=0` 的 `vim.deprecate` 拦截；按 [data-model.md](data-model.md) 记录 `CompatFinding.nvim_version` 与调用栈，支持严格模式（固定三版上 Devon 弃用 > 0 返回非 0）与 `nightly` 预警模式（仅硬失败非 0，仅新增弃用返回 0 并标记 `advisory_warn`）。
- [X] T013 [US3] 新建 `tests/check_nvim_compat.sh`（通过 `sh -n` 校验），串联现有测试、S1–S6 场景、`tests/test_compat_ui2.lua` 与 5 类基线，支持传入任意 `NVIM_BIN`、`--profile ci|stress`、`--mode strict|nightly` 与 `--report-dir`；在 `nightly` 模式下对仅新增 `vim.deprecate` 提示输出 GitHub Actions `::warning::` 注解并按退出码 `0` 收口（硬失败返回非 `0`），按 [data-model.md](data-model.md) 填写 `ScenarioRun.environment`、`ScenarioRun.profile` 与完整 JSON + Markdown 体检摘要。

## 阶段五 · US4 双层 CI 增强、文档与最终分层验收（P2）

- [X] T014 [P] [US4] 更新 `.github/workflows/ci.yml`：`verify` 增加 `tests/check_nvim_compat.sh` 的 `sh -n` 与 `tests/run_tmux_pty.py` 的 `python3 -m py_compile` 校验，保持轻量且不引入 `lua-language-server`；`qualification`（`0.12.0`、`0.12.7`、`0.13.0`）在进入无网隔离 `run_offline` **之前**于 `ubuntu-latest` 核验/安装 `tmux`，在 `run_offline` 内增量运行 `ci` 档真实场景、`tests/test_compat_ui2.lua`、离线 `tmux`（`--case tmux` 与 `--case terminal`）、`vim.deprecate` 0 警告探针及 5 类写入门禁，并将耗时与字节趋势写入 `$GITHUB_STEP_SUMMARY`。
- [X] T015 [P] [US4] 新建 `.github/workflows/compat-bench.yml`：配置每周定时 `schedule` 与手动 `workflow_dispatch` 触发，分设三个独立作业——Linux `stress` 高压基准、Linux Neovim `nightly` 升级兼容哨兵（以 `--mode nightly` 运行，硬失败标红、仅新增弃用输出 `::warning::` 与 `advisory_warn`）、`macos-latest` 跨平台校准（下载固定摘要的官方 macOS Neovim 发行包，按平台实际如实记录 [data-model.md](data-model.md) 的 `ScenarioRun.environment` 不假设 Linux `unshare`，运行原生套件、`tests/test_real_scenarios.lua`、`tests/run_pty.py` 与 `tests/bench_baseline.lua`）；各作业均通过 `if: always()` 上传结构化体检报告 artifact 并写入 Summary，明确不列入 PR 必过门禁。
- [X] T016 [US4] 若新增测试入口、CI 作业或验证命令影响了贡献者说明，按 [CONTRIBUTING.zh-CN.md](../../CONTRIBUTING.zh-CN.md#contributing-verification) 同步更新五组中英文文档对的对应段落，保持锚点、计数与双语一致（未改公开 API 时不改契约与版本承诺）。
- [ ] T017 按 [quickstart.md](quickstart.md) 在干净工作树对固定三版 Neovim（`0.12.0`、`0.12.7`、`0.13.0`）逐层执行本地完整验收（离线无头 + 附着 `plain`/`ui2` + `tests/test_compat_ui2.lua` + 实验网格 + 本地 PTY + 离线 `tmux` + `:terminal` 共存 + 5 类基线），核验 `stylua --check .`、`sh -n`、`python3 -m py_compile`、Markdown 链接与 `git diff --check` 全过。
- [ ] T018 发起 PR 后核对 `ci.yml` 在 PR 与合入主干两次事件上的实际检出 SHA 并验证通过；手动触发一次 `compat-bench.yml` 验证 `stress`、`nightly` 与 `macos-latest` 作业跑通并分层归档报告；确认合入 `main` 后不创建新版本标签（当前正式发布维持 `v0.2.0`）。

## 依赖与追踪

- **依赖顺序**：`T001 → (T002 ∥ T003) → T004`。阶段二 `T004 → T005 → T006 → T007`（同改 `tests/test_real_scenarios.lua` 顺序执行），`T008` 可在 `T003` 后与 `T005`–`T007` 并行。阶段三 `T009 → T010 → T011`（`T009` 可在 `T003` 后与阶段二并行）。阶段四 `T007 → T012`，随后 `(T008 ∧ T010 ∧ T012) → T013`。阶段五 `T013 → (T014 ∥ T015) → T016 → T017 → T018`。

| 需求 | 成功标准 | 对应任务 | 验收入口 |
| --- | --- | --- | --- |
| FR-001、FR-002 | SC-001 | T002、T004–T007、T017 | [A · 离线场景与基线](quickstart.md#layer-a) |
| FR-006 | SC-002 | T003、T008、T017 | [A · 离线场景与基线](quickstart.md#layer-a) |
| FR-003 | SC-003 | T003、T009、T017 | [C · PTY 与 tmux](quickstart.md#layer-c) |
| FR-004 | SC-004 | T010、T011、T017 | [C · PTY 与 tmux](quickstart.md#layer-c) |
| FR-005 | SC-005 | T003、T012、T013、T017 | [B · 附着 UI 与探针](quickstart.md#layer-b) |
| FR-007、FR-008 | SC-006 | T001、T014–T018 | [E · 双层 CI](quickstart.md#layer-e) |
