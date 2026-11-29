# Why `stall_phase.2` (lfnst) and `stall_phase.3` (compute) cannot be sampled

Status: the `kernel_busy` branch is complete.  The `lfnst_busy` branch is
complete as of the gather-attribution rewrite in section 3.1; the earlier version
cited `if (lfnst_run_q)` (wrapper:2642) as the context of the start pulse, which
that block does not establish.  Raw denominator stays at 8 groups / 56 bins; the
report says *measured 54/56, of which 2 are proven unreachable*, and *54/54 over
reachable targets* - the 54/54 is computed against the approved exclusion set
{both bins}, so if section 3.1 were wrong, the reachable figure would be wrong
with it.

Every claim below names the line it depends on.  Nothing here is inferred from
"the regression never hit it": that is the observation, not the argument.

## 1. What a hit would require

The monitor samples on every clock edge (`03_verification/uvm/its_uvm_pkg.sv`):

    stalled = dbg_output_active && !it_data_out_req;        // :1711
    if (stalled) begin                                     // :1712
        if (dbg_lfnst_busy)  phases[PH_LFNST]   = 1;       // :1718
        if (dbg_kernel_busy) phases[PH_COMPUTE] = 1;       // :1719
    end

The stage flags are latched **only inside `if (stalled)`**, and the bins count
`item.stall_phases[p]` (`:2169`).  So a hit on either bin requires, on one and
the same edge:

    output_active == 1  &&  (lfnst_busy == 1  ||  kernel_busy == 1)

The three bits are the RTL signals themselves, not a reconstruction
(`its_uvm_tb.sv:49-51`: `dut.lfnst_busy`, `dut.kernel_busy`,
`dut.output_active`).  A hit also requires the request to be low on that edge
(`req == 0`), so:

    P:  output_active == 1  =>  lfnst_busy == 0  &&  kernel_busy == 0

is *stronger* than what the bins need.  P on every edge for every stimulus is
therefore sufficient to prove both bins unreachable - it is not the necessary
condition, because a design could in principle be busy during output and still
never stall with `req == 0`.  The rest of this file proves P by two independent
branches, one per busy signal.

## 2. `kernel_busy` branch

`kernel_busy` is the `busy` output of the P4 kernel (`unified_p4_kernel.sv:44`,
connected at `unified_its_wrapper.sv:482`):

    busy = load_active_q || ingress_valid_q || issue_active_q ||
           issue_desc_valid_q || (fifo_count_q != 0) ||
           (reserved_groups_q != 0) || (ready_count_q != 0) ||
           s0_valid_q || s1_valid_q || s2_valid_q || s3_valid_q ||
           s4_valid_q || s5_valid_q || s6_valid_q || pipe_out_valid_q ||
           any slot_state_q[i] != SLOT_FREE          // :894-905

### 2.1 At the first edge with `output_active == 1`

`output_active` is assigned the value 1 at exactly one place,
`unified_its_wrapper.sv:2847`, inside state `K_H_WAIT_COMMIT`, and only after

    if (result_last_commit_seen_q && !result_cmd_valid_q) begin   // :2841
        kernel_run_q  <= 1'b0;                                    // :2843
        kernel_phase_q <= K_IDLE;                                 // :2844
        output_active <= 1'b1;                                     // :2847

That state is entered from `K_H_DRAIN` on `kernel_done` (`:2816`, `:2834`), which
is the kernel's `done`, asserted on the final `out_last_fire`
(`unified_p4_kernel.sv:882-883`).  At that fire - the last pop of the kernel's
output queue - each term of `busy` is already 0:

| term | why it is 0 at the final fire |
|---|---|
| `fifo_count_q` | decremented by the final pop itself (`:747-753`); `out_last_fire` is that pop |
| `reserved_groups_q` | decremented by every `out_fire` (`:885-890`); this is the last one |
| `ready_count_q` | the run's only input group was dequeued when its descriptor was issued (`:874-880`); the wrapper admits one TU at a time (`wrapper:1354`) |
| `slot_state_q[i]` | set `SLOT_FREE` when the last descriptor was consumed (`:863-864`), several cycles before the last beat left the pipeline |
| `s0..s6_valid_q`, `pipe_out_valid_q` | the fired token is last in issue order, so no earlier token can still be in the fixed-order pipeline (`:557-613`) |
| `load_active_q`, `ingress_valid_q`, `issue_active_q`, `issue_desc_valid_q` | the load and the descriptor run have completed (`:812-819`, `:850-864`), and no new `start_accept` can occur in `K_H_DRAIN`/`K_H_WAIT_COMMIT`: `kernel_start` requires phase `K_V_START` or `K_H_START` (`wrapper:1372-1377`), and `kernel_in_valid` requires the `K_V_*`/`K_H_FEED` phases (`wrapper:1378-1392`) |

So `kernel_busy == 0` at the edge `output_active` becomes 1.

### 2.2 For the whole output window

While `output_active == 1`:

* `kernel_run_q == 0`: it was cleared at `:2843`, in the same edge, and is set
  again only at `:2555` (admission) or `:2675` (after LFNST).
* The entire phase machine is inside `if (kernel_run_q)` (`:2704-2705`), so no
  phase transition occurs, `kernel_start` cannot rise (`:1372-1377`), and
  `kernel_in_valid` cannot rise (`:1378-1392`).  No `start_accept`, no ingress.
* `compute_valid` - the only other admission path - is gated by
  `!output_active` (`:1354`), so no new run can be admitted either.
* With no start, no ingress and no issue, every term of `busy` keeps its entry
  value, and all of them are 0 at entry by 2.1.

`output_active` leaves 1 only on `output_last_fire` (`:2627-2631`).  Therefore
`kernel_busy == 0` on every edge of the output window.

## 3. `lfnst_busy` branch

`lfnst_busy` is the `busy` output of the bounded LFNST engine
(`bounded_lfnst_engine.sv:22`, connected at `unified_its_wrapper.sv:492`):

    busy = (state_q != ST_IDLE) || mul_valid_q || product_valid_q ||
           red1_valid_q || red2_valid_q || red3_valid_q ||
           red4_valid_q || red5_valid_q || out_valid        // :152-154

### 3.1 The only way the engine starts: gather request -> read command -> last
response -> start pulse

The engine can only be started by its `start` input, and `start` is
`lfnst_start_q` (`wrapper:489`).  That register is raised at exactly one place
(`wrapper:2376-2381`):

    if (lfnst_mem_resp_pending_q) begin                       // :2372
        lfnst_input_terms_q[...] <= lfnst_mem_resp_valid_q
                                    ? lfnst_mem_resp_data_q : '0;  // :2373
        if (lfnst_mem_resp_last_q)
            lfnst_start_q <= 1'b1;                            // :2380
    end

so the direct condition is "a response for the LFNST owner arrived, and the
command that produced it carried `last`".  An earlier version of this section
cited `if (lfnst_run_q)` (`wrapper:2642`) as the context of this pulse.  That is
wrong: `:2642` is a later, separate block that captures `lfnst_out_data` into the
grid; it does not enclose `:2380`, and `lfnst_run_q` alone would not exclude a
late last response.  The attribution has to be made through the request path:

* **Requests are generated only while gathering.**  A gather request is issued
  under `if (lfnst_gather_q && (!lfnst_mem_req_q || lfnst_mem_req_accept))`
  (`wrapper:2387-2388`).  `lfnst_gather_q` is set only at admission
  (`wrapper:2594`, inside the `compute_valid` branch at `:2520`, which requires
  `!output_active` at `:1354`), and it is cleared by the issue of the sixteenth
  request (`wrapper:2410-2413`).  So one run issues exactly sixteen requests, all
  from a context that cannot exist while output is active.
* **Requests are tagged, and the tag rides with the command.**  Request 15 is
  the one that carries `last` (`wrapper:2406`).  The response side copies its
  metadata from the same physical read command - "so a cache response can never
  be associated with a different gather index" (`wrapper:2416-2427`), including
  `lfnst_mem_resp_last_q <= rd_cmd_lfnst_last_q` (`:2427`).  Therefore the start
  pulse at `:2380` can only be produced by the response to the sixteenth
  request; a response to any other request cannot raise it.
* **Drain.**  The gather is already off when that response lands
  (`lfnst_gather_q` cleared at the issue of request 15, `wrapper:2410-2411`), so
  no further request can be generated in that run, and `lfnst_mem_resp_pending_q`
  is a one-cycle flag: defaulted low every cycle (`wrapper:2364`) and set only by
  an accepted response (`:2419-2421`).  Once the start pulse has fired, the
  remaining path is the engine's own pipeline; there is nothing left in flight on
  the gather side that could raise `lfnst_start_q` a second time.

With the start pulse attributable and one-shot, engine activity is confined to
the window between that pulse and `lfnst_done`:

    start pulse      lfnst_start_q <= 1                     // :2380
    engine runs      done at red5_last                      // engine:291-292
    lfnst_done    -> lfnst_run_q  <= 0                      // :2673-2674
                  -> kernel_run_q <= 1, phase K_V_START     // :2675-2676
    ... full vertical + horizontal kernel run ...           // :2705-2852
    K_H_WAIT_COMMIT -> output_active <= 1                    // :2841-2847

The engine's residue after `done` is a single cycle: `out_valid` and `done` are
both defaulted to 0 every cycle (`engine:231-233`) and asserted for one cycle at
`:286`/`:292`, and every other `busy` term has already shifted out by the time
`red5_last_q` fires (`:270-292`).  The wrapper, meanwhile, cannot reach
`output_active` without the whole kernel run in between - seven phase entries at
minimum (V start/feed/drain/wait-commit, H start/feed/drain, H wait-commit), one
per edge at the fastest.  So the engine is idle with margin before the output
window opens.

### 3.2 For the whole output window

The engine can only start from a start pulse, and a start pulse needs a `last`
response on the LFNST owner (`wrapper:2372-2381`), which needs a request, which
needs `lfnst_gather_q` (`wrapper:2387`), which is set only at admission
(`wrapper:2594` inside the `compute_valid` branch at `:2520`) and that requires
`!output_active` (`:1354`).  So while output is active no request can be issued,
no `last` response can follow, and no start pulse can be raised.  The engine has
no autonomous start (`engine:295-300` requires the `start` input) and no state
that restarts itself.  `lfnst_run_q` is additionally 0 for the whole window
(cleared at `:2673` before the kernel run, set only at `:2592`), but the proof of
the busy signal rests on the start-pulse chain above, not on that flag alone.
`lfnst_busy == 0` on every edge of the output window.

## 4. Conclusion for the two bins

Both branches establish P on every edge, independent of the stimulus.  P is
stronger than the bins need (they also require `req == 0`), so it is sufficient:
the two bins are unreachable **by construction**, not merely unhit.

* `stall_phase.2` (lfnst) and `stall_phase.3` (compute) are structurally
  unreachable while the RTL is as cited here;
* the measurement agrees: zero hits over the 25-case regression.

Report wording:

    原始命中（分母不变）    54/56 = 96.43%
    其中已证不可达          2 个（stall_phase.2, stall_phase.3）
    按可达目标统计          54/54 = 100%

The 54/54 is computed against the approved exclusion set {stall_phase.2,
stall_phase.3}, and the lfnst half of that set rests on section 3.1 as rewritten
above.  The raw number is not rewritten to 56/56.  That would only be correct if
the two bins were actually sampled, which would contradict section 2 or 3 - it
would mean either the proof is wrong or the RTL changed.

## 5. Runtime corroboration

The proof is a reading of the RTL, so the monitor also counts, on **every** edge
rather than only on the stalled ones the bins sample (`its_uvm_pkg.sv`, new
`ITS_OUT_STAGE_BUSY` per-edge check):

    if (dbg_output_active === 1'b1) begin
        out_cycles++;
        if (dbg_lfnst_busy === 1'b1 || dbg_kernel_busy === 1'b1) begin
            out_busy_cycles++;
            `uvm_error("ITS_OUT_STAGE_BUSY", ...)
        end
    end

Result files carry `out_cycles=` and `out_busy_cycles=`.  Over the 25-case
regression (scope: all 25 cases in `cases.json`):

    output-active cycles      72,721
    of which a stage is busy       0
    cases with output activity 16 of 25
    largest single case         sweep, 66,854 cycles

This is corroboration, not the proof: it says the invariant held on the stimulus
that was run, over 72.7k cycles, including the queued and backpressure cases
where a second TU is waiting.

## 6. What this does not establish

* It is a manual argument over the cited lines, not a machine-checked or formal
  proof.  Any edit to those lines invalidates it.
* It covers these two busy signals and their reachability only.  It says nothing
  about the other four `stall_phase` bins, and nothing about coverage of the
  output-stage bins themselves.
* `ITS_OUT_STAGE_BUSY` fires if the invariant is ever violated, so a future RTL
  change that overlaps compute with output turns the regression red instead of
  silently making these two bins reachable.
* The 72,721-cycle measurement is over the 25-case scope only; it is not a claim
  about all possible traffic.
* Section 3.1 argues that a start pulse can only come from the sixteenth gather
  response and only once.  It does not argue about response ordering for the
  other fifteen: they only write `lfnst_input_terms_q` (`wrapper:2373`) and
  cannot raise `lfnst_start_q`, so ordering does not matter for `lfnst_busy`,
  but a reader looking for a full ordering proof will not find one here.