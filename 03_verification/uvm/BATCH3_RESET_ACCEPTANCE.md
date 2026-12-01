# ITS 第三批四种 Reset 验收

从 4a35b6b 继续，按 R2、R3、R5、R4 顺序加入四个 UVM 定向用例。R5 在本组指**最后一次 V 提交后的复位**，对应 Full Spatial Contract 的场景。旧 reset_first_read_tb 中同名 R5 指另一种排队复位。

| 场景 | 复位前逐拍检查 | 复位时刻 ps | 新 TU 接受身份 | 目标 bin |
| --- | --- | ---: | --- | --- |
| R2 填充中 | Slot 0 仍为 FILL，非零 DC 已写入，FIFO 内另有一笔 | 2074000 | epoch 2，seq 3 | reset_stage.0 |
| R3 LFNST 中 | Slot 0 归 LFNST，wrapper run 和引擎 busy 同时为 1 | 2114000 | epoch 2，seq 2 | reset_stage.2 |
| R5 最后 V 提交后 | 上一上升沿真实提交最后一组 V，已进入 V_WAIT_COMMIT，H 尚未开始 | 2232000 | epoch 2，seq 2 | reset_stage.5 |
| R4 输出背压 | Slot 0 第四拍尚未发送，前 3 拍已比对，无提前 done。Slot 1 为 READY，FIFO 内还有一笔已收 End 的描述符 | 4134000 | epoch 2，seq 4 | reset_stage.7 |

每个目标命中一次，覆盖 witness 都是 epoch 1、seq 1，对齐独立 Checker 的复位前时刻。所有复位实际低电平覆盖 4 个采样沿。第一个复位采样沿核对两个 Slot、FIFO 深度和指针、Slot/Descriptor End、pending、三个挂起写命令及输出控制已清除。一直到新描述符接受前继续监测旧输出。C13 的非阻塞建议保持后续待办。

恢复 TU 在相同 Slot 0 上执行完整 scrub。复位时 bank 0 地址 0 仍保存旧有效标记和 payload 512。观察了 1024 个连续本地地址上的四个 bank valid 清除写口，确认每拍无对应 data write。在旧地址直接读回 tag=0、payload=512，确认 tag 清理、payload 保留。Checker 要求恢复 TU 收到自己的 End 后才允许输出。每例恢复输出 4 个全零 beat，done 仅与最后一拍同拍。Scoreboard 同时检查数值、顺序和 done。R4 的总 beat 为 7，含复位前 3 个旧 beat；其余三例总 beat 为 4。每例只完成 1 个恢复 TU。

两轮小范围运行均 **8/8**。最终归档来自复跑入口，覆盖四个新场景以及 reset_mid_tu、v2_reset_h、v2_reset_dual 和 C13。生产 RTL、覆盖采样谓词、原始 V2 Freeze 保持原样。八个原开放 bin 现都有定向 witness，正式冻结指标仍为 **477/485（98.35%）**，第三批完整回归后才更新整体统计。当前停在复位组验收。

从 UVM 目录在独立空目录复跑：

    python run_batch3_reset_group.py C:/temp/its_batch3_reset_replay

如已有完整运行目录，可用 --check 复验。原始日志及结果保存在 [证据目录](evidence/batch3_reset/)，逐例汇总见 [BATCH3_RESET_EVIDENCE.json](evidence/batch3_reset/BATCH3_RESET_EVIDENCE.json)，文件指纹见 [SHA256SUMS.txt](evidence/batch3_reset/SHA256SUMS.txt)。
