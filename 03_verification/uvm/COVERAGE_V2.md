# ITS Functional Coverage V2

## Final closure (2026-12-02)

[FINAL_COVERAGE_FREEZE.json](FINAL_COVERAGE_FREEZE.json) records **43/43 cases and 485/485 raw functional bins** from the complete third-batch regression. All eight legacy open targets have real DUT witnesses in that run. The 485 declarations and their sampling predicates are the same as in the original V2 model. The independent S03/S04 checks and the fault injections have separate evidence and do not contribute any coverage.

The V2 record below remains the historical **30/30, 477/485 (98.35%)** snapshot. See the [final acceptance](BATCH3_FINAL_ACCEPTANCE.md) for measurements and replay instructions.

---

V2 uses ModelSim SE-64 2020.4 and the bundled UVM 1.1d library. The regression
writes to `run/v2`. The historical B3 snapshot and its commands are associated
with commit `2325d59`.

## Acceptance

| Batch | Evidence |
| --- | --- |
| Compatibility | A 4x4 LFNST test observed one descriptor and four valid results in each of V, H and LFNST. The wide samples matched their registered clip results. A two-bin static covergroup reported exactly one hit. |
| Sampling | The monitor observes desc_push and maintains an epoch and accepted sequence number. Bind consumes the pre-edge FIFO head. A full FIFO rejection and the reset marker do not create accepted TUs. A partial-bit X/Z injection with known low bits raises ITS_H_DATA_X. |
| Configuration and data | Sweep checks 169 primary and 200 LFNST accepted configurations exactly once. The new sparse and clip test covers 7 input classes, including explicit zero as a robustness case, and both signs of each of three intermediate signed16 clips. |
| Transactions and timing | Lifecycle 7/7, dual slot 4/4, output position/depth 12/12. Directed tests observe an end on the final scrub edge, an end after the last input, H-phase reset and two-slot reset. |
| Freeze | 30/30 results match expectations. Raw coverage is 477/485 (98.35%). Eight UVM targets are open and individually explained by the freeze. |

The raw count includes diagnostic projections and the robustness case. The
configuration keys and first witnesses can be traced in the freeze and in
`run/v2/COVERAGE_CONFIGS.json`. Code coverage uses
`vcover report -du=unified_its_wrapper`. Independent TB results have their
own evidence and do not enter the UVM numerator.

## Reproduce and verify

Run from `03_verification/uvm`.

```powershell
python -B run_regress.py all
python -B run_regress.py coverage
python -B run_regress.py selftest
python -B a5_selftest.py
python -B a5_final_fatal.py
python -B b2_probe_run.py single_tu
python -B coverage_v2_checks.py fixtures
python -B coverage_v2_checks.py xz
python -B coverage_v2_freeze.py --selftest
```

The independent qualification entry and its dependencies are in
`01_docs/current/FUNCTIONAL_REPLAY.md`. Place the qualification results
under `run/v2`, and pass their directory and the printed fixture directory to
`coverage_v2_freeze.py --qualification <dir> --fixtures <dir>`. Add
`--check` to verify the existing freeze against its local artifacts.

This freeze used `run/v2/qfull3`, `run/v2/standalone_fixtures_v2` and
`run/v2/spatial_reference_reuse`. The independent 36-test campaign, six
spatial tests and the spatial negative control were rerun. Windows
application control prevented launching the native VTM executable, so the
six spatial tests used the previously qualified 667-case vector file after
checking its SHA-256 against the reference receipt. The freeze records this
as `replayed_verified_reference_vectors`. Q01–Q06 remain deferred and
official equivalence is `NOT_PROVEN`.

