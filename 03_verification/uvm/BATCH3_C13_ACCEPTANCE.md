# ITS 第三批第二组 C13 验收

C13 从 2efccd8 继续，在现有 UVM 环境中驱动端口。生产 RTL、覆盖采样谓词和原始 V2 Freeze 保持原样。四种复位场景留待下一组。

## 实测

| 采样沿 | 事务与结果 |
| --- | --- |
| 2066 | 两 Slot 已占用，FIFO 深度 2。旧队首 C 已结束。End 归属 epoch 1 的旧第二项 D（#4），物理队列项 1，Bind=0、Push=0、end_to_queue_store=1、end_to_queue_pop=0 |
| 2067 | FIFO 深度、指针和两个描述符保持，物理队列项 1 的 End 变为 1 |
| 3096 → 3097 | D 后续绑定至 Slot 1，绑定沿无新 End。Slot 继承 End=1 |
| 3101 → 3102 | 新 F（#6）复用 D 的物理队列项 1，遗留标记从 1 清为 0 |
| 5148 → 5149 | F 随后绑定 Slot 1，队列与 Slot 侧均保持 End=0 |
| 6173 | F 在自己的填充窗口明确接受 DC=-512 与 End，输出均为 -16 |

D 出队后的第一笔新 TU E 使用另一项。第二笔新 TU F 才复用 D 的原物理项，所以用例增加了 E 以实际走到复用边界。E 明确写入 DC=512，输出为 +16。A–F 按接受序号 1–6 退休，分别比对 4、8、16、32、4、64 个 beat，共 **6 TU／128 beat**，数据、done、协议和 UVM 错误均为 0，最终 pending 为 0。参考值由现有 Python 工程模型交叉校验。

Monitor 的 end_arrival.7 命中 1 次，归属 epoch 1 / TU #4，与独立 Checker 的 STORE 时刻一致。descriptor_fifo.3、end_full_bind.0、end_full_bind.1 在 C13 中均为 0。由此区分 S02 的同拍替换与 C13 的独立存储。S01/S02 与 C13 合计为四个原开放 bin 提供定向证据。正式冻结覆盖率仍为 **477/485（98.35%）**，第三批完整回归与合并后另报统一统计。

## 复验

本轮 ModelSim 小范围回归 **4/4**，包括 C13、S01、S02 和 queued_end_store。使用独立空目录运行：

    python run_batch3_c13.py C:/temp/its_batch3_c13_review

加 --check 可以复查现有输出及哈希。证据包括 [结构化结果](evidence/batch3_c13/BATCH3_C13_EVIDENCE.json)、[原始 ModelSim 日志](evidence/batch3_c13/regress_b3_queue_second_store_c13.log)、[原始结构化结果](evidence/batch3_c13/b3_queue_second_store_c13.result) 与 [四项证据判定反例](evidence/batch3_c13/C13_WITNESS_SELFCHECK.json)。反例为本轮真实日志的内存变异，仅检查证据解析器。
