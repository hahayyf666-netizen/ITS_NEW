# ITS 第三批四种 Reset 验收

## 最终补充｜Slot 1 复用独立定向

`final_reset_slot1_reuse` 归入最终 43 项中的复位专项场景。Slot 0 的四个原始证据保持独立。断言复位前实际观察到 Slot 1 的 bank 0 地址 0 保存 `tag=1, payload=512`。复位后，先安排新 TU 占据 Slot 0，再实测新描述符绑定 Slot 1。每个 bank 的 1,024 个 valid 地址在写沿核对写端口并于下一沿读回，确认全部清零；旧地址 payload 保持 512。恢复 TU 依顺序输出 4、8 个零 beat，各有一个末拍 done。

[最终验收](BATCH3_FINAL_ACCEPTANCE.md)记录时刻、变异及 43 项全量结果。以下四种复位和专项 8/8 记录为当时的验收证据。

---

从 4a35b6b 继续，按 R2、R3、R5、R4 顺序加入四个 UVM 定向用例。R5 在本组指**最后一次 V 提交后的复位**，对应 Full Spatial Contract 的场景。旧 reset_first_read_tb 中同名 R5 指另一种排队复位。

| 场景 | 复位前逐拍检查 | 复位时刻 ps | 新 TU 接受身份 | 目标 bin |
| --- | --- | ---: | --- | --- |
| R2 填充中 | Slot 0 仍为 FILL，非零 DC 已写入，FIFO 内另有一笔 | 2074000 | epoch 2，seq 3 | reset_stage.0 |
| R3 LFNST 中 | Slot 0 归 LFNST，wrapper run 和引擎 busy 同时为 1 | 2114000 | epoch 2，seq 2 | reset_stage.2 |
| R5 最后 V 提交后 | 上一上升沿真实提交最后一组 V，已进入 V_WAIT_COMMIT，H 尚未开始 | 2232000 | epoch 2，seq 2 | reset_stage.5 |
| R4 输出背压 | Slot 0 第四拍尚未发送，前 3 拍已比对，无提前 done。Slot 1 为 READY，FIFO 内还有一笔已收 End 的描述符 | 4134000 | epoch 2，seq 4 | reset_stage.7 |

每个目标命中一次，覆盖 witness 都是 epoch 1、seq 1，对齐独立 Checker 的复位前时刻。所有复位实际低电平覆盖 4 个采样沿。第一个复位采样沿核对两个 Slot、FIFO 深度和指针、Slot/Descriptor End、pending、三个挂起写命令及输出控制已清除。一直到新描述符接受前继续监测旧输出。C13 的非阻塞建议保持后续待办。

**Scrub 验证范围为 Slot 0。** 恢复 TU 在相同 Slot 0 上执行完整 scrub，Slot 1 的恢复复用另待定向验证。复位时 bank 0 地址 0 仍保存旧有效标记和 payload 512。观察了 1024 个连续本地地址上的四个 bank valid 清除写口，确认每拍无对应 data write。在旧地址直接读回 tag=0、payload=512，确认 tag 清理、payload 保留。Checker 要求恢复 TU 收到自己的 End 后才允许输出。每例恢复输出 4 个全零 beat，done 仅与最后一拍同拍。Scoreboard 同时检查数值、顺序和 done。R4 的总 beat 为 7，含复位前 3 个旧 beat；其余三例总 beat 为 4。每例只完成 1 个恢复 TU。

两轮小范围运行均 **8/8**。最终归档来自复跑入口，覆盖四个新场景以及 reset_mid_tu、v2_reset_h、v2_reset_dual 和 C13。生产 RTL、覆盖采样谓词、原始 V2 Freeze 保持原样。八个原开放 bin 现都有定向 witness，正式冻结指标仍为 **477/485（98.35%）**，第三批完整回归后才更新整体统计。当前停在复位组验收。

从 UVM 目录在独立空目录复跑：

    python run_batch3_reset_group.py C:/temp/its_batch3_reset_replay

如已有完整运行目录，可用 --check 复验。原始日志及结果保存在 [证据目录](evidence/batch3_reset/)，逐例汇总见 [BATCH3_RESET_EVIDENCE.json](evidence/batch3_reset/BATCH3_RESET_EVIDENCE.json)，文件指纹见 [SHA256SUMS.txt](evidence/batch3_reset/SHA256SUMS.txt)。

## 审核补强

在首个复位采样上升沿直接核对五组物理控制向量。使用四态比较，任一位为 1 或 X/Z 即失败。

| 信号 | 检查范围 | 四种场景首个复位沿 |
| --- | --- | --- |
| fill_wr_bank_target_q | 两个 Slot 共 8 位 | 00 |
| input_data_wr_en | 两个 Slot 共 8 位 | 00 |
| input_valid_wr_en | 两个 Slot 共 8 位 | 00 |
| tmp_wr_en（V-write） | 四个 bank 共 4 位 | 0 |
| result_wr_en | 两个 Slot 共 8 位 | 00 |

[CLEARED 与 SCRUB 逐例证据](evidence/batch3_reset/write_enable_recheck/BATCH3_RESET_EVIDENCE.json)来自补丁后的 8/8 ModelSim 小回归。双 Slot 物理写使能检查覆盖复位/恢复前静默期；SCRUB 记录只针对实际重新使用的 Slot 0。

[两次原始 8/8 的审计记录](evidence/batch3_reset/BATCH3_RESET_REPLAY.json)给出 16 个 Run ID、状态、日志及结果哈希，也链接两份原始运行 manifest。全部 32 份日志/结果有原始文件。原始第一轮和第二轮的指纹不同，因为第二轮增加恢复 End 前禁止输出的 guard，并增加了 V/Result 挂起命令位检查。补强复验是第三个独立运行。新增归档文件见 [补强 SHA-256](evidence/batch3_reset/HARDENING_SHA256SUMS.txt)。

补强版的证据解析器在四份原始日志上接受正例，并拒绝 44 条变异。变异涉及 PRE 目标、CLEARED 物理使能、SCRUB 缺失或范围错误、RECOVERED 输出和 done。这个入口测试日志判定器，DUT 仿真由上面的回归入口负责。可直接对归档日志复验：

    python run_batch3_reset_group.py evidence/batch3_reset/write_enable_recheck --selftest
