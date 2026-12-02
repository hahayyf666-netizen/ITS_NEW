# UVM 验证交付 · 当前状态（2026-11-29，C 阶段收尾后重写）

## 当前冻结｜2026-12-02

| 项目 | 最终结果 |
| --- | --- |
| 工作分支 | `dv/d10-checker-hardening` |
| 完整 ModelSim 回归 | 43/43 符合预期，原 37 项 + 五项非法描述符 + Slot 1 复用 |
| V2 原始功能覆盖 | **485/485（100.00%）**，原分母保持 485，无排除 |
| Wrapper 代码覆盖 | 语句 94.61%、分支 89.38%、条件 68.14%、表达式 73.29%、断言 100.00%、FSM 状态 100.00%、迁移 53.84%、翻转 41.17% |
| 工程契约 | Q01–Q06 仍 OPEN，`official_equivalence=NOT_PROVEN` |

[最终验收及复现步骤](BATCH3_FINAL_ACCEPTANCE.md) · [最终冻结](FINAL_COVERAGE_FREEZE.json) · [原始证据](evidence/final_closure/) · [V2 历史冻结](COVERAGE_V2_FREEZE.json)

以下 25 项阶段记录保留为历史，`B3_FREEZE.json` 和 `COVERAGE_V2_FREEZE.json` 分别保留其各自的用例、分母和依据。

---

这份文件是**单一索引入口**：当前版本、数字与依据、已知边界、历史章节。细节不在这里
重复——每节都指向唯一的权威文件，冲突时以被指向的那份为准。

第一次打开这个目录，读到这里就够了；要动手复验或重跑，走 `README.md` 的
**「复现方法」**一节。

---

## 一、当前状态

| 项 | 值 |
| --- | --- |
| 技术基线 | **`7933460`**（`dv/d10-checker-hardening`） |
| `main` | `71c71c5`（全程未动，本项目不写 `main`） |
| 冻结记录 | `B3_FREEZE.json`（在 Git 里） |
| 输入指纹 | `0256b2d8afbe1537`，与磁盘输入一致 |
| 合并 UCDB | 72024 字节，`5b1b5b40559df574…`，由 25 个输入 UCDB 合并 |
| 冻结时的提交 | 记录里写 `4e1da4d` 且 `status_porcelain` 非空——那一轮的改动随后原样提交为 `7933460`，字节一致，所以现在复验通过 |
| 门禁 | `python b3_freeze.py --check` → `FREEZE INTACT`；`python b3_freeze_selftest.py` → **19/19** |

阶段进度：A（检查器可信化）已验收 → B1/B2/A（输出值域覆盖、两个不可达 bin 的证明）
完成 → C（账目与门禁）收尾。B 里 `sweep` 的 37 差额按约定暂缓，见第四节。

---

## 二、当前数字（全部来自 `7933460` 那一轮，回归 25 例口径）

| 项 | 结果 | 依据 |
| --- | --- | --- |
| 协议回归 | **25/25 PASS** | `run/REGRESSION.json`、`run/RUN_MANIFEST.json`（本地生成） |
| 功能覆盖（原始） | **54/56 = 96.43%** | `B3_FREEZE.json` 的 `overall` |
| 其中已证不可达 | **2 个**：`stall_phase.2`（lfnst）、`stall_phase.3`（compute） | `A_STALL_UNREACHABILITY.md` |
| 按已记录排除项 | **54/54 = 100.00%** | `B3_FREEZE.json` 的 `reachable.over_reachable_targets` |
| 覆盖模型 | 8 组 / 56 bin（`cg_sat` 3 bin 已由 `out_rail` 3 + `clip_signed10` 2 替换） | `B3_FREEZE.json` 的 `bin_list`、`groups` |
| 代码覆盖（DUT 口径） | 语句 85.16% / 分支 72.60% / 条件 67.64% / 表达式 65.21% / 断言 100% / FSM 状态 100% / FSM 迁移 42.30% / 翻转 41.13% | `run/COVERAGE_CODE.json`（回归**之后**由 `coverage` 阶段生成） |
| 代码覆盖缺口 | **290 个未覆盖 bin**：语句 147/991、分支 143/522 | `run/UVM_GAPS.csv` + `run/UVM_GAPS.json`（`cov_extract_gaps.py` 从本轮合并 UCDB 生成，行数与 `-du` 报告交叉核对） |
| 产物一致性 | 25 个结果文件、25 个输入 UCDB 逐个 sha256 复核通过 | `B3_FREEZE.json` 的 `artifacts`、`ucdb` |

三件必须看懂的约定：

1. **原始分母不改。** 报告写 54/56，不写 56/56。只有那两个 bin 真的被采样命中，原始
   命中才会变成 56/56——而那意味着不可达证明错了或 RTL 变了。
2. **54/54 是"按已记录排除项"算的**，排除项就是 `B3_FREEZE.json`
   `reachable.proven_unreachable` 里的两个 ID，其依据是 `A_STALL_UNREACHABILITY.md`
   §2（`kernel_busy`）与 §3（`lfnst_busy`，§3.1 已按 gather 请求→读命令→最后响应→
   start 脉冲 重写归属）。这是人工论证，不是形式化证明。
3. **代码覆盖八项与 D8 UVM wrapper 基线同口径**（`D8_CODE_COVERAGE.json`，22 个
   UCDB，2026-11-10），不是 D1 全设计口径。D1 normal 的语句是 75.21%、分支 60.13%，
   两者不能互比。

代码覆盖缺口的分层（本轮重生成，`-du` 口径，实例已 OR）：

| 类别 | 语句 | 分支 | 说明 |
| --- | ---: | ---: | --- |
| 本轮漏、D1 覆盖（真正的 TB 缺口） | 11 | 2 行 | 全在 `kernel_h_rd_raw_tail` 路径（L2279–2283、L2303–2313）；D1 靠白盒 `force` 打进 |
| 两套流程都漏（死代码或不可达候选） | 136 | 122 | 主因 L841–1085 六个从未被调用的辅助函数 |

`D8_GAPS.csv`（2026-11-10 快照）保留但**不可与本轮对比**：384 行全是实例级丢失、
没有一行 `global_gap`，在本轮 `-du` 口径下一条都不算缺口。

---

## 三、复验与重跑

两种操作写在 `README.md` 的**「复现方法」**一节，这里只留要点：

- **复验已有冻结产物**（不需要 ModelSim、不需要重跑仿真）：
  `python b3_freeze.py --check`、`python b3_freeze_selftest.py`、
  `python doc_consistency.py`（把本文件与 `README.md` 里的数字逐项对齐
  `B3_FREEZE.json`，当前 34/34）、`python doc_paths_selftest.py`（核对 `--check`
  三条失败路径的提示语与退出码，当前 8/8）。
  `B3_FREEZE.json` 在 Git 里，它绑定 25 个输入 UCDB 与 25 个产物文件的哈希。
- **从检出代码生成新一轮**：`python run_regress.py all` 自己会先跑 prep（生成向量 +
  编译），再完成 25 例回归与功能覆盖合并；**代码覆盖合并与缺口清单要再单独跑**
  `python run_regress.py coverage`，最后 `python b3_freeze.py` 生成新冻结。
- `run/` 下的一切（`RUN_MANIFEST.json`、`REGRESSION.json`、`UVM_GAPS.csv`、UCDB）
  都是本地生成的，不进 Git；进 Git 的只有冻结记录和脚本。

---

## 四、已知边界（结项保留）

- **官方规则 Q01–Q06 全部仍为 OPEN**（`01_docs/current/SPEC_CLARIFICATIONS.md`）：
  位宽与字段解包（Q01）、独立 end 的时序（Q02）、位深/范围/移位/裁剪参数（Q03）、
  signed10 的定标含义（Q04）、LFNST-off 的 H/V 合法子集（Q05）、小形状的扫描项数
  （Q06）。本套验证证明的是"在这些解释下协议与数值一致"，**不是**"官方认定等价"。
- **`official_equivalence = NOT_PROVEN`** 继续明示（见
  `03_verification/step12d_engineering/profiles/*.json`）。工程 profile 有界，残余的
  官方等价性未知。
- **`sweep` 的 37 差额暂缓**：37 是 `sweep` 单例计数差（工具链侧），34 是整套计数差；
  当前报告没有依赖它们解释任何 lane 的来源，后续缺口清单也不依赖这个差额。
- **两个 Notion 集成 token 待轮换**，单独登记，不计入工程完成度。
- **X 类检查未在真实 DUT 上触发**：25 例里 `x_errors` / `sig_errors` / `in_errors` /
  `vld_stall_guard` 全为 0，有效性由合成激励与反向自检支撑。
- **数值金标准来自项目向量集**（369 case），UVM 层没有第二个变换模型。
- **两个 agent 按管脚组拆分**（激励 / 反压），不是两路 DUT 通道并发——DUT 只有一路。
- **代码覆盖是 DUT 单模块口径**，未与 D1 的 UCDB 跨套件合并。
- **分支账目有一笔对不齐**：vcover 摘要 144 miss、明细 145 行，差 1 行原因未查明，
  两边原始数字都保留。
- **条件/表达式的块内缺项与汇总口径有粒度差**（44 / 56），未对齐。
- **L616 / L651** 的表达式覆盖率与同行语句命中数矛盾，判不清是内联还是报表问题。
- **tail 那 11+2 行的验证层级**：只有白盒 `force` 能到达，属另一个验证层级，未做。

---

## 五、历史章节（旧数字只在这里，均标明日期与范围）

| 日期 | 范围 | 数字 | 文件 |
| --- | --- | --- | --- |
| 2026-11-12 | A 阶段验收：判定器与反向自检 | 协议回归 22/22；功能覆盖 52/54 = 96.30%（**旧覆盖模型，含 `cg_sat`**）；判定器自检 71/71；检查器反向自检 46/46；独立复核矩阵 1104/1104 | `A_ACCEPTANCE.md` §14 |
| 2026-11-10 | D8 代码覆盖快照 | 22 个 UCDB 合并，八项数字与本轮相同（同口径）；缺口 384 行明细全是实例级 | `D8_CODE_COVERAGE.json`、`D8_GAPS.csv`、`D8_GAP_ATTRIBUTION.md` |
| 2026-11-10 | **D4 单用例历史**：`sweep` 单独跑 369 TU / 45636 beat，报 7 个功能覆盖点（含已废弃的 `sat`） | `sat` 100% 3/3、`stall_phase` 4/6 | `D4_COVERAGE.json` |
| 2026-11-10 | D3 冒烟路径 | 8 个用例 8/8 | `D3_RESULTS.json` |
| 2026-11-10 | D5 回归 | 22 例，功能覆盖 52/54 | `D5_REGRESSION.json` |

`D4_COVERAGE.json` 的明确含义是**单用例历史证据**：一次 `sweep` 的描述符/输出分类
分布，不是回归合并结果，也不含本轮 8 组 56 bin 的模型。给它配一个"历史"标签就够了，
不需要重生成，也不要拿它的百分比与本轮 54/56 相比。

---

## 六、文档层级（冲突时以左列为准）

| 文件 | 权威范围 |
| --- | --- |
| `B3_FREEZE.json` | **当前数字的权威记录**：56 bin 逐 bin 计数、两种口径、25 个 UCDB 与 25 个产物的哈希、输入指纹 |
| `A_STALL_UNREACHABILITY.md` | 两个不可达 bin 的证明（§2 `kernel_busy`、§3 `lfnst_busy`）与逐拍实测佐证 |
| `A_ACCEPTANCE.md` | A 阶段的结论、逐项修前修后、验收边界（历史） |
| `B_PLAN.md` | B 阶段方案；B 的 `sweep` 37 暂缓 |
| `D8_GAP_ATTRIBUTION.md` / `D8_GAPS.csv` | 2026-11-10 的 DUT 层缺口归因（历史快照） |
| `README.md` | 流程怎么跑、怎么复验 |
| 本文件 | 只有索引，不承载细节 |

`main` 分支上的 `B_PLAN.md`、`D3`–`D5` 证据均未改动；本项目全部工作提交在
`dv/d10-checker-hardening`。