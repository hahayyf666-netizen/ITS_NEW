# ITS_NEW 候验证据归档

108 份证据按原始字节保存，对应测试源码 `ac70ed5`。总验收状态为 `HOLD_INCOMPLETE_SAME_ROUTE_POWER_EVIDENCE`。

| 审核项 | 证据 |
| --- | --- |
| 全量功能 | [FUNCTIONAL_CLOSURE.json](FUNCTIONAL_CLOSURE.json) |
| 原生 VTM | [FULL_SPATIAL_REFERENCE.json](functional/FULL_SPATIAL_REFERENCE.json) |
| 源码和 DCP 指纹 | [PHYSICAL_SOURCE_MANIFEST.json](PHYSICAL_SOURCE_MANIFEST.json) |
| Explore Setup / Recovery | [Setup 原始报告](physical/explore/report_timing_summary_postroute.rpt) |
| Explore Hold / Removal | [Hold 原始报告](physical/explore/report_timing_hold_summary_postroute.rpt) |
| 复位路径摘要 | [PHYSICAL_RESET_PATHS.json](PHYSICAL_RESET_PATHS.json) |
| Vivado 实现 | [Explore 实现日志](physical/explore/vivado.log) |
| 功耗 | Explore 未生成报告。[单线程失败日志](physical/recovery_attempts/physical_explore_ppa_single.log) · [默认实现的功耗报告（1.599 W）](physical/default/report_power_postroute.rpt) |
| 完整性 | [证据索引](EVIDENCE_INDEX.json) · [原始 SHA-256 清单](EVIDENCE_SHA256SUMS.txt) |

原样保存的验收与缺口报告中的 `../src/` 指向本地工作树。GitHub 对应资料见 [UVM 冻结证据](../../../03_verification/uvm/evidence/final_closure/)、[FSM 可达性证明](../../../03_verification/uvm/BATCH2_FSM_REACHABILITY.md)和[规格台账](../../../01_docs/current/SPEC_CLARIFICATIONS.md)。
