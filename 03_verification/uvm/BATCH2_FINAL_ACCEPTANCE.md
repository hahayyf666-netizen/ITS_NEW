# ITS Code Coverage Closure 第二批最终验收

第一批 RTL 清理提交为 3e13c3d，第二批断言与可达性提交为 7847f9c。本次补齐第二批的自检来源、断言报告和复跑入口，第三批仅形成只读计划。

## 1. 源码身份

两提交的 unified_its_wrapper.sv Git blob 均为 4ee685b5fe28c0512c89c38b4e7e83ad05739d78。从 3e13c3d 到 7847f9c，02_rtl 没有文件差异。本次工作区的 RTL SHA-256 仍是 1f5a051d42dc2784f9a1f9dcc66b3900e6ef556f2e1b49d32ff800808051eefd。原 COVERAGE_V2_FREEZE.json SHA-256 为 84baf2ebd8f58343ce690381e51224a4a4bd17609f14e9ef99c323a68de10379，历史 V2 报告和 UCDB 沿用原件。

## 2. Checker 自检

[独立测试顶层](its_kernel_phase_checks_selftest_tb.sv)只实例化观察模块，单一用例在独立的 vsim 进程内驱动观察端口。合法对照执行 V/H 两遍，再观察一个完成 TU。测试顶层与观察器编译到一个独立临时 work 库，四个负向用例各启动一次仿真，按实际诊断判定。自检不生成 UCDB。

| 场景 | 见证与预期拦截 | 结果 |
| --- | --- | --- |
| legal | V/H 的合法 START → FEED → DRAIN，末拍完成一笔 TU | PASS |
| idle_run | V_START 且 running=0，FATAL 来自 a_idle_without_run | PASS |
| lfnst_overlap | V_START 且 running=lfnst_running=1，FATAL 来自 a_lfnst_exclusive | PASS |
| skip_feed | 跳变 V_START → V_DRAIN，独立 Checker 报 illegal phase change 1 -> 3 | PASS |
| early_token | 合法进入 FEED，但未接受或提交末组，独立 Checker 报 duplicate or premature completion token | PASS |

[CHECKER_SELFTEST.json](evidence/batch2_checker_selftest/CHECKER_SELFTEST.json)包含逐例日志、测试源和脚本哈希、工具版本、预期标签和判定明细。每个负向用例都验证着陆后的具体 FATAL、指定场景的注入标记以及工具摘要；已知断言标签另外验证 scope。ModelSim 对这些 FATAL 实际返回 0，以诊断行判断是否命中而非依赖退出码。此前 scratch 自检第五项检测 FEED 状态早到，本次明确改为在 FEED 阶段注入早到 token，直接验证不同的错误机制。

在本目录从命令行复跑五例并保存到独立目录：

    python run_kernel_phase_checks_selftest.py --out C:/temp/its_batch2_checker_replay

## 3. SVA 与原 Wrapper 的独立报告

15 条 SVA 分别验证运行所有权、LFNST 阶段互斥和交接、两遍主变换的接收与提交顺序。过程式 Checker 另行检查非复位状态图、每个向量的事件账本以及外部 TU 完成，不使用 SVA 判定结果。

- work.unified_its_wrapper 原有断言 **27/27**（100.00%，合并 30 项 UVM）。[原始报告](evidence/batch2_checker_selftest/wrapper_assertions.txt)
- work.its_kernel_phase_checks 新增断言 **15/15**（100.00%，合并 30 项 UVM；单例 sweep 同为 15/15），报告中失败均为 0。[逐条统计、场景、UCDB](evidence/batch2_checker_selftest/BATCH2_ASSERTION_COVERAGE.md)

vcover 2020.4 的 Pass Count/Failure Count 按原报告保存。实际使用的报表没有逐上升沿 attempt 或逐沿 success 字段。每条断言都能从同一轮 sweep 日志取得正的前置条件计数。15 个计数与初次验收报告逐条一致。不存在仅凭空真评估作验收的条目。逐条机器可读版本见 [BATCH2_ASSERTION_COVERAGE.json](evidence/batch2_checker_selftest/BATCH2_ASSERTION_COVERAGE.json)。

报表使用独立输出目录的第二轮完整回归。用以下入口重建回归并导出报告：

    python batch2_fsm_evidence.py C:/temp/its_batch2_uvm_replay --run
    python export_batch2_assertions.py C:/temp/its_batch2_uvm_replay --out C:/temp/its_batch2_assertion_replay

导出脚本先复验 30 例的日志、结构化结果、输入指纹和输入/合并 UCDB 哈希。导出的 sweep UCDB 和 30 例合并 UCDB 分开命名，三份原始 vcover 输出按设计单元可核查。

## 4. 覆盖与可达性边界

- ModelSim SE-64 2020.4 + UVM 1.1d，两轮各 **30/30 符合预期**。sweep 完成 **369 TU、45,636 beat**。保留 [同轮 FSM 回归摘要](evidence/batch2_checker_selftest/BATCH2_FSM_EVIDENCE.json)及 [sweep 原始日志](evidence/batch2_checker_selftest/regress_sweep.log)。
- 功能覆盖 **477/485（98.35%）**，与原始 V2 各 bin 计数一致。原始 FSM 状态 9/9，原始 FSM 转移 **13/26（50.00%）**。
- [13 项逐项 RTL 推导](BATCH2_FSM_REACHABILITY.md)是正常非复位采样沿上的可达性证明。复位事件单独记账，例如 v2_reset_h 复位前上一拍为 V_WAIT_COMMIT，v2_reset_dual 为 V_START。13 项留在原始覆盖分母，全部待审核，未应用 exclusion。
- 500 MHz 时序继续单独跟踪。第三批只读审查见 [实施计划](BATCH3_IMPLEMENTATION_PLAN.md)。

[第二次独立自检](evidence/batch2_checker_selftest/CHECKER_SELFTEST_REPLAY.json)保留 5/5 汇总及逐例日志哈希。完整的五例原始日志来自首次运行。首次发布的 [SHA256SUMS](evidence/batch2_checker_selftest/SHA256SUMS.txt) 对应提交 568a31a 的审阅快照，本轮修订材料另见 [补充 SHA-256 清单](evidence/batch2_checker_selftest/BATCH2_RECHECK_SHA256SUMS.txt)。
