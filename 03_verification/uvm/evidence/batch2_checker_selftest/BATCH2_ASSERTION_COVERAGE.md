# Batch 2 assertion coverage

- Wrapper, merged 30-case UCDB: **27/27 (100.00%)**. See [raw wrapper report](wrapper_assertions.txt).
- Observer, merged 30-case UCDB: **15/15 (100.00%)**. See [raw observer report](sva_merged.txt).
- Observer, sweep UCDB: **15/15 (100.00%)**. See [raw sweep report](sva_sweep.txt).

UCDB pass/fail columns below are the actual ModelSim vcover 2020.4 fields. They are not counts of successes or attempts per clock edge. The tool report used here has no assertion attempt or per-edge success field. Antecedents are the independent posedge counters from the same [sweep log](regress_sweep.log). Each has positive activity during sweep, so the evidence for any row does not rest on vacuous evaluation. Sweep has startup reset and no in-flight reset.

| Assertion | Sweep antecedent hits | Sweep UCDB pass / fail | Merged UCDB pass / fail | Scene |
| --- | ---: | ---: | ---: | --- |
| `a_idle_without_run` | 198,341 | 1/0 | 30/0 | Idle, scrub and output intervals outside the kernel run |
| `a_run_without_idle` | 305,570 | 1/0 | 21/0 | Both V/H kernel passes |
| `a_lfnst_exclusive` | 7,624 | 1/0 | 3/0 | LFNST paths before the V pass |
| `a_busy_exclusive` | 3,624 | 1/0 | 3/0 | LFNST engine busy with P4 engine idle |
| `a_admit_lfnst` | 200 | 1/0 | 3/0 | LFNST-on descriptor admitted to compute |
| `a_admit_main` | 169 | 1/0 | 21/0 | LFNST-off descriptor admitted to compute |
| `a_lfnst_handoff` | 200 | 1/0 | 3/0 | LFNST done hands ownership to V_START |
| `a_start_accepted` | 11,784 | 1/0 | 21/0 | Accepted start on V and H |
| `a_start_arms_feed` | 11,784 | 1/0 | 21/0 | Start arms start_sent for both axes |
| `a_no_start_done` | 47,964 | 1/0 | 21/0 | V_START and H_START, including same-edge final accept |
| `a_enter_feed` | 11,784 | 1/0 | 21/0 | V/H start_sent followed by FEED |
| `a_commit_last` | 11,784 | 1/0 | 21/0 | Last group accepted on V/H |
| `a_done_after_commit` | 11,784 | 1/0 | 21/0 | Last ingress commit before V/H completion token |
| `a_one_group_start` | 2,140 | 1/0 | 20/0 | Start and last group accepted on the same edge |
| `a_enter_drain` | 11,784 | 1/0 | 21/0 | V_FEED and H_FEED consume the completion token |

The matrix is backed by the [sweep UCDB](batch2_sweep.ucdb) and [30-case UCDB](batch2_uvm_merged.ucdb). The isolated self-test produced no UCDB.
