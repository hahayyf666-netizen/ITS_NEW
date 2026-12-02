# ITS_NEW 最终工程验收记录

**HOLD_INCOMPLETE_SAME_ROUTE_POWER_EVIDENCE**

验收源码为 `ac70ed5d0f699c11de8cd907ed7903843ae7421b`，分支为 `dv/d10-checker-hardening`。最新 RTL 已通过完整功能复验，以及 registered-neighbor 核心级 500 MHz 的时序复验。通过时序的 Explore 路由缺同一路由的功耗报告，工程总验收暂缓。 [结构化状态](FINAL_PROJECT_ACCEPTANCE.json) · [输入指纹](SOURCE_SHA256SUMS.txt)

## 已完成

| 项 | 实测结果 |
| --- | --- |
| UVM 最终冻结 | 43/43 符合预期，485/485 原始 Bin 命中，八个历史开放 Bin 全中，170 个冻结产物 SHA-256 核对通过 |
| 独立协议验证 | normal / SYNTHESIS 模式各 19/19 End Attribution，S01–S04 各 4/4 |
| 全量功能 | 42/42 正向仿真。重新编译的 C++17 原生 VTM Oracle 覆盖 667 个主变换用例（369 标准、298 补充）和 352,896 个数值，两种工程参考模型逐值一致并由 RTL 针对同一语料比对 |
| 对照 | 移除绑定屏障，S03/S04 在两个模式下均按预期失败。旧 RTL 的 19 项对照两个模式均为预期 8 PASS / 11 FAIL。旧空间缺陷对照在 64×64 检出 2,048 个错误点 |
| wrapper 代码覆盖 | 语句 94.61%、分支 89.38%、条件 68.14%、表达式 73.29%、断言 100%、FSM 状态 100%、FSM 转移 53.84%、翻转 41.17%。剩余 48 个语句及 45 个分支分类归档 |

物理和功能脚本在同一个 Git checkout 取源，执行前后源文件相同。二者共用的 RTL、ROM 字节 SHA-256 一致，最新 Wrapper SHA-256 为 `1f5a051d42dc2784f9a1f9dcc66b3900e6ef556f2e1b49d32ff800808051eefd`。UVM 冻结的原字节指纹与规范化指纹分别核对。 [UVM 源码绑定](UVM_RECHECK.json) · [完整功能](FUNCTIONAL_CLOSURE.json) · [42 项仿真](REPAIR_FUNCTIONAL_QUALIFICATION.json) · [原生参考](functional/FULL_SPATIAL_REFERENCE.json) · [代码覆盖缺口](CODE_COVERAGE_GAP_REVIEW.md)

原生参考初次生成的可执行程序在空输入也因 `0xC0000005` 退出。GCC 8.3 的首次重跑遇到 Windows 链接器插件加载问题。改用本机原生路径后，最终完整批次在新目录从源码重新编译并通过。原生 VTM 的范围是主 V/H 变换，LFNST 前处理采用工程选定的布局模型。 [工具链记录](functional/toolchain_probe.log)

## 物理证据

Vivado 2025.2，器件 `xcku5p-ffvb676-2-e`，`step12f_registered_neighbor_harness`，2.000 ns。两种实现使用本轮同一个综合 DCP 和相同的 XDC。

| 运行 | WNS / TNS / Setup 失败端点 | WHS / THS / Hold 失败端点 |
| --- | --- | --- |
| 默认 | −0.003 ns / −0.013 ns / 6 | +0.008 ns / 0 / 0 |
| Explore | **+0.010 ns / 0 / 0** | **+0.007 ns / 0 / 0** |

Explore 的 43,652 个可布线网络全部布线完成，routing errors 为 0。Setup/Hold 裕量处于 10 ps / 7 ps 的边缘范围。原始 timing reports 各列出 100 条从二级同步释放寄存器到 DUT 异步控制端的 Recovery 或 Removal 路径，报告中最差裕量分别是 +0.010 ns / +0.111 ns。外部 `rst_n` 无 input delay，harness 源端和接收端寄存器直连外部复位。当前时序证据范围为核内已约束路径。核心级 `check_timing` 的无时钟和无约束内部端点均为零。NSTD-1、UCIO-1 保留原严重度，板级与封装级仍在此前范围之外。 [Explore Setup](physical/explore/report_timing_summary_postroute.rpt) · [Explore Hold](physical/explore/report_timing_hold_summary_postroute.rpt) · [Recovery/Removal 提取](PHYSICAL_RESET_PATHS.json) · [check_timing](physical/explore/report_check_timing_postroute.rpt) · [DRC](physical/explore/report_drc_postroute.rpt) · [布线](physical/explore/report_route_status.rpt)

默认实现的资源为 26,160 CLB LUT、19,886 CLB Registers、320 DSP 和 0 BRAM Tile。默认实现的 vectorless 功耗估算为 1.599 W，置信等级 Medium。Explore 的诊断拓扑统计为 26,149 CLB LUT、21,521 CLB Registers、320 DSP 和 0 BRAM Tile。该统计来自 STA 缓存省略副本，原始 DCP 及布线报告保留，工具发出了归档完整性警告。功耗估算只归属默认实现。 [默认资源](physical/default/report_utilization_postroute.rpt) · [默认功耗](physical/default/report_power_postroute.rpt) · [Explore 资源诊断](physical/recovery_attempts/explore_topology_utilization.rpt)

## 验收阻塞与最小补救

Vivado 重开通过时序的 routed DCP 时在读取或重建 STA 数据时以 Windows `0xC0000005` 退出。保持相同布线数据的单线程功耗诊断也在 `report_power` 崩溃。为合并同路由报告而做的单会话重跑，在首次综合后 STA 就复现了访问冲突。同候选的完整物理报告集合无法冻结。 [重开失败](physical/recovery_attempts/reset_explore.log) · [单线程功耗失败](physical/recovery_attempts/physical_explore_ppa_single.log) · [单会话失败](physical/recovery_attempts/physical_live_explore.log)

最小补救是在 STA 稳定的 Vivado 2025.2 环境用同一提交、同一器件和 2.000 ns XDC 复跑 Explore，在同一实现会话内写出 timing、DRC、reset、utilization 和 power，再按阈值核对。其中原默认实现的失败记录和当前 Explore 的有效通过记录应继续保留。 [单会话复跑入口](physical/single_session_replay.tcl) · [物理源码与 DCP 指纹](PHYSICAL_SOURCE_MANIFEST.json)

## 规格边界

| ID | 当前工程选择 | 状态 |
| --- | --- | --- |
| Q01 | 描述信息 22 位，包含 [21:20] | OPEN |
| Q02 | 独立 End 归属于已接收描述符，按接收顺序消费 | OPEN |
| Q03 | bit depth 10、range 15、V/H shift 7/10、中间 signed16 饱和 | OPEN |
| Q04 | signed10 饱和映射 | OPEN |
| Q05 | LFNST-off 的工程 H/V 矩阵含 169 个配置 | OPEN |
| Q06 | 正方形 4×4、8×8 使用选定扫描前八项，其他支持形状按 16 项 | OPEN |

`official_equivalence=NOT_PROVEN`。 [规格台账](../src/01_docs/current/SPEC_CLARIFICATIONS.md)

## 复现与归档

检出 `ac70ed5`，以同一 checkout 提供六个生产 RTL、VTM 和 ROM；输出均使用新目录。在当前工具环境已通过的路径如下。

```powershell
python 03_verification/uvm/run_final_closure.py --check
$cxx = 'D:\AMDDesignTools\2025.2\tps\mingw\8.3.0\win64.o\nt\bin\g++.exe'
$env:PATH = (Split-Path -LiteralPath $cxx) + ';' + $env:PATH
python 03_verification/step12d_engineering/run_functional_closure.py --evidence-dir C:/temp/its_final_functional --modelsim-bin D:/software/Modelsim/win64 --license-file D:/software/Modelsim/LICENSE.TXT --compiler $cxx
New-Item -ItemType Directory -Force 03_verification/sim | Out-Null
foreach ($n in @('rom_coeffs.hex','lfnst_coeffs.hex','lfnst_packed_coeffs.hex')) {
    Copy-Item -LiteralPath "02_rtl/rtl/$n" -Destination '03_verification/sim'
}
pwsh -File 03_verification/vivado/run_step12f_registered_neighbor.ps1 -EvidenceDir C:/temp/its_final_physical
```

Explore 使用 `STEP12F_R5E_DCP` 指向同轮 postsynth DCP，`STEP12F_R5E_DIAG_DIR` 指向新目录，Vivado batch source 为 `03_verification/vivado/run_step12f_registered_neighbor_impl_diag.tcl`。DCP 保存于独立运行目录。本目录为本地候验归档，历史冻结与生产 RTL 保持原样。 [全部证据哈希](EVIDENCE_SHA256SUMS.txt) · [证据文件索引](EVIDENCE_INDEX.json)
