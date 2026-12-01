# ITS 第三批第一组 S01／S02 验收

基于 568a31a。本组只迁移满队列 Push／Bind／End 同拍用例。现有功能覆盖谓词与生产 RTL 都保持原样。下一组为 C13 的独立无 Bind 旧第二项场景。

## 激励与判据

同一个输入 Driver 在 Bind 已可观察的下降沿同时驱动新描述符、info_vld 和 End。Grant Driver 单独掌管 out_req。等待已占用的第一个 Slot 确实经历背压，在队列已有 C、D 且第二个 Slot 为 READY 后释放输出。第一个 TU 末拍释放 Slot 的下一次 Bind 与新 E 的 Push/End 同沿。未使用 force 或内部信号写入。

验证分三路。原 Monitor 观察真实 Push、Bind、End 和接受序号。TB 顶层独立 Checker 比对 FIFO 两个物理位置、两个指针、绑定 Slot 的描述符元数据和 End 位，并按真实接受及完成事件跟踪每个 TU。Scoreboard 比对每个 beat 和 done。A/B/C/D/E 的输出各为 4/8/16/32/64 beat，同为零的 TU 也可由后续 done 位置区分。S01 的 D 用显式 End 和 DC=512 得到 +16。S02 的 D 在队列中收 End，输出为零。两例都验证 E 的 End 位初始为 0，只有之后独立接受 DC=-512 及其 End 才输出 -16。Golden 另与现有 Python 工程模型逐点核对。

| 用例 | 同拍 End | 目标沿前后 | 命中 |
| --- | --- | --- | --- |
| S01 | epoch 1 / seq 3，旧队首 C | 2068→2069。深度 2→2，rd/wr 0/0→1/1。C 绑定 Slot 0 且已 End，D 仍未 End，E 成为新尾且未 End | descriptor_fifo.3=1，end_full_bind.0=1 |
| S02 | epoch 1 / seq 4，旧第二项 D | 2070→2071。深度及指针变化相同。C 绑定 Slot 0，保有旧 End，D 成为已 End 的队首，E 成为未 End 新尾 | descriptor_fifo.3=1，end_full_bind.1=1，end_arrival.7=1 |

两例分别完成 5 笔 TU、124 个 beat，接受和退休顺序均为 1–5。数据、done、协议及 UVM 错误为 0。S02 命中的 end_arrival.7 来自同拍替换，C13 的专用独立用例仍待下一组实施。

两轮小范围回归均 **5/5**，含 S01、S02、single_tu、queued_end、queued_end_store。[两轮运行记录](evidence/batch3_queue_group/BATCH3_QUEUE_GROUP_REPLAY.json)保存全部十例的 Run ID、状态和实盘复验的日志及结果哈希。完整回归及新合并覆盖报告留在第三批收尾。当前不按本组子集数字替代原始 V2 Freeze。

## 复现

从本目录用新的空输出目录执行：

    python run_batch3_queue_group.py C:/temp/its_batch3_queue_review

从已有输出目录复验摘要时加 --check。目录不能位于历史 run/v2 下。审阅用 [结构化证据](evidence/batch3_queue_group/BATCH3_QUEUE_GROUP.json)包含完整输入指纹、前后沿、目标 bin、Scoreboard 核对及每例日志与结果哈希。同目录含两例仿真原文及结构化结果。
