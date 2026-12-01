`timescale 1ns/1ps

// Batch 2 white-box verification. All ports are observation-only.
module its_kernel_phase_checks (
    input logic clk, rst_n,
    input logic [3:0] phase,
    input logic running, lfnst_running, kernel_busy, lfnst_busy,
    input logic admit, admit_lfnst, lfnst_done,
    input logic [6:0] width, height,
    input logic start, start_sent, start_accept,
    input logic accept_last, commit_last, vector_done,
    input logic kernel_done, output_done
);
    localparam logic [3:0] IDLE=0, VS=1, VF=2, VD=3, VW=4,
                           HS=5, HF=6, HD=7, HW=8;
    logic starting, feeding, draining, one_group_start;
    assign starting = (phase == VS || phase == HS);
    assign feeding = (phase == VF || phase == HF);
    assign draining = (phase == VD || phase == HD);
    assign one_group_start = start_accept && accept_last;

    // (1) Wrapper phase ownership.
    a_idle_without_run: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        !running |-> phase == IDLE) else $fatal(1, "FSM_B2 idle_without_run");
    a_run_without_idle: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        running |-> phase inside {[VS:HW]}) else $fatal(1, "FSM_B2 run_without_idle");

    // (2) LFNST ownership, handoff and physical busy.
    a_lfnst_exclusive: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        lfnst_running |-> !running && phase == IDLE && !start)
        else $fatal(1, "FSM_B2 lfnst_exclusive");
    a_busy_exclusive: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        lfnst_busy |-> !kernel_busy) else $fatal(1, "FSM_B2 busy_exclusive");
    a_admit_lfnst: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        (admit && admit_lfnst) |=> lfnst_running && !running && phase == IDLE)
        else $fatal(1, "FSM_B2 admit_lfnst");
    a_admit_main: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        (admit && !admit_lfnst) |=> running && !lfnst_running && phase == VS)
        else $fatal(1, "FSM_B2 admit_main");
    a_lfnst_handoff: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        (lfnst_running && lfnst_done) |=> running && !lfnst_running && phase == VS)
        else $fatal(1, "FSM_B2 lfnst_handoff");

    // (3) Start and completion tokens are sampled before the edge updates.
    a_start_accepted: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        start |-> starting && running && start_accept)
        else $fatal(1, "FSM_B2 start_accepted");
    a_start_arms_feed: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        start |=> starting && start_sent) else $fatal(1, "FSM_B2 start_arms_feed");
    a_no_start_done: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        starting |-> !vector_done) else $fatal(1, "FSM_B2 no_start_done");
    a_enter_feed: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        (starting && start_sent) |=> ($past(phase) == VS ? phase == VF : phase == HF))
        else $fatal(1, "FSM_B2 enter_feed");
    a_commit_last: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        accept_last |=> commit_last) else $fatal(1, "FSM_B2 commit_last");
    a_done_after_commit: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        commit_last |=> vector_done && feeding) else $fatal(1, "FSM_B2 done_after_commit");
    a_one_group_start: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        one_group_start |=> (starting && commit_last && !vector_done) ##1
                           (feeding && vector_done) ##1 draining)
        else $fatal(1, "FSM_B2 one_group_start");
    a_enter_drain: assert property (@(posedge clk) disable iff (rst_n !== 1'b1)
        (feeding && vector_done) |=> ($past(phase) == VF ? phase == VD : phase == HD))
        else $fatal(1, "FSM_B2 enter_drain");

    // The independent checker consumes phase snapshots, checks every observed
    // non-reset adjacency, and reconciles each vector's launch, ingress commit,
    // vector token and kernel completion. It uses procedural state and has no
    // dependency on the SVA verdicts or the simulator's FSM extraction.
    int unsigned hits[15];
    int unsigned same_edge[2], later_final[2], feed_entries[2], drain_entries[2];
    int unsigned completed[3][2]; // 4x4, 64x64, other; LFNST off/on
    int unsigned arcs[9][9], reset_from[9];
    logic prev_valid = 0;
    logic [3:0] prev_phase;
    logic owner_valid = 0, owner_lfnst;
    bit launched = 0, committed = 0, got_token = 0;
    bit last_accepted = 0;
    int unsigned active_edges, reset_edges;

    initial begin
        active_edges = 0;
        reset_edges = 0;
        foreach (hits[i]) hits[i] = 0;
        foreach (same_edge[i]) begin
            same_edge[i] = 0;
            later_final[i] = 0;
            feed_entries[i] = 0;
            drain_entries[i] = 0;
        end
        foreach (completed[i,j]) completed[i][j] = 0;
        foreach (arcs[i,j]) arcs[i][j] = 0;
        foreach (reset_from[i]) reset_from[i] = 0;
    end

    function automatic bit legal_change(input logic [3:0] from, to_state);
        case (from)
            IDLE: return to_state == VS;
            VS: return to_state == VF;
            VF: return to_state == VD;
            VD: return to_state inside {VS,VW};
            VW: return to_state == HS;
            HS: return to_state == HF;
            HF: return to_state == HD;
            HD: return to_state inside {HS,HW};
            HW: return to_state == IDLE;
            default: return 0;
        endcase
    endfunction

    always @(posedge clk) begin : audit
        integer axis, shape;
        if (rst_n === 1'b0) begin
            reset_edges++;
            if (prev_valid) reset_from[prev_phase]++;
            prev_valid = 0;
            owner_valid = 0;
            launched = 0;
            last_accepted = 0;
            committed = 0;
            got_token = 0;
        end else begin
            if ($isunknown({rst_n,phase,running,lfnst_running,kernel_busy,lfnst_busy,
                            admit,lfnst_done,start,start_sent,start_accept,
                            accept_last,commit_last,vector_done,kernel_done,output_done}) ||
                phase > HW || (admit && $isunknown(admit_lfnst)))
                $fatal(1, "FSM_B2 unknown or invalid control");
            active_edges++;
            axis = (phase >= HS) ? 1 : 0;
            if (!prev_valid && phase != IDLE)
                $fatal(1, "FSM_B2 first active sample is not idle");
            if (prev_valid && phase != prev_phase) begin
                if (!legal_change(prev_phase, phase))
                    $fatal(1, "FSM_B2 illegal phase change %0d -> %0d", prev_phase, phase);
                arcs[prev_phase][phase]++;
                if (feeding) feed_entries[axis]++;
                if (draining) drain_entries[axis]++;
            end
            prev_valid = 1;
            prev_phase = phase;
            if (admit) begin
                if (owner_valid) $fatal(1, "FSM_B2 changed TU while active");
                owner_valid = 1;
                owner_lfnst = admit_lfnst;
            end
            if (start_accept) begin
                if (!owner_valid || launched)
                    $fatal(1, "FSM_B2 start without ownership or before previous vector drained");
                launched = 1;
            end
            if (accept_last) begin
                if (!launched || last_accepted)
                    $fatal(1, "FSM_B2 duplicate or unowned last group");
                last_accepted = 1;
                if (start_accept) same_edge[axis]++;
                else later_final[axis]++;
            end
            if (commit_last) begin
                if (!last_accepted || committed)
                    $fatal(1, "FSM_B2 duplicate or unowned last commit");
                committed = 1;
            end
            if (vector_done) begin
                if (!committed || got_token || !feeding)
                    $fatal(1, "FSM_B2 duplicate or premature completion token");
                got_token = 1;
            end
            if (kernel_done) begin
                if (!got_token || !draining)
                    $fatal(1, "FSM_B2 vector drained before input completion");
                launched = 0;
                last_accepted = 0;
                committed = 0;
                got_token = 0;
            end
            if (output_done) begin
                if (!owner_valid || phase != IDLE || launched ||
                    $isunknown({width,height,owner_lfnst}))
                    $fatal(1, "FSM_B2 TU output completed without a drained owner");
                shape = (width == 4 && height == 4) ? 0 :
                        (width == 64 && height == 64) ? 1 : 2;
                completed[shape][owner_lfnst]++;
                owner_valid = 0;
            end

            // Exact assertion antecedents on the enabled sampling edge.
            if (!running) hits[0]++;
            if (running) hits[1]++;
            if (lfnst_running) hits[2]++;
            if (lfnst_busy) hits[3]++;
            if (admit && admit_lfnst) hits[4]++;
            if (admit && !admit_lfnst) hits[5]++;
            if (lfnst_running && lfnst_done) hits[6]++;
            if (start) hits[7]++;
            if (start) hits[8]++;
            if (starting) hits[9]++;
            if (starting && start_sent) hits[10]++;
            if (accept_last) hits[11]++;
            if (commit_last) hits[12]++;
            if (one_group_start) hits[13]++;
            if (feeding && vector_done) hits[14]++;
        end
    end

    final begin
        $display("FSM_B2_SAMPLES active=%0d reset=%0d", active_edges, reset_edges);
        foreach (hits[i]) $display("FSM_B2_HIT index=%0d count=%0d", i, hits[i]);
        foreach (same_edge[i]) $display("FSM_B2_AXIS axis=%0d same_edge=%0d later_last=%0d feed=%0d drain=%0d",
            i, same_edge[i], later_final[i], feed_entries[i], drain_entries[i]);
        foreach (completed[i,j]) $display("FSM_B2_TU shape=%0d lfnst=%0d done=%0d",
            i, j, completed[i][j]);
        foreach (reset_from[i]) $display("FSM_B2_RESET from_phase=%0d count=%0d", i, reset_from[i]);
        foreach (arcs[i,j]) if (arcs[i][j])
            $display("FSM_B2_ARC from_phase=%0d to_phase=%0d count=%0d", i, j, arcs[i][j]);
    end
endmodule
