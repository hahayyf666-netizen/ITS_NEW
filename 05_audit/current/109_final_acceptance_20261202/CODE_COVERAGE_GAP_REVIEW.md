# Wrapper Code Coverage Gap Review

Scope is ModelSim SE-64 2020.4 `-du=unified_its_wrapper`, 43 accepted UVM runs at `ac70ed5d0f699c11de8cd907ed7903843ae7421b`. Counts come from the [merged DUT report](../src/03_verification/uvm/evidence/final_closure/coverage_uvm_dut.txt), [detailed report](../src/03_verification/uvm/evidence/final_closure/coverage_uvm_details.txt) and [statement/branch ledger](../src/03_verification/uvm/evidence/final_closure/UVM_GAPS.csv). The original denominator is used throughout.

| Metric | Hits / bins | Uncovered | Coverage |
| --- | ---: | ---: | ---: |
| Statements | 844 / 892 | 48 | 94.61% |
| Branches | 379 / 424 | 45 | 89.38% |
| Conditions | 92 / 135 | 43 | 68.14% |
| Expressions | 118 / 161 | 43 | 73.29% |
| Assertions | 27 / 27 | 0 | 100.00% |
| FSM states | 9 / 9 | 0 | 100.00% |
| FSM transitions | 14 / 26 | 12 | 53.84% |
| Toggle directions | 2153 / 5229 | 3076 | 41.17% |

## Statement and branch attribution

| Classification | Source area | Statements | Branches | Justification and limit |
| --- | --- | ---: | ---: | --- |
| Uncalled functions | 841–897 | 21 | 20 | `scan_row` and `scan_col` each have one definition and no call in the wrapper. The same region contributes 12 condition terms. |
| Defensive or structurally unreachable during legal operation | 736/750/764/921, 2578–2717 | 10 | 14 | Index default arms and associated tool rows. START-to-DRAIN shortcuts and the invalid-phase default have the second-batch state proof under continuous non-reset sampling. |
| Internal failure path | 1327–1354, 2502–2505 | 6 | 8 | LFNST data invariant failures and internal `kernel_error` / `lfnst_error`; the invalid external descriptors use the separate descriptor rejection logic. |
| White-box witness only | 2143–2178 | 11 | 2 | H raw-capture tail. Historical force evidence informs the diagnosis. No valid port stimulus reached this arm in the frozen runs. |
| Reachability open | 1507 | 0 | 1 | `scrub_active` in the fill-commit assertion context. Existing checks verify write enables, but the evidence here does not establish reachability of this conjunction. |
| Total | | 48 | 45 | Counts cross-check against the complete ledger. |

## Remaining code metrics

- **Directed stimulus candidate.** The wrapper's sticky `protocol_error` sets under an illegal descriptor and clears on reset (1852, 2295–2304), so a legal testbench sequence can target its falling transition by resetting the same instance immediately after detecting the error. The merged report shows only the rise. This is a code-coverage candidate, outside this acceptance run.
- **Conditions and expressions.** The detailed report accounts for 43 uncovered terms in each metric. It includes the 12 conditions in the uncalled helpers, output range or shape guards, and masked terms. The fill-ready expression at 810–812 is algebraically constant because commit equals valid. Other non-masking combinations, including partially classified H-return and commit terms, stay open where the evidence is insufficient to prove them unreachable.
- **FSM transitions.** Uncovered IDs are 1, 4, 5, 8, 10, 13, 14, 17, 18, 21, 22 and 24. The [second-batch proof](../src/03_verification/uvm/BATCH2_FSM_REACHABILITY.md#4-13-项未命中转移及审核候选) applies to consecutive non-reset samples. Per-case R5 evidence accounts for the additional, reset-driven ID 11. All 26 transitions remain in the raw denominator.
- **Toggle directions.** Examples include width-limited high bits (`scrub_index[10:11]` through the 1024-word sweep), internal temporaries, constant `fill_wr_cmd_ready`, and the real sticky-error falling transition above. The 3,076 missing directions remain in the raw report. The per-signal detail preserves attribution candidates for other directions.

No new coverage exclusions or bin changes were applied. Percentages are evidence from this run under its scope.
