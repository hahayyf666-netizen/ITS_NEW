# ITS Code Coverage Closure 第二批验收

本批次覆盖 kernel_phase_q 的所有权、LFNST 交接以及两遍主变换的输入提交时序。生产 RTL 沿用第一批清理后的字节，测试平台仅观察内部信号。当前 13 项为审核候选，未应用 coverage exclusion。500 MHz 证据单独保留。

## 1. Kernel Run 与 IDLE

本文的 W 表示第二批使用的统一 wrapper，K 表示 P4 kernel，L 表示 LFNST engine。周期记号 E 指 DUT 上升沿采样的旧值。该沿的 NBA 更新在 E+1 成为断言看到的状态。

- 复位 W1713–1714 同时写入 run=0 与 IDLE。非复位时，W2420–2421 的普通 TU 准入和 W2540–2541 的 LFNST 交接成对写入 run=1 与 V_START。LFNST 准入 W2454–2457 成对维持 run=0 与 IDLE。H 写回结束 W2705–2709 才正常撤销 run 并写入 IDLE。
- W2569 的 dispatch 只在 run=1 时执行。由复位出发，所有显式赋值都落在九个枚举态。实际进入 dispatch 时来源为八个非 IDLE 枚举态，所以 W2717 的 default 不可由这些合法态触发。各正常活动态仅保持 run，或在 H_WAIT_COMMIT 完成时成对退出。
- 因此从复位出发，run=0 与 IDLE 在每个正常采样沿等价。此归纳以正常 RTL、合法参数和无状态故障注入为边界。

## 2. LFNST 与 Kernel 互斥

- W1219–1226 要求 run、lfnst_run、output_active、scrub_active 均低才准入。LFNST 启动走 W2450–2463，沿 E 后持有 lfnst_run=1 和 run=0，phase 处于 IDLE。只要 lfnst_run=1，自然阻塞下一个 compute_valid。
- W2507、W2538–2543 只在 LFNST 持有所有权并采到 lfnst_done 时交接。采样沿 E 的状态仍为 IDLE，只有 E+1 才见到 lfnst_run=0、run=1、V_START。W1237–1242 的 kernel_start 可在 E+1 首次发出。
- 物理 busy 单独观测。L152–154 包含流水和输出有效位。L285–292 在最后一级结果形成时同时注册 out_valid 和 done，L231–233 下一沿把这两个脉冲清掉。固定流水按顺序运行，最后组后没有额外组。E 上旧的 LFNST out_valid 可仍为高，此时 wrapper 刚准备交接，kernel 还未采到 start。反向准入还需上一 TU 结束输出，kernel 的最终 done 在 K882–883 发出，wrapper 经过 H_WAIT_COMMIT 才开放输出，compute_valid 再等输出结束。
- 断言分别检查 wrapper 所有权和两引擎 busy。所有权推导是第 4 节 LFNST 类缺口的依据。

## 3. START → FEED → DRAIN

W596–645、W769–781 为合法尺寸、轴类型和支撑尺寸提供下界，至少有一组四路输入。K306–318 要求 start_accept 或已打开加载来接受输入，首组可与启动同拍，也是最早可能成为末组的情况。

| 采样沿 | 最短事件链 | 可见 phase |
| --- | --- | --- |
| E | start 接受，末组也接受。W2032–2033 注册 start_sent，K517–531 把末组写入 ingress 寄存器 | START，start_sent 仍低 |
| E+1 | W2582–2583 / W2662–2663 读到 start_sent 后排定 FEED。K296–298、K334、K540–542 用旧 ingress 提交末组并注册 vector_done | START，token 仍低 |
| E+2 | W2587–2589 / W2667–2670 在 FEED 中读到 token，排定 DRAIN | FEED，token 高 |
| E+3 | 状态更新已经可见 | DRAIN |

若末组比 start 晚 k 拍接受，末组提交及 token 各后移 k 拍，FEED 仍在起始后的 E+2 可见。START 中没有前一向量残留 token。前一向量须经过 FEED 消费 token、DRAIN 采到 kernel_done，才能回到该轴的 START。首次 V 起于复位后的准入或上一 TU 完成之后，首次 H 还经过 V 写提交屏障。P4 K540–542 默认逐拍清 token，产生 token 的最后一次提交早于该向量的最终结果输出 K882–883。以上覆盖正常运行周期，复位取消在途属性并清空检查器账本。

## 4. 13 项未命中转移及审核候选

编号、赋值行来自本轮 ModelSim 报告，W 行号对应保留第一批清理后的实际源码。13 项均为**从复位可达状态出发、连续两个非复位采样沿之间结构性不可达**。这是源代码归纳，可由动态监测交叉验证。范围之外包括异步复位状态跳转、X 注入、非法状态注入和单独实例化 P4 时的其他调度策略。

| ID | 未命中边 | 目的状态赋值与触发 | 周期级推导 |
| --: | --- | --- | --- |
| 1 | V_START → V_DRAIN | W2580，运行中的 V_START 采到 vector_done | 最短同拍启动末组在 E 接受，E+1 提交时状态仍为 START、token 仍低，E+2 token 与 V_FEED 同时可见。前一向量 token 已在重启前清除。 |
| 4 | V_FEED → V_START | W2541，lfnst_run 且 lfnst_done。W2604 另能从 V_DRAIN 重启 V。 | E 若为 V_FEED，则 run=1、lfnst_run=0，交接无效。W2586–2589 到 E+1 只能保持或进 V_DRAIN。 |
| 5 | V_FEED → IDLE | W2455，LFNST 准入。W2709 另能从 H_WAIT_COMMIT 正常退出。 | E 若为 V_FEED，则 run=1 禁止准入，phase 也不是 H_WAIT_COMMIT。W2586–2589 到 E+1 保持或进 V_DRAIN。 |
| 8 | V_DRAIN → IDLE | W2455，LFNST 准入。W2709 另能从 H_WAIT_COMMIT 正常退出。 | E 若为 V_DRAIN 则禁止准入。W2592–2612 未完成保持，完成后到 E+1 只有 V_START 或 V_WAIT_COMMIT。 |
| 10 | V_WAIT_COMMIT → V_START | W2541，LFNST 完成。W2604 是 V_DRAIN 的重启臂。 | E 的 V_WAIT_COMMIT 持有 run，排斥 LFNST。W2616–2642 未满足 V 提交屏障则保持，满足后 E+1 为 H_START。 |
| 11 | V_WAIT_COMMIT → IDLE | W2455，LFNST 准入。W2709 是 H 写完才释放。 | E 的 V_WAIT_COMMIT 禁止准入且尚未进入 H 结束臂。W2616–2642 到 E+1 保持或进 H_START。实际复位可中止这个阶段，本轮 v2_reset_h 就观测到了此前置状态。 |
| 13 | H_START → H_DRAIN | W2649，运行中的 H_START 采到 vector_done | 等待 H 读响应只推迟 E 的 start。start 与末组同拍时，E+1 等待提交，E+2 看到 H_FEED 与 token，E+3 才到 H_DRAIN。 |
| 14 | H_START → V_START | W2541，LFNST 完成。W2421 普通 TU 准入及 W2604 同轴 V 重启也都能写 V_START。 | E 的 H_START 持有 run，准入与交接均无效；也不是 V_DRAIN。第 3 节排除直达 DRAIN，W2645–2663 到 E+1 只能保持或进 H_FEED。 |
| 17 | H_FEED → V_START | W2541，LFNST 完成 | E 的 H_FEED 持有 run，交接与普通准入被排斥。W2666–2674 到 E+1 保持或进 H_DRAIN。 |
| 18 | H_FEED → IDLE | W2455，LFNST 准入。W2709 是 H_WAIT_COMMIT 退出。 | E 的 H_FEED 令 compute_valid 为 0，也不能执行 H_WAIT_COMMIT 的本地退出。W2666–2674 到 E+1 保持或进 H_DRAIN。 |
| 21 | H_DRAIN → V_START | W2541，LFNST 完成 | E 的 H_DRAIN 持有 run，交接与新准入均无效；W2677–2702 未完成保持，完成后 E+1 只能为 H_START 或 H_WAIT_COMMIT。 |
| 22 | H_DRAIN → IDLE | W2455，LFNST 准入。W2709 是 H_WAIT_COMMIT 退出。 | E 位于 H_DRAIN 时仍持有 run。最终 H 向量完成只排定 H_WAIT_COMMIT，必须在该态另一个沿确认写回才可退出到 IDLE。 |
| 24 | H_WAIT_COMMIT → V_START | W2541，LFNST 完成。W2421 是普通新 TU 准入。 | E 的旧 run=1，故同一沿不能准入或交接。W2705–2714 到 E+1 保持或进入 IDLE 并启动输出。再一个 TU 只能等输出结束后从 IDLE 开始。 |

表中 5 条归于 LFNST 准入写 IDLE，6 条归于 LFNST 完成写 V_START，2 条归于 START 的备用直达 DRAIN 臂。全部保留在原始覆盖分母中。审批排除前需确认工具的复位记账和所批准的工作域。例如，检查器在 v2_reset_dual 记录上一个有效状态为 V_START，在 v2_reset_h 记录为 V_WAIT_COMMIT。复位事件单独保存，不能用非复位证明排除异步复位本身。

## 5. 验收与复跑

- ModelSim SE-64 2020.4，UVM 1.1d，30/30 符合预期。功能覆盖仍为 477/485（98.35%），与原 V2 Freeze 的 485 个 bin 逐项计数相同。同轮 30 个 UCDB 合并后，wrapper 状态覆盖 9/9，转移原始覆盖 13/26（50.00%）。语句 844/892（94.61%），分支 379/424（89.38%）。
- SVA 与独立过程式检查器均驻在 its_kernel_phase_checks.sv，采样线连接在 its_uvm_tb.sv。独立检查器逐沿检查状态图，并用每个向量的 start、末组接受、末组提交、completion token 与 kernel_done 记账，再用输出引脚的完成事件与 scoreboard TU 数互核。所有 11 条非复位合法变更均至少命中一次。
- sweep 实测完成 369 个 TU、45,636 个输出 beat。4×4 的 LFNST 关闭/开启分别完成 9/8 个，64×64 分别完成 1/8 个。V/H 各有 288/1,852 次启动与末组同拍，3,364/6,280 次末组晚于启动，3,652/8,132 次 FEED 与 DRAIN 进入。
- 下表是无在途复位的 sweep 前置条件计数。其 UCDB 中 15 条属性各有通过记录、失败为 0。前置条件命中次数按上升沿计量，和 vcover 每个用例的命中账目口径不同。

| 断言标签 | sweep 前置条件命中 |
| --- | ---: |
| a_idle_without_run | 198341 |
| a_run_without_idle | 305570 |
| a_lfnst_exclusive | 7624 |
| a_busy_exclusive | 3624 |
| a_admit_lfnst | 200 |
| a_admit_main | 169 |
| a_lfnst_handoff | 200 |
| a_start_accepted | 11784 |
| a_start_arms_feed | 11784 |
| a_no_start_done | 47964 |
| a_enter_feed | 11784 |
| a_commit_last | 11784 |
| a_done_after_commit | 11784 |
| a_one_group_start | 2140 |
| a_enter_drain | 11784 |

单独实例化观察器的 ModelSim 自检为 5/5。干净采样通过，idle/run 不一致、LFNST 所有权重叠、START 跳过 FEED 和 FEED 早到各由指定断言或过程式检查器拦截。该夹具只向观察器传入合成序列，无 DUT 实例，未参与覆盖合并。原回归与从最终验收入口启动的一次完整复跑在前置条件、非复位状态边、复位记录和覆盖各项上相同。

在 UVM 目录运行 batch2_fsm_evidence.py，参数为独立输出目录。加 --run 会要求空目录并重建仿真、回归和覆盖，再校验。只传已有目录可复验本轮证据。程序会核对输入指纹、每例日志及结果、UCDB 哈希、工具断言表、前置事件计数和 13 个未命中 ID，输出 BATCH2_FSM_EVIDENCE.json。原 COVERAGE_V2_FREEZE.json SHA-256 为 84baf2ebd8f58343ce690381e51224a4a4bd17609f14e9ef99c323a68de10379，保持原样。
