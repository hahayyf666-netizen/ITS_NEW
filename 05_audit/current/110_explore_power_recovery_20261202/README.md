# Explore 同一布线结果的功耗复验

Vivado 2025.2 成功打开原始 Explore 布线后的 DCP，在同一会话生成了功耗、布线状态和时序复核报告。复验前后的 DCP SHA-256 一致，布线状态报告和原报告的 SHA-256 一致。该证据解除 109 号归档的同路由功耗待验项。原先的验收文件保留为历史记录。

| 核验项 | 本轮结果 | 证据 |
| --- | --- | --- |
| 功耗 | 总计 1.595 W，动态 1.136 W，静态 0.459 W | [原始功耗报告](explore_power.rpt) |
| 核心级时序 | 500 MHz，Setup WNS +0.010 ns，Hold WHS +0.007 ns，失败端点均为 0 | [时序复核](timing_summary.rpt) |
| 核内复位路径 | Recovery +0.010 ns，Removal +0.111 ns | [时序复核](timing_summary.rpt) |
| 布线 | 43,652 个可布线网络全部完成，错误 0 | [布线状态](route_status.rpt) |

功耗采用 vectorless 估算，报告置信等级为 Medium，未加载仿真翻转活动。范围为核心级 FPGA 实现，板级签核与官方等价性沿用原归档口径。

崩溃复跑的 Windows Code Integrity 事件表明 Smart App Control 拦截了 Vivado 的 `kintexuplus.dll`。经授权关闭 Smart App Control 后，复验期间未再记录 Vivado 相关的 3077 或 3033 事件，Vivado 退出码为 0。

[原始证据归档](../109_final_acceptance_20261202/README.md) · [结构化复验记录](SAME_ROUTE_POWER_RECHECK.json) · [Vivado 日志](vivado.log) · [复现 Tcl](report_explore_power.tcl) · [文件哈希](SHA256SUMS.txt)
