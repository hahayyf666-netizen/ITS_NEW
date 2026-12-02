# ITS Code Coverage Closure 第三批实施前审查

## 执行收口｜2026-12-02

第三批现已纳入 [最终验收](BATCH3_FINAL_ACCEPTANCE.md)。S01/S02 的实际 fixture 均检查 124 个输出 beat；下文初案同类设计尺寸仅供追溯。C13 无 Bind 的旧第二项归属已执行。四个阶段复位与新增 Slot 1 复用均通过；后者在实际重新绑定 Slot 1 后逐地址检查四个 bank。复位旧夹具完整路径为 `05_audit/current/106_verification_hardening_20261104/snapshot/fixtures/reset_first_read_tb.sv`。

五个非法 H/V 描述符由独立用例复位后分别发出，每例的 RTL 表达式实测命中一次。末数据同拍 End 的 Checker 挂在原 `single_tu`，S03/S04 独立复跑提供排序及绑定屏障证据。最终 43 项全部符合预期，8 个原开放 Bin 在合并批次实际命中。历史 V2 Freeze 保留。

---

本页基于 dv/d10-checker-hardening 的 7847f9c。八项是原始 V2 Freeze 中零命中的 UVM 功能覆盖目标。独立 TB 的执行证据用来设计激励，保留其独立来源。计划只涉及验证目录，分组实施并逐组暂停审核。

## 1. 描述符队列与 End 归属

当前 Monitor 在 its_uvm_pkg.sv:1705–1714 按上升沿观察生命周期。descriptor_fifo.3 的谓词只有 desc_push 和 bind_event 同拍，**本身不要求满队列**。满队列证明须由额外时序 Checker 验证。observe_sparse 在同一沿先按旧队列辨认 End owner，再由 observe_descriptor 处理 Bind/Push（:1855–1897、:2003–2008）。end_arrival.7 只要求 End 命中旧第二项，end_full_bind.0/.1 还要求深度 2、Push/Bind 同拍。

现有 queued_end / queued_end_store（its_uvm_pkg.sv:1037–1079、:3453–3492）用 burst 和 end_only_queued 能构造排队和旧队首 End，未对旧第二项或同拍替换定时。现有 send_info 串行脉冲，send_end_only 单独处理 End。第三批在同一 input driver 加一个有界的组合操作，在目标下降沿设置两个端口；output req 继续归 grant driver 管理。

| V2 Bin | 已有独立证据 | 推荐 UVM 场景 | 采样与判据 |
| --- | --- | --- | --- |
| descriptor_fifo.3 | end_attribution_simultaneous_tb.sv S01/S02，:221–255 | 两个 Slot 占用并让首 TU 停在待输出，入队两个描述符。完成首 TU 最后一个握手后，在紧接的下降沿观察 bind_event，发送新描述符 | 目标沿 E 同时看到 depth=2、Push=1、Bind=1；E 后队列仍为 2，读写指针都翻转，原队首进指定 Slot，原第二项成为队首，新项成为尾项 |
| end_arrival.7 | unified_its_end_attribution_tb.sv C13，:586–608；S02 :245–255 | 建立两个已占用 Slot，先让队首记录 End，第二项入队，再发 queue-owned End。独立保留一个无 Bind 版本；S02 版本也应命中 | E 前两个描述符身份和 ended 位可复算，End 选择旧第二项，输出后两个 TU 都按预期完成 |
| end_full_bind.0 | S01 :233–242，S04 同拍路径见 end_attribution_barrier_queue_tb.sv:205–231 | 复用满队列替换，旧队首尚未收 End，同沿送 descriptor+End | 比对旧 rd_ptr 上的 owner、新队尾无 inherited End、绑定 Slot 获得旧头 End；后续第二项和新项各自等待其合法 End |
| end_full_bind.1 | S02 :245–255 | 复用满队列替换，旧队首已收 End、旧第二项未收，新描述符和 End 同沿到达 | End 属于旧第二项，绑定 Slot 保留原队首 End，新队尾初始 open；与 .0 同样验证 count、指针、Slot 和后续顺序 |

实现文件候选为 its_uvm_pkg.sv（序列、同拍 item、司机及回归测试）、its_if.sv 和 its_uvm_tb.sv（只读证据，如 desc_wr_ptr、绑定 Slot 元数据和 end_seen_desc）、cases.json（精确目标和计数）。优先把结构性同拍 Checker 划在现有覆盖收集器之外，保留现有 bin 谓词。

Scoreboard 预期队列必须覆盖真正接受的每个 TU。区分相邻 TU 可用不同输出长度或不同非零结果；纯零 TU 仍比对每个 beat。对每次操作追踪接受序号和复位 epoch，特别检查新 TU 留在队尾且到其显式 End 前没有输出。独立 TB 原有五个 TU、20 beat。已验收的 UVM S01/S02 实际用 4×4、4×8、4×16、4×32、4×64 五个 TU 区分身份，每例 124 beat，逐项为 4/8/16/32/64。报告同时记录目标沿前后的 FIFO 深度、ptr、旧/新 ID、owner 类型及输出次序。避免在事件所在上升沿才驱动，或等 bind 后额外再等待一个下降沿。两种 End 归属分别具有正向 witness。

## 2. 在途复位

其余四个目标来自 observe_reset（its_uvm_pkg.sv:1760–1796）。它在 rst_n 下降沿读取旧值，init reset 不计，phase 取多标签。当前 its_reset_sequence（:595–628）使用两笔预置 TU、复位 marker、第三个向量；reset_target（:1135–1141）只提供 h、dual、默认 output，默认 output 再延迟两拍。v2_reset_h / v2_reset_dual 已有各自目标，请保持原样。

| V2 Bin | 已有独立证据 | 推荐 UVM 测试与触发 |
| --- | --- | --- |
| reset_stage.0 Fill | 05_audit/current/106_verification_hardening_20261104/snapshot/fixtures/reset_first_read_tb.sv R2，:173–186 | 先接受并提交一个非零点，保持 skip_end。看到 fill_active=1、目标 Slot 为 FILL，再复位；记录同 Slot 有过真实有效写 |
| reset_stage.2 LFNST | 同上 R3，:188–198 | 明确取合法 LFNST-on 向量，接受非零点和 End 后等待 lfnst_run，优先在 lfnst_busy 实际为高时断言复位。所有权/物理 busy 一起记 |
| reset_stage.5 最后 V 提交后 | its_unified_submission_top_full_spatial_contract_tb.sv :120–127 | 在上升沿 E 确认 last V commit，与已有 last_edge_v_commit 对齐，在 E 后首个下降沿复位。复位前记录 last V commit 的时间戳及 H 尚未消费；只盯组合 commit 为高会提前一拍 |
| reset_stage.7 停顿输出 | 106 R4 :200–211；Full Spatial Contract :128–140 | 先收 4×4 的三拍或 64×64 的 1023 拍，在末拍可发前关闭 req。记录至少一拍 output_active=1、req=0、vld=done=0、输出索引仍为末拍，然后复位 |

共用前后检查。复位前记录目标 Slot、接受序号、FIFO 深度及已收 beat；至少一个场景在复位时留一个待绑定描述符以检验队列确实清空。复位稳定后检查两 Slot 为 FREE、FIFO 个数与读写指针归零、悬而未决的 End/写命令状态无效、无旧输出；等新 TU 开始再验证零或不同 DC 的完整新输出及唯一末拍 done。复位事件应明确划分 scoreboard epoch，清理被取消 TU 的预期和 beat 索引。当前 scoreboard 在司机结束复位后收到 marker 才清队列（:2244–2255）；新增前置数据须核对发生时刻，避免把 reset 后、marker 前的旧输出算进旧预测。可由只读 checker 约束复位至新请求边界的输出与 done，并保留已有旧案例语义。

缓存 RAM 按其实际契约验收。its_input_cache_bank.sv:20–32 的 data_mem 和 valid_mem 没有复位写清，wrapper :1581–1588、:2323–2347 在新 Slot 绑定后 scrub RAM tag，保持 payload。检查新 Slot scrub 的写地址、各 bank 的 zero-valid 清理、复用时新 TU 的首读屏蔽旧 payload；用同 Slot 同地址但全零或仅另一地址有值的复位后向量发现陈旧数据。复位沿检查入口和控制账本清空即可，不能要求每个 data_mem 在复位沿变为 0。需要时给 its_if.sv/its_uvm_tb.sv 加只读 command、valid/tag 和复位前状态 tap，不改 RAM 或 RTL。

推荐在 its_uvm_pkg.sv 加四个明确命名的定向场景，扩展已有 driver target 或使用独立 task。一项断言复位一个主要目标，允许 reset_stage 合法共命中，但 cases.json 的 coverage_targets 必须含对应编号。其余检查包括 reset 前无提前 done、reset 后 0 个旧 beat、恢复 TU 逐拍比对，逐项记录 pre/post evidence，不能只凭 bin 加一判通过。

## 3. 合法形状下的轴非法描述符

wrapper :596–620、:769–781 的字段为 width[6:0]、height[13:7]、H[15:14]、V[17:16]、set[19:18]、LFNST index[21:20]。按 (w | h<<7 | H<<14 | V<<16 | set<<18 | idx<<20) 重算编码。

| Test | 描述符 | 字段 | 验证目标 |
| --- | --- | --- | --- |
| neg_axis_h_type3 | 22'h00c204 | 4×4，H=3，V=0，idx=0 | shape=1，H 不合法 |
| neg_axis_v_type3 | 22'h030204 | 4×4，H=0，V=3，idx=0 | shape=1，H 合法使表达式走到 V，V 不合法 |
| neg_axis_h64_non_dct2 | 22'h004240 | 64×4，H=1，V=0，idx=0 | H 类型值在 0–2 范围内，但 64 点只允许 H=0 |
| neg_axis_v64_non_dct2 | 22'h012004 | 4×64，H=0，V=1，idx=0 | 前置 shape/H 合法，64 点 V 非 DCT-II |
| neg_lfnst_v_axis（独立补项） | 22'h110204 | 4×4，H=0，V=1，idx=1 | 两轴本身均合法，额外 LFNST V=0 条件失败 |

现有 neg_illegal_desc 使用 width=2，会在形状失败；neg_lfnst_xform（its_uvm_pkg.sv:471–484）是 H=1、V=0、idx=1，不能替代 V 限制。复用 illegal_desc item 及单脉冲 send_info，计划加参数化 sequence/test 和 cases.json 的独立项。每例启动前复位，因为 protocol_error 为 sticky，预期精确一次 ITS_PROTOCOL_ERROR。上升沿读 descriptor_shape_ok、descriptor_legal、desc_push，以及原始字段和预期轴合法性；确认接受序号、队列指针和 Slot 不变、tus=0、beats=0、无输入等待超时。这里没有额外的 8 项 bin，记录独立目标 witness 及当前代码覆盖变化，不用增加功能分母。H 失败时 RTL 可因组合短路不评价 V，V 用例务必令 H 合法。

## 4. End 与末个稀疏输入同拍

已有 stimulus。its_driver.send_data（its_uvm_pkg.sv:1191–1211、:1325–1333）在同一采样沿送 vld 与 last，observe_sparse 的 end_arrival.3 验证 input_fire 与 End 同拍，现有数值 scoreboard 验证最终输出。独立 C03 和提交顶层 protocol TB 复验输出；S03（end_attribution_ordering_tb.sv:211–231）观察同拍接受、后续 fill_end_pending_q 与 fill_wr_cmd_commit、commit 前不得启动、commit 后 B 进入 READY。S04 验证在途提交屏障延迟后续 Bind。现有 UVM Monitor（its_uvm_pkg.sv:1735–1744）检查适当窗口内的 bind barrier。现有这些采样没有逐项证明 data 与 valid 两个物理写口的目标及数据。

因此优先在现有 single_tu 和必要时 S03 的 UVM 迁移场景加专门验证侧时序 Checker，沿用 end_arrival.3。E 采 input_fire && input_end_fire 及 Slot/地址/数据，若已经有上一笔写命令，按命令身份分开审计。E+1 确认当前命令 commit、该 Slot 在提交沿之前保持非 READY；核对配对的 data/valid write enable、同 bank/local address、data payload 与 valid=1（wrapper :1591–1617，RAM :23–27）。采完 E+1 后，到下一观察沿确认 Slot READY 和该地址的有效数据，或以相同地址的实际读返回及最终输出互核。后续 TU 不应越过 pending 屏障。加入命中计数并要求非零；不重复增加功能覆盖 bin。若用层级读 RAM，把探测限在本用例活动的 Slot/bank，先验证可见性和采样区，不能改 DUT 接口或握手。

## 5. 实施顺序与验收

1. 建同拍 item、移植 S01/S02 和 C13，确认四个目标来自正确 TU/epoch。再做四个复位定向用例。非法轴和末组提交 Checker 为额外验证工作，可分别落在随后小步。
2. 每条定向 case 要求有输入/目标/后效见证，目标没发生即 FAIL。先跑定向，再跑原 30 项与新增 cases 的完整 ModelSim 回归，按用例表与 scoreboard 精确核对 TU、beat、done、错误 ID、计数和待完成数。保留 V2 的 485 个 bin 总数及原始冻结文件，另报本轮 8 项的独立 UVM witness，归档原始报告与新一轮 UCDB 来源。
3. 独立 TB 的 S01/S02/C13、R2/R3/R4、Full Spatial Contract 仍按独立日志留证。配套检查器反例应证明错误事件或遗漏目标会失败。复位后的无效旧数据、同拍替换的旧/新 owner 与正常输出路径都必须有数据或控制判据。
4. 13 项 FSM 候选保持待审，500 MHz 单独跟踪。审批第三批之前，本页列出的序列、覆盖模型和 DUT 源码均不作改动。
