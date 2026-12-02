# ITS 功能验证 · UVM 协议层 + 功能覆盖 + 回归 + 代码覆盖

## 最新验证入口｜2026-12-02

- [最终验收](BATCH3_FINAL_ACCEPTANCE.md)记录了 43/43 用例、485/485 原始功能覆盖及 wrapper 代码覆盖。
- [最终冻结](FINAL_COVERAGE_FREEZE.json)绑定本轮 ModelSim 日志、结果、43 个输入 UCDB 及合并报告。[当前状态索引](FINAL_STATUS.md)保留两个历史冻结入口。
- 在本目录执行 `python run_final_closure.py --check` 可只读复验仓库内证据。使用 `python run_final_closure.py --run C:/temp/its_final_replay` 在独立空目录重跑。需 ModelSim SE-64 2020.4、随安装提供的 UVM 1.1d 和 Python。

以下 25 项阶段说明属于 B3 历史记录。

---

V2 entry point: [coverage model, acceptance and replay](COVERAGE_V2.md). The B3 figures below describe the historical baseline.

## B3 历史状态（2026-11-29，技术基线 `7933460`，分支 `dv/d10-checker-hardening`）

| 项 | 值 |
| --- | --- |
| 回归 | **25/25 PASS**（`cases.json` 25 条） |
| 功能覆盖 | **原始 54/56 = 96.43%**；2 个已证不可达（`stall_phase.2` lfnst / `stall_phase.3` compute）；**按已记录排除项 54/54 = 100%** |
| 不可达依据 | `A_STALL_UNREACHABILITY.md`（`kernel_busy` / `lfnst_busy` 分别证明） |
| 代码覆盖 | 语句 85.16 / 分支 72.60 / 条件 67.64 / 表达式 65.21 / 断言 100 / FSM 状态 100 / FSM 迁移 42.30 / 翻转 41.13（D8 UVM wrapper 口径） |
| 代码覆盖缺口 | 290 个未覆盖 bin（语句 147 + 分支 143） |
| 权威记录 | `B3_FREEZE.json`（输入指纹 `0256b2d8afbe1537`，25 个输入 UCDB + 25 个产物哈希） |
| 门禁 | `b3_freeze.py --check` → `FREEZE INTACT`；`b3_freeze_selftest.py` → 19/19 |
| 复验 / 重跑 | 见下面「复现方法」两节 |

状态索引与已知边界在 **`FINAL_STATUS.md`**。下文按日期标注来源：旧数字只出现在标明
日期与范围的地方（D3 八例、D4 单用例、D5 22 例、D8 快照）。

范围为**协议层**：UVM 负责激励产生、握手检查、错误捕获；数值金标准不在这里
重算，直接取项目自己的向量文件（由 `generate_gate_c_hdl_vectors.py` 从 VTM10
oracle 生成），因此 UVM 层增加的是协议验证能力，不是第二个数值模型。

## 文件

| 文件 | 作用 |
|---|---|
| `its_if.sv` | DUT 接口，含 `drive_idle()` 复位辅助 |
| `its_uvm_pkg.sv` | 全部 UVM 类：item / 数据库 / sequence / 两个 agent / monitor / scoreboard / env / virtual sequencer / 23 个具体 test 类 |
| `its_uvm_tb.sv` | 顶层：时钟、接口、DUT、`run_test()` |
| `run_its_uvm.py` | 生成向量、编译、跑 7 个用例（D3 冒烟路径）、独立核对数字 |
| `run_regress.py` | 全量回归入口：**25 条**用例、结构化判定、功能覆盖合并、代码覆盖合并 + 缺口清单 |
| `cases.json` | 回归用例表（**25 条**），判定期望写在这里而不是日志里；runner 只读它 |
| `b3_freeze.py` | 生成 / 复验冻结记录 `B3_FREEZE.json`；`--check` 复验，不带参数则重新冻结 |
| `b3_freeze_selftest.py` | 冻结门禁的验收：19 项，在内存副本上逐条注坏并确认被拒 |
| `cov_extract_gaps.py` | 从本轮合并 UCDB 生成代码覆盖缺口清单 `run/UVM_GAPS.csv` + `run/UVM_GAPS.json` |
| `cov_classify_gaps.py` | 按 RTL 例程归类缺口，并与 D1 全局缺口、D8 快照对照 |
| `cov_list_live_gaps.py` | 按行段把死代码块（L841–1085）与其余缺口分开 |
| `A_STALL_UNREACHABILITY.md` | `stall_phase` 两个不可达 bin 的证明与逐拍实测佐证 |
| `B3_FREEZE.json` | **当前数字的权威记录**：56 bin 逐 bin 计数、两种口径、25 个 UCDB 与 25 个产物哈希、输入指纹 |
| `probe_case.py` | 单个用例的诊断探针，跑完直接打印 `RESULT_FILE`，不在流水线里 |
| `D3_RESULTS.json` | **2026-11-10 历史**：D3 冒烟 8 个用例的逐条结果 |
| `D4_COVERAGE.json` | **2026-11-10 历史（单用例）**：`sweep` 单独跑 369 个 case 时的 7 个功能覆盖点 |
| `D5_REGRESSION.json` | **2026-11-10 历史**：当时 22 个用例的结构化判定 + 合并功能覆盖率 |
| `D8_CODE_COVERAGE.json` | **2026-11-10 历史**：代码覆盖率，22 个 UCDB 合并，DUT 口径（八项与当前同口径） |
| `D8_GAP_ATTRIBUTION.md` | **2026-11-10 历史**：代码覆盖率缺口的逐类归因 |
| `D8_GAPS.csv` | **2026-11-10 历史**：384 行缺口明细，全部实例级（`global_gap` 无一行） |
| `run/` | **本地生成、不进 Git**：`RUN_MANIFEST.json`、`REGRESSION.json`、25 个 UCDB 与结果文件、`COVERAGE_CODE.json`、`UVM_GAPS.csv`、`stale_fixtures/` |

DUT 是 `unified_its_wrapper #(.FINAL_SATURATE(1))`，与
`its_unified_submission_top` 内部实例化的是同一个配置。选 wrapper 而不是 top，
是因为 top 把 `protocol_error` 藏起来了，而协议层验证必须能看到它。

## 环境

- ModelSim SE-64 2020.4，`vsim -batch`（`-c` 路径会被代码完整性策略拦下）
- UVM **1.1d**，位于 `D:\software\Modelsim\verilog_src\uvm-1.1d\src`
- `uvm_pkg.sv` 必须与 TB **在同一次 `vlog`** 里编译，并统一带
  `+define+UVM_NO_DPI`；分两次编译会残留 DPI export，`vsim` 加载时转而要求
  C 编译器（`vsim-7019`）

## 复现方法

两种操作，别混。

### A. 复验已有的冻结产物（不需要 ModelSim，不重跑仿真）

```powershell
python b3_freeze.py --check        # FREEZE INTACT / FREEZE BROKEN + 逐条问题
python b3_freeze_selftest.py       # 19/19：把记录逐项注坏，确认门禁确实会拒
python doc_consistency.py          # 34/34：本文件与 FINAL_STATUS.md 的数字逐项对齐 B3_FREEZE.json
python doc_paths_selftest.py       # 8/8：下面三段说的失败路径，提示语与退出码都对得上
```

前提是磁盘上还留着这一轮生成的东西：`run/REGRESSION.json`、`run/RUN_MANIFEST.json`、
`run/ucdb/*.ucdb`、`run/uvm_merged.ucdb`、`run/results/*.result`。`B3_FREEZE.json`
在 Git 里，它绑定的是这些文件的**哈希**，所以复验分两段：

- **先看本轮回归在不在。** 没有 `run/REGRESSION.json` 就直接停：
  `[b3] no REGRESSION.json; run the regression first`，退出码 1（`b3_freeze.py:634`），
  这一步根本不看 `B3_FREEZE.json`。全新检出走的就是这条。
- **产物在，才开始逐条比对**：缺 UCDB、缺合并库、产物哈希不符、指纹不符，各报一条，
  最后一行 `FREEZE BROKEN`，退出码 1。其中 `the record describes a different tree`
  只对应"进指纹的文件变了"这一类——比如改了 RTL/TB/判定器/覆盖组件/`run_regress.py`
  却没有重新跑回归。

`FREEZE INTACT` 只有一个含义：记录描述的就是磁盘上这一组输入和这一组产物。所以换台
机器重新跑一遍，得到的是**新的一轮**；除非每个字节都相同，否则要先 `b3_freeze.py`
重新冻结，再 `--check`。

### B. 从检出代码生成新一轮

需要 ModelSim（`LM_LICENSE_FILE`、`vsim -batch`）。

```powershell
python run_regress.py all          # prep（生成向量 + 编译）+ 25 例回归 + 功能覆盖合并 + 产物校验
python run_regress.py coverage     # 单独一步：代码覆盖合并 + 缺口清单
python b3_freeze.py                # 生成新的 B3_FREEZE.json
python b3_freeze_selftest.py       # 19/19
python b3_freeze.py --check        # FREEZE INTACT
```

`all` 内部已经调用 `stage_prep()`（`run_regress.py:1808`，就是 `run_its_uvm.py` 的
prep：生成向量 + 编译），所以**不要**在它前面再单独跑一遍 `python run_its_uvm.py prep`，
那会重复生成向量并重复编译。只有想先准备、暂不跑用例时才单独用 `prep`。

三个容易踩的点：

1. **`all` 产生功能覆盖合并，但不产生代码覆盖合并，也不产生缺口清单。** `run_regress.py all`
   结束时打印的 `merged functional coverage` 就是功能覆盖；代码覆盖合并、`run/COVERAGE_CODE.json`、
   `run/UVM_GAPS.csv` 与 `run/UVM_GAPS.json` 全部在 `run_regress.py coverage` 里。只跑 `all`
   就去看 `run/UVM_GAPS.csv`，看到的是上一轮的文件。
2. **`coverage` 只合本轮清单里的 UCDB。** 文件列表取自 `run/REGRESSION.json` 的行，
   并与 `run/RUN_MANIFEST.json` 的计划清单交叉核对；目录里多出来的文件被忽略并打印，
   缺一个就拒绝合并——合并子集会悄悄挪动数字。
3. **冻结要在跑完之后生成。** 记录绑定输入指纹；跑完之后又改了任何进指纹的文件
   （`run_regress.py`、判定器、覆盖组件、RTL/TB 源、`b3_freeze.py`、`cov_extract_gaps.py`），
   `--check` 就会报"记录描述的是另一棵树"。重跑 `all` + `coverage` + `b3_freeze.py` 即可。

进指纹的文件：RTL 源、TB/接口/cases、判定器与两个会驱动 DUT 的探针、覆盖自检及其
测试台、`b3_freeze.py`、`b3_freeze_selftest.py`、`cov_extract_gaps.py`、输入向量。
纯报告脚本（`cov_classify_gaps.py`、`cov_list_live_gaps.py`、`probe_case.py`）不进
指纹，由 git 追踪。

## D3 冒烟结果（2026-11-10 历史，8 个用例；B3 基线为 25 条）

| 用例 | 期望 | TU | beat | 重叠接纳 | UVM_ERROR | 结论 |
|---|---|---:|---:|---:|---:|---|
| `single_tu` | 通过 | 1/1 | 4/4 | 0 | 0 | PASS |
| `rect_tu` | 通过 | 1/1 | 8/8 | 0 | 0 | PASS |
| `multi_tu_4` | 通过 | 4/4 | 32/32 | 3 | 0 | PASS |
| `multi_tu_16` | 通过 | 16/16 | 524/524 | 15 | 0 | PASS |
| `neg_wrong_golden` | 必须报错 | — | — | — | 4 | PASS（4 条全为 `ITS_DATA_MISMATCH`） |
| `neg_illegal_desc` | 必须报错 | — | — | — | 1 | PASS（`ITS_PROTOCOL_ERROR`，且仅 1 条） |
| `queued_end` | 通过 | 2/2 | 8/8 | 1 | 0 | PASS（队列内 TU 的 end 与 bind 同拍弹出） |
| `queued_end_store` | 通过 | 2/2 | 8/8 | 1 | 0 | PASS（end 被存进 `end_seen_desc[]`，绑定时继承） |

`TU` 与 `beat` 两列不是 scoreboard 自报，而是 `run_its_uvm.py` 用 Python 从向量
文件独立重算后比对的结果，不一致即判 FAIL。

## D4 功能覆盖率（2026-11-10 单用例历史）

> **这一节是历史。** 这里的 7 个覆盖点（含已废弃的 `cg_sat`）与 52/54 的口径，已被
> B 阶段替换成 **8 组 / 56 bin**：`cg_sat` 由 `out_rail`(3) + `clip_signed10`(2)
> 取代，当前数字见 `B3_FREEZE.json` 与文首表。下面保留 `D4_COVERAGE.json` 那份单用例
> 证据的原貌，百分比不与当前 54/56 相比。

覆盖点取自方案 D4 表，六个维度，全部实现在 `its_desc_coverage` 与
`its_out_coverage` 两个 subscriber 里。采样口径：

- 形状 / 变换类型 / LFNST 三个维度在 **TU 接纳时**采样，来自 `it_info` 字段
- 饱和分级 / 反压深度 / 停拍阶段三个维度在 **每个输出 beat 上**采样

### 结果（`sweep` 单用例，369 TU / 45636 beat，2026-11-10）

| 覆盖点 | 百分比 | bin | 分布 |
|---|---:|---|---|
| `shape` | 100.00% | 25/25 | 25 种合法 (w,h) 组合全覆盖 |
| `xform` | 100.00% | 9/9 | 双轴各 3 种变换类型的 9 种组合 |
| `lfnst_mode` | 100.00% | 3/3 | off=169 / set1=100 / set2=100 |
| `lfnst_idx` | 100.00% | 4/4 | idx 0–3 各 50 次（仅在开启 LFNST 时采样） |
| `sat` | 100.00% | 3/3 | 无饱和 8010 / 正轨 14620 / 负轨 23006 |
| `backpressure` | 100.00% | 4/4 | 深度 0=33635 / 1=9508 / 2=1436 / ≥3=1057 |
| `stall_phase` | 66.67% | 4/6 | scrub 2827 / fill 32 / output 12001 / 无停拍 33635 |

### 两个未命中 bin 是结构性不可达，不是测试不足

`stall_phase` 的 `lfnst` 与 `compute` 两 bin 恒为 0。原因在 RTL：

```systemverilog
// unified_its_wrapper.sv:1354
if (!output_active && !kernel_run_q && !lfnst_run_q && !scrub_active) begin
    // 只有在此条件下才会拉起新的 compute_valid
```

`output_active` 为真时（即存在待发 beat）DUT 不允许开启新的 kernel 或 LFNST
运行，因此「输出被反压」与「compute/LFNST 正在跑」在物理上不可能同时发生。
这条结论有 RTL 行号支撑，且与 45636 个 beat、含 8 拍深反压的实测结果一致。

按合法空间计算，`stall_phase` 是 4/4。

### 指标可证伪

同一个 covergroup 在 `single_tu`（单个 4×4 DCT-II）上报 14.67%（1/25），在
`sweep` 上报 100%（25/25）。同一套采样逻辑能报出低值，说明它不是恒为 100%
的空转指标——这是 D4 验收标准里「每个覆盖点要有正例和反例」的证据。

## 补强：代码覆盖率、约束随机、运行中复位、负向用例

D5 收口时判定这套 UVM 还不算完结，五个缺口里有四个在这里补上。本节其余内容写于
2026-11-10（当时 22 例）；**当前是 25 例**，八项代码覆盖数字与该轮相同（同口径），
逐项命中/总数以 `run/COVERAGE_CODE.json` 与 `B3_FREEZE.json` 为准。

### 一、UVM 流程现在有代码覆盖率

之前 D1 的覆盖率数字来自另一套定向 TB，UVM 回归本身不采任何覆盖率。现在：

- 编译加 `+cover=bcestf`
- 每次仿真 `-coverage` 并 `coverage save -onexit <case>.ucdb`
- `run_regress.py coverage` 只合并**本轮清单里**的 UCDB（当前 25 个；2026-11-10 是 22 个），
  再按 `-du=unified_its_wrapper` 出报告，并从同一份合并库生成缺口清单

DUT 口径（`unified_its_wrapper`，合并后）：

| 指标 | 命中/总数 | 覆盖率 |
|---|---|---:|
| Assertions | 27/27 | 100.00% |
| Statements | 844/991 | 85.16% |
| Branches | 379/522 | 72.60% |
| Conditions | 92/136 | 67.64% |
| Expressions | 105/161 | 65.21% |
| FSM States | 9/9 | 100.00% |
| FSM Transitions | 11/26 | 42.30% |
| Toggles | 2151/5229 | 41.13% |

这组数字**不是**"全部覆盖"，也不是"和 D1 比谁强"，而是"每一条缺口都有归因"。
当前这一轮的缺口清单由 `cov_extract_gaps.py` 从合并库重新生成（语句 147/991、分支
143/522，行数与 `-du` 报告交叉核对），下面 2026-11-10 的分层表仍然成立：

| 类别 | 语句 | 分支 | 说明 |
|---|---:|---:|---|
| 从未被调用的函数 | 121 | 129 | 死代码，L841–1085 六个函数 |
| `case` 的 `default` 臂 | 4 | 4 | 合法形状全枚举，非法描述符更早被拦 |
| 防御性 `$fatal` | 4 | 4 | 命中即中止仿真 |
| 内部错误 → protocol_error | 2 | 2 | 需 kernel/lfnst 内部错误位 |
| 零馈送量向量 | 5 | 2 | 需向量无工作可馈送；支持的最小形状恒有 ≥1 点，未能证明可达 |
| 内部读流水线 tail 路径 | 11 | 2 | **只有内部 `force` 才能到达（D1 即如此），协议管脚构造不出** |
| 队列内 TU 的 end | 1 | 1 | 需两 TU 时序配合，收益低于成本 |
| 断言前置与包围条件互斥 | 0 | 1 | scrub 期间不提交 fill 写，前置恒假 |

**与 D1 的对比（含一次自我更正）**：这里先写过"D1 打完剩 143 条、UVM 剩 154 条、
量级相当"，随后又改成"D1 是 954 行、UVM 缺口集被完全包含、UVM 更深"——**第二个
说法是错的**。原因是 D2 的 `GAPS.csv` 有两套口径：`global_gap=True`（143 行，任何
实例都没执行过）和任意实例级（954 行，某些实例漏、某些命中）。我拿 954 那套去比，
包含关系自然成立，结论没有意义。

按 `global_gap=True` 重算，真实对比是：

| | D1 全局缺口行 | UVM 缺口行 | 交集 | 仅 D1 缺 | 仅 UVM 缺 |
|---|---:|---:|---:|---:|---:|
| Statements | 143 | 148 | 137 | 6 | **11** |
| Branches | 132 | 128 | 126 | 6 | **2** |

结论是：两者量级相当（143 vs 148）。UVM 有 11 行 D1 覆盖到而它没覆盖，全部落在
`kernel_h_rd_raw_tail` 那条路径（L2279–2283、L2303–2313）；UVM 另外多覆盖了 6 行
D1 没覆盖的。所以是"各有长短"，不是"谁更强"。

那 11 行我去查了 D1 是怎么打到的：`03_verification/tb/unified_its_hread_raw_capture_tb.sv`
第 186 行是 `force dut.u_unified_p4_kernel.in_req = 1'b0;`——**靠内部 force**。
我也实测过一次"宽变换 + 600 拍输出关断"（`tail_stress`，32×32、1024 拍），这 11 行
仍然 0 命中。所以它们不是协议层能构造的激励，只有白盒 force 类用例能覆盖，
不能算成 UVM 回归该补的缺口。

报告只出 `-du` 单块的原因：全设计报告每个实例打印一个小节，用扁平键解析会
把最后一个实例的数字当成全局值——我第一版就踩了这个坑，`Expressions` 被
报成 100%。

### 二、约束随机

`its_random_sequence` 三个 `rand` 字段：

| 字段 | 约束 |
|---|---|
| `n_tu` | `inside {[8:20]}` |
| `shape_pick` | 25 位形状掩码，`$countones` 落在 `[4:10]` |
| `max_gap` | `inside {[0:6]}`，TU 之间插随机空拍 |

抽取逻辑：按掩码筛出合法用例池，Fisher-Yates 不放回抽取，池空后退化为全库随机；
每个 TU 带 `gap_cycles` 随机空拍。

随机化的边界要讲清楚：**金标准仍来自向量文件**，所以随机的对象是"抽哪些合法
用例、什么顺序、间隔多少"，不是"随机造一个描述符再算期望值"。后者需要一个
独立的变换模型，UVM 层没有，也不该在这里造。

可复现：用例表里固定 `-sv_seed 12345`，同 seed 连跑两次结果一致
（两次都是 10 TU / 2472 beat）。

### 三、运行中复位

`its_reset_test`：先发 2 个 TU，然后 driver 等 `dbg_output_active` 拉高
（确保复位落在有待发 beat 的时刻）再拉低 `rst_n`，释放后发第 3 个 TU。

复位后 driver 向 scoreboard 写一个 marker，scoreboard 在 marker 处清空待比对
队列——被复位打断的 TU 剩下的 beat 永远不会来了。

结果：`tus=2 resets=1 data_errors=0 done_errors=0 unexpected=0 pending=0`。
含义是：复位打断了一个在飞 TU，此后**没有吐出任何脏 beat**，复位后的 TU 逐位
正确。`unexpected=0` 就是"没吐脏数据"的直接证据。

### 四、负向用例从 2 个扩到 8 个

新增 6 个，每个对应 RTL 里一条具体检查：

| 用例 | 违反的规则 | RTL 位置 | 实测反应 |
|---|---|---|---|
| `neg_lfnst_xform` | LFNST 开启但变换类型非 0 | `:775-778` | 1 次 protocol_error |
| `neg_lfnst_mode3` | LFNST mode=3 非法编码 | `:780-781` | 1 次 protocol_error |
| `neg_addr_overrun` | 数据地址越过 TU 最后一点 | `:2434-2436` | protocol_error + 4 条数据错 |
| `neg_stray_end` | 没有 TU 在填充时发 end | `:2438-2439` | 1 次 protocol_error |
| `neg_no_end` | 填充永不关闭 | — | 0 beat，1 个 TU 悬挂 |
| `neg_short_beats` | 只发一半输入就 end | — | TU 完成但 4 拍全错 |

后两个是 TB 级检测：DUT 不报协议错，但"不关闭填充就不该出 beat"和"截断输入
不该复现金标准"这两条由 scoreboard 兜住。

### 五、多 agent 与 virtual sequencer

先查了 DUT 到底有没有两路通道，结论是**没有**：

```
its_if.sv 端口：it_info/it_data_in/it_data_addr/it_data_in_vld/it_data_end
                + it_data_out_req（单个）/it_data_out/it_data_out_vld
```

一路输入、一路输出、单个 req。所以「两个激励 agent 并发」只能重复驱动同一批
管脚，那是假并发。因此按**管脚组**拆，拆出来的是真独立的 agent：

| 组件 | 拥有管脚 | 类型 |
|---|---|---|
| `its_driver` | `it_info*` / `it_data_in*` / `it_data_addr` / `it_data_end` | 激励 agent |
| `its_grant_driver` | `it_data_out_req` | 反压 agent |
| `its_monitor` | 只读观察 | 被动 |

反压驱动原本埋在输入 driver 里（`drive_output_grant()`），现在：

- 独立 item `its_grant_item`：`always_grant` / `light_mod` / `light_off` /
  `deep_period` / `deep_len` / `duration_cycles`
- 独立 sequencer `grant_seqr`
- **默认 profile 与旧行为逐字相同**（`light 7/11`、`deep 64/8`），所以原有
  15 个用例的 tus/beats/overlap 数字一个没变

  但有一个必须写明的差别：反压计数器 `cyc` 现在在独立组件里自由计数，起点不再
  与激励 driver 的 `run_phase` fork 点对齐，所以**单看某个短用例，反压 bin 的
  命中会变**（`rect_tu`、`multi_tu_4` 从 backpressure 3/4 变成 2/4）。DUT 侧
  行为不受影响，16 个用例合并后仍是 4/4、总覆盖率仍是 52/54（2026-11-10 旧模型口径；
  当前 25 例、8 组 56 bin，见文首）。这种"bin 相位变了
  但结论不变"的差别如果不说，事后对不上数就说不清。
- `duration_cycles` 到期自动回落默认 profile，sequence 不需要知道时钟周期

`its_virtual_sequencer` 持有 `in_seqr` 与 `grant_seqr` 两个句柄，
`its_vseq_stress` 用 `fork...join` 同时启动激励序列与 profile 序列：

```systemverilog
fork
    stim.start(p_sequencer.in_seqr);     // 12 个 TU
    prof.start(p_sequencer.grant_seqr);  // 三档反压
join
```

实测日志证明两路真的在协作：

```
ITS_VSEQ] vseq tu_count=12 tu_start=0
ITS_GRANT] profile: grant always=0 light=5/9 deep=32/4 dur=6000
ITS_GRANT] profile: grant always=1 light=7/11 deep=64/8 dur=3000
ITS_GRANT] profile: grant always=0 light=3/5 deep=24/10 dur=6000
ITS_GRANT] profile expired, default restored
ITS_VSEQ] vseq complete tus=12 beats=200 overlap=11
```

`tus=12 beats=200 overlap=11 data_errors=0` —— 反压被程序化改变的同时，输出
仍然逐位正确。

**边界**：这是「两个真独立 agent + virtual sequencer」，不是「两路 DUT 通道
并发」。后者 DUT 不提供，硬做只能是假验证。

### 六、过程中被抓出来的三个 bug

**`do_copy` 没实现**：`uvm_object::copy()` 不报错也不复制，派生 item 变成全 0
描述符，于是非法描述符 → driver 死等 `it_data_in_req` → 仿真挂死十几分钟。
补 `do_copy` 后正常。

**`send_end_only` 无条件等 req**：裸 end 测试里没有 TU 在填充，`it_data_in_req`
永远不拉高，同样挂死。加了 `ignore_req` 参数。

**`-code bces` / `-du xxx` 不合法**：这个版本的 vcover 只认 `-du=xxx`，且不接受
`-code`。抄 D1 脚本的最简写法后正常。

三处挂死/失效都不是读代码看出来的，是靠加超时守卫和实跑暴露的。现在
`send_data` / `send_end_only` 里都有 20 万拍守卫，DUT 不再要数据会直接
`uvm_fatal` 而不是挂住。

## D5 回归（原始三个动作，2026-11-10 的 22 例口径）

> 结构与判定规则沿用至今；用例数已从 22 条增到 **25 条**（新增 `grant_*` 三例与
> `tail_stress`），本节的结果段落标的是 2026-11-10 那一次。

三个动作按方案 84–87 条实现：

| 动作 | 实现 |
|---|---|
| 用例列表外置 | `cases.json`，runner 不内嵌任何用例名 |
| 覆盖率合并 | 跨运行取 bin 并集，输出每组合与总体 |
| 失败分类自动输出 | `REGRESSION.json` 的 `failure_classes` |

### 判定与日志文本解耦

这是 D5 的关键约束。做法是让 TB 自己写结构化结果：

`its_base_test::write_result_file()` 在 `report_phase` 把覆盖 bin 计数和
`tus/beats/data_errors/done_errors/protocol_errors/unexpected/pending/overlap/
uvm_error/uvm_fatal` 逐行写成 `key=value`，路径由 `+RESULT_FILE=` 指定。
（bin 数当时是 54，现在 56；见文首。）

runner 只读这个文件做判定，**从不 grep 仿真日志**。所以 UVM 消息文案改动
不会翻转判定结果。

### 状态词表

按方案要求「SKIP 视为 INCOMPLETE，DIRTY/失败/缺阶段一律不算 PASS」：

| 状态 | 含义 |
|---|---|
| `PASS` | 所有期望字段全中，且 `uvm_fatal == 0` |
| `FAIL/<类>` | 字段不符，带具体类别 |
| `INCOMPLETE` | 结果文件缺失/为空/超时/被跳过 |
| `DIRTY` | 结果文件存在但坏（重复键、缺必填字段、退出码非零却结果干净） |

失败类别：`UVM_FATAL`、`UVM_ERROR_COUNT`、`EXPECTED_ERROR_MISSING`、
`TUS_MISMATCH`、`BEATS_MISMATCH`、`DATA_ERRORS_MISMATCH`、`PENDING_MISMATCH`、
`OVERLAP_NOT_OBSERVED`、`NO_RESULT_FILE`、`EMPTY_RESULT_FILE`、
`MISSING_FIELD:<名>`、`RESULT_DUPLICATE_KEY:<名>`、`SKIPPED`。

### 判定逻辑本身有测试

七个真实用例全过，失败分支本来一行都不会执行，所以另加
`run_regress.py selftest`：喂 13 个构造出来的结果（含 fatal、错误数不符、
缺结果文件、空文件、重复键、缺字段、tus_min 不足、复位计数不符）和 1 个
覆盖率合并检查，核对分类结果。

```
selftest: PASS (14/14)
```

端到端也验过一次：把 `single_tu` 的期望改成 `beats=999`，runner 报
`FAIL/BEATS_MISMATCH`、退出码 1——说明失败确实能被分类出来，不是只会报 PASS。

### 结果（2026-11-10，22 例；B3 基线为 25/25）

```
[regress] 16 case(s) from cases.json
  [single_tu]        PASS  tus=1   beats=4
  [rect_tu]          PASS  tus=1   beats=8
  [multi_tu_4]       PASS  tus=4   beats=32   overlap=3
  [multi_tu_16]      PASS  tus=16  beats=524  overlap=15
  [neg_wrong_golden] PASS  uvm_error=4        （负向对照，期望报错）
  [neg_illegal_desc] PASS  uvm_error=1  protocol_errors=1
  [sweep]            PASS  tus=369 beats=45636 overlap=368
  [rand]             PASS  tus=10  beats=2472  （seed 12345）
  [neg_lfnst_xform]  PASS  protocol_errors=1
  [neg_lfnst_mode3]  PASS  protocol_errors=1
  [neg_addr_overrun] PASS  protocol_errors=1  data_errors=4
  [neg_stray_end]    PASS  protocol_errors=1
  [neg_no_end]       PASS  beats=0  pending=1
  [neg_short_beats]  PASS  data_errors=4
  [reset_mid_tu]     PASS  tus=2  resets=1  data_errors=0
  [vseq_multi_agent] PASS  tus=12 beats=200  overlap=11
  [neg_zero_data]    PASS  tus=1  beats=4  data_errors=4   （scrub 窗口内 end）
  [neg_desc_flood]   PASS  tus=0  beats=0  protocol_errors=1  pending=1
  [neg_end_only_fill] PASS tus=1  beats=4  data_errors=4   （fill 窗口内裸 end）

status: PASS 19
merged functional coverage: 52/54 = 96.30%
summary: 22/22 PASS，退出码 0
```

当时的 52/54 是旧覆盖模型（含 `cg_sat`）；当前模型 8 组 56 bin，原始 54/56、按已记录
排除项 54/54，依据是 `B3_FREEZE.json`。

### 覆盖率合并的口径

合并用**扁平 bin 命中率**（命中 bin 数 / 定义 bin 总数，共 54 个），因为跨运行
唯一有定义的操作是 bin 并集。这与覆盖组自报的 `get_coverage()` 在部分命中时
权重不同（`single_tu` 下 `shape` 自报 14.67%，扁平口径是 1/25 = 4.00%），
但两者在 100% 时一致。两个数字不能混用，文档里分别标明。

## D3 验收标准对照（方案第 66–69 块；2026-11-10 的 22 例口径）

| 标准 | 状态 | 依据 |
|---|---|---|
| `uvm_info` 层级不乱、逐位顺序正确 | 满足 | 22 个用例逐 beat 比对，40 位全等；`sweep` 共 45636 拍零差异 |
| 多个 TU 并行测试稳定 | 满足 | `sweep` 368 次重叠接纳，`multi_tu_16` 15 次；driver 不在 TU 之间等 done |
| 故意注错时 scoreboard 能报错 | 满足 | 金标准人为翻转 1 bit → 恰好 4 条 `ITS_DATA_MISMATCH`；非法描述符 → `ITS_PROTOCOL_ERROR` |

## 定向细节

- **背压**：`it_data_out_req` 平时按 `%7/%11` 双周期模式拉低，另每 64 拍注入一次
  连续 8 拍深停拍。没有深停拍时 `backpressure` 的 ≥3 bin 和重叠接纳都上不去
- **Sparse TU**：`input_count == 0` 的用例只发独立的 `it_data_end`，不发数据拍。
  `sparse_mode` 决定 end 落在哪个窗口：`2` = bind 后的 scrub 窗口内（DUT 按零数据
  退休该 TU），`0` = fill 窗口打开后（end-only marker，不产生数据命令）
- **done 配对**：scoreboard 要求 `done` 恰好落在最后一个 beat，且全 TU 只出现一次
- **负向对照的必要性**：`neg_wrong_golden` 翻转金标准后仍能"跑完"，若 scoreboard
  是空壳就查不出来；这条用例证明检查器可被证伪
- **覆盖率探针**：`scrub_active` / `fill_active` / `lfnst_busy` / `kernel_busy` /
  `output_active` 由 TB 顶层 `assign` 到接口，不改 RTL；`vsim` 需
  `-voptargs=+acc`，否则这些内部信号被优化掉，vopt 直接报错

## 自查发现并修正的不一致（2026-11-10）

做完之后逐条核对「文档写的 vs 实际跑的」，找出 7 处，全部已修：

| # | 问题 | 具体 | 处理 |
|---|---|---|---|
| 1 | 文档用例数滞后 | README 三处写「15 个用例」「7 个用例」，实际已是 16 个 | 改为 16 |
| 2 | 冒烟流程用例数写错 | README 写「跑 6 个用例」，`run_its_uvm.py` 实跑 7 个，自己输出的也是 `7/7 passed` | 改为 7 |
| 3 | 文件表缺项 | `probe_case.py`、`cases.json`、`run_regress.py` 没进文件表 | 补齐，并标明探针不在流水线里 |
| 4 | 自检用例数滞后 | README 写 `selftest 10/10`、9 个构造用例，实际 14/14、13 个 | 改为 14/14 |
| 5 | 覆盖率无机器可读产物 | 只有 `coverage_uvm_dut.txt` 这种给人看的文本，回归门禁无法比对 | `coverage` 阶段增写 `run/COVERAGE_CODE.json`，落库为 `D8_CODE_COVERAGE.json` |
| 6 | 用例表与测试类未对账 | 15 个测试类是否都被 `cases.json` 覆盖，之前没人查过 | 逐一比对：15 个非基类测试全部有用例（`its_multi_tu_test` 用两次），无孤儿测试 |
| 7 | 证据 JSON 无说明 | 4 个 `D*.json` 名字没人解释 | 进文件表，各写一行用途 |

另外确认了两件容易被误判的事：

- **仓库是 `blob:none` 部分克隆**（`remote.origin.promisor=true`、28448 个已跟踪
  文件、2327 个未取回 blob）。所以 `git ls-tree -l` 会尝试联网取对象，离网就失败；
  用它算出来的"仓库体积"只是已取回对象的子集，不能当真实体积报。
- **D3_RESULTS.json 已按当前代码重新生成**。重跑发现 3 个短用例的反压 bin 命中
  变了（原因见上文 agent 拆分那段），tus/beats/errors/overlap 全部不变。

## 已知限制

- **官方规则 Q01–Q06 仍全部 OPEN**（`01_docs/current/SPEC_CLARIFICATIONS.md`），
  `official_equivalence = NOT_PROVEN`。本套验证证明的是"在这些解释下协议与数值一致"，
  不是"官方认定等价"
- 数值正确性依赖项目向量集（369 case），UVM 层未独立实现变换模型
- 随机化的对象是用例抽取/顺序/间隔，不是描述符本身的随机生成
- `stall_phase` 的 lfnst / compute 两 bin 经证明不可达
  （`A_STALL_UNREACHABILITY.md`），原始 54/56 不改分母
- `sweep` 的 37 差额暂缓：它是单例计数差（工具链侧），当前报告与缺口清单都不依赖它
- 两个 agent 按管脚组拆分（激励 / 反压），**不是两路 DUT 通道并发**；DUT 只有
  一路输入和一路输出，这是接口决定的
- 复位只测了"处理途中拉低 rst_n"一种时序，没有覆盖复位抖动或多拍复位
- DUT 覆盖率是 25 个用例合并的 DUT 单模块口径，不是全设计口径，也不是与 D1
  定向套件合并后的数；跨套件合并（UCDB 联并）尚未做
- 覆盖率合并（功能）是 bin 并集，不做加权
- 代码覆盖率有归因（`D8_GAP_ATTRIBUTION.md`，2026-11-10 快照；当前清单由
  `cov_extract_gaps.py` 重生成）：其中"零馈送量向量"一类只是**未能证明可达**，
  不是**已证明不可达**；要证明需要形式化论证或用 `force` 注入，后者会越过协议层
  验证的边界，尚未做
- **`kernel_h_rd_raw_tail` 那 11 行 + 2 个分支**：协议管脚构造不出来，D1 是用
  `force dut.u_unified_p4_kernel.in_req` 打进去的。已实测宽变换 + 600 拍输出关断也
  不行。要覆盖只能加白盒 force 类用例，属另一个验证层级，未做
- 分支缺口账目有一次对不齐：`vcover` 摘要报 144 miss，明细 CSV 是 145 行，
  **差 1 行原因未查明**，两边原始数字都保留
- 两个 Notion 集成 token 待轮换（单独登记，不影响工程完成度）