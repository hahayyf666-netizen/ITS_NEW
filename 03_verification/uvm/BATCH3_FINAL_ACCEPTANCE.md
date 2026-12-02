# ITS 第三批最终验收

2026-12-02 · ModelSim SE-64 2020.4 · UVM 1.1d

**43/43 用例符合预期，原始功能覆盖 485/485（100.00%）。** 43 项包括此前的 37 项、五项非法描述符和一个 Slot 1 复用场景。原有 single_tu 同时承担 End 物理写入检查。全部 43 个 UCDB 来自本轮；S03/S04 独立 TB 和故障变异只提供验证证据。未应用 FSM 或功能覆盖排除。Q01–Q06 仍 OPEN，`official_equivalence=NOT_PROVEN`。

[最终冻结](FINAL_COVERAGE_FREEZE.json) · [原始证据目录](evidence/final_closure/) · [V2 历史冻结](COVERAGE_V2_FREEZE.json) · [第二批 FSM 证明](BATCH2_FSM_REACHABILITY.md) · [原 Slot 0 复位验收](BATCH3_RESET_ACCEPTANCE.md)

## 1. 五项非法描述符

每例使用独立仿真和复位，只发一次有效描述符，采样时刻均为 15,000 ps。Checker 保持观察 FIFO 的读写指针与深度、Slot 状态、输入请求、输出有效和 done。下一沿必须出现 sticky protocol_error，UVM 只接受一次指定的 ITS_PROTOCOL_ERROR。周边计数分别核对，accepted_tus、完成 TU、输出 beat 和待完成数均为 0，未发生驱动超时。

| 用例 | 描述符 | 实际拒绝项 | 独立 UCDB 表达式命中 |
| --- | --- | --- | ---: |
| neg_axis_h_type3 | 00c204 | 4×4，H 类型 3 | 1 |
| neg_axis_v_type3 | 030204 | 4×4，V 类型 3；形状与 H 合法 | 1 |
| neg_axis_h64_non_dct2 | 004240 | 64×4，H 为 DCT-VIII | 1 |
| neg_axis_v64_non_dct2 | 012004 | 4×64，V 为 DCT-VIII；形状与 H 合法 | 1 |
| neg_lfnst_v_axis | 110204 | 4×4，LFNST 打开，两轴基础校验通过，V 为 DCT-VIII | 1 |

[每例 vcover 表达式报告](evidence/final_closure/details/)进一步核对了 RTL 的拒绝项。V 用例在形状和 H 成立时命中 V 失败项；LFNST 用例在基础描述符合法、H 为 DCT-II 时命中附加 V 限制。将 H 负例改送合法的 4×4 DCT-II 后，Checker 在 DUT 实际接受时触发 FINAL_AXIS_STATE。

## 2. 末数据与 End 同拍

原 `single_tu` 完成一个 TU、四个输出 beat，数据和 done 错误均为零。Checker 用 4×4 系数栅格地址独立推导 bank 和本地地址，然后查询实际写口和 RAM 数组。

| 采样时刻 ps | 物理检查 |
| ---: | --- |
| 2,071,000 | E：`input_fire && input_end_fire`。锁存 Slot 0、bank 0、本地地址 48、payload `0x7fff`。 |
| 2,073,000 | E+1：命令 commit，目标 Slot 仍为 FILL，End pending，禁止同沿 Bind。Data、Valid 同 bank 同地址写入，data 为原 payload、valid 写 1；其他写口无写入。|
| 2,075,000 | E+2：直接读回本地物理数组，核对数据和有效位；Slot 已 READY，pending 解除。|

核对使用四态比较。[四项仿真变异](evidence/final_closure/FINAL_MUTATIONS.json)分别篡改 Checker 的写使能、地址、payload（注入 X）和 tag 观察值，均在正确的 commit 周期被对应检查拦截。独立 S03/S04 复跑见 [独立结构化结果](evidence/final_closure/FINAL_STANDALONE.json)，另行检查下一 TU 的 Bind 屏障与输出顺序。

## 3. Slot 1 复位恢复

| 时刻 ps | 实际事件及检查 |
| ---: | --- |
| 4,134,000 | 在 Slot 0 输出被暂停、Slot 1 READY 时复位。直接观察 Slot 1 的 bank 0 地址 0，tag=1，payload=512。 |
| 6,211,000 | 新 Slot 0 已占用，另一笔恢复 TU 的描述符发生实际 Bind，选择 Slot 1。 |
| 8,261,000 | Slot 1 的四个 bank 各观察 1,024 个地址的 tag 清零写并在下一拍读回，共 4,096 个物理 tag；旧地址 payload 仍为 512，tag 为 0。此后该零输入 TU 的 End 被接受。 |
| 8,779,000 | Slot 1 在第 8 个恢复输出 beat 上结束。 |

复位前已有三个输出 beat；复位后依次得到 Slot 0 的四拍和 Slot 1 的八拍，全零且各有一个末拍 done。总计 15 个接受 beat、2 个完成 TU、0 项数据和 done 错误。在第一个真实 scrub 读回沿翻转观察到的 Slot 1 tag，Checker 触发 FINAL_SLOT1_TAG。两种槽位的 scrub 证据分别登记。

## 4. 功能覆盖和八个历史开放项

| V2 Bin | 本轮覆盖次数 | 主见证 |
| --- | ---: | --- |
| descriptor_fifo.3 | 2 | S01、S02 |
| end_full_bind.0 | 1 | S01 |
| end_full_bind.1 | 1 | S02 |
| end_arrival.7 | 2 | S02、C13 |
| reset_stage.0 | 1 | R2 |
| reset_stage.2 | 1 | R3 |
| reset_stage.5 | 1 | R5 |
| reset_stage.7 | 2 | R4、Slot 1 复用 |

21 组原始 485 项均命中。历史 V2 为 30/30、477/485（98.35%）；历史 B3 的 25 项和 56 bin 属于更早一版覆盖模型。E04 的末拍背压在 V2 已有三个深度项，本轮 `last_depth1/2/3plus` 分别为 93、10、9。原清单 E04 已补充对应证据，沿用既有用例。

## 5. 代码覆盖与缺口

范围为 `-du=unified_its_wrapper`，同轮 43 个用例的 UVM UCDB 合并。不与 D1 全设计结果合并。

| 指标 | 命中/总数 | 覆盖率 |
| --- | ---: | ---: |
| 语句 | 844/892 | 94.61% |
| 分支 | 379/424 | 89.38% |
| 条件 | 92/135 | 68.14% |
| 表达式 | 118/161 | 73.29% |
| Wrapper 断言 | 27/27 | 100.00% |
| FSM 状态 | 9/9 | 100.00% |
| FSM 转移 | 14/26 | 53.84% |
| 翻转 | 2153/5229 | 41.17% |

有 48 个语句、45 个分支未命中，逐条见 [UVM_GAPS.csv](evidence/final_closure/UVM_GAPS.csv)。下面按当前 RTL 的行号归因，合计与 CSV、vcover 总表一致。

| 源码范围与类别 | 语句 | 分支 | 归因 |
| --- | ---: | ---: | --- |
| 841–897，scan_row / scan_col | 21 | 20 | 这两个函数仅有定义，无调用点 |
| 736/750/764/921，索引函数 default | 4 | 9 | 合法配置下的回退与工具附带分支项，保留原分母 |
| 1327–1354，LFNST 数据保护 | 4 | 4 | 断言失败动作，正常激励未触发 |
| 1507，fill commit 下的 scrub 保护 | 0 | 1 | 保护前置条件未命中，保留待判 |
| 2143–2178，H raw capture tail | 11 | 2 | 目标条件在 UVM 未命中，历史 D1 的 force 见证仅作白盒证据 |
| 2502–2505，内部错误上报 | 2 | 4 | kernel/LFNST 内部错误保护，外部非法描述符走另一条上报路径 |
| 2578–2717，状态机备用与 default | 6 | 5 | 第一拍直达 DRAIN 的备用臂及 default，第二批不变量覆盖相应前置条件 |

剩余 12 条 FSM 转移都在第二批证明清单中。本轮新增一次 R5 的 `K_V_WAIT_COMMIT -> K_IDLE`（ID 11），由 [R5 单例 UCDB 报告](evidence/final_closure/details/b3_reset_last_v_r5.txt)核对。该命中计入复位引发的状态变化，第二批对连续非复位采样沿的归纳边界仍适用。43 个条件项、43 个表达式项和 3,076 个翻转项仍为原始缺口，工具逐项结果见[详细报告](evidence/final_closure/coverage_uvm_details.txt)，本轮没有把它们统一判为不可达。

## 6. 自检和历史冻结

[独立自检档案](evidence/final_closure/selftests/)包含分类器 74/74、A5 46/46、final_phase 10/10、H 采样变异、B1 grant、复位证据解析器（4 个正例、44 个变异）、Observer 5/5 和最终冻结门禁 5/5。最终门禁自检覆盖合并 UCDB 损坏、缺轴校验见证、重复用例和伪造覆盖总数。

B3 历史门禁在原输入复原后为 FREEZE INTACT，其自检 19/19，历史复现路径 8/8。原 V2 冻结文件保持相同 SHA-256，其 128 个原始产物哈希吻合，历史门禁自检 7/7。旧 V2 的完整门禁还要求本地 checkout 对应原始字节指纹，历史 UVM 顶层文件的原始字节指纹未能从 Git 单独复原。本轮的最终门禁复验独立通过。

## 7. 复验与复跑

在 UVM 目录运行以下命令。第一条只读复验 Git 中的日志、结构化结果和 UCDB，复算 485 项覆盖结果。第二条在新的空目录完成 ModelSim 回归、合并、故障变异和 S03/S04 独立复跑，并输出该次运行独立的冻结。

```text
python run_final_closure.py --check
python run_final_closure.py --run C:/temp/its_final_replay
```

原始日志、结果、配置与向量快照、独立报告、输入与合并 UCDB 均已入档。Run ID 和命令见 [RUN_MANIFEST.json](evidence/final_closure/RUN_MANIFEST.json)，SHA-256 见 [FINAL_COVERAGE_FREEZE.json](FINAL_COVERAGE_FREEZE.json)。本轮输入指纹为 `f306ca2ef3b990ca`。每次复跑的 Run ID、时间和 UCDB 容器哈希独立记录。当前分支已知起点为 `bd1144f`；生产 RTL 与其一致，原 V2 Freeze 保留。500 MHz 时序与 VTM 原生 C++ Oracle 保持独立跟踪。
