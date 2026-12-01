// D3 UVM top: clock, interface and the DUT.
//
// The DUT is unified_its_wrapper #(FINAL_SATURATE=1), the same configuration
// its_unified_submission_top selects, chosen here so that protocol_error stays
// observable.  Every pin is driven by the UVM driver; this module only supplies
// the clock and hands the virtual interface to the test.

`timescale 1ns/1ps

module its_uvm_tb;

    import uvm_pkg::*;
    import its_uvm_pkg::*;

    logic clk = 1'b0;
    always #1 clk = ~clk;

    its_if dif (.clk(clk));

    unified_its_wrapper #(
        .FINAL_SATURATE(1)
    ) dut (
        .clk              (dif.clk),
        .rst_n            (dif.rst_n),
        .it_info          (dif.it_info),
        .it_info_vld      (dif.it_info_vld),
        .it_data_in       (dif.it_data_in),
        .it_data_addr     (dif.it_data_addr),
        .it_data_in_vld   (dif.it_data_in_vld),
        .it_data_end      (dif.it_data_end),
        .it_data_in_req   (dif.it_data_in_req),
        .it_data_out_req  (dif.it_data_out_req),
        .it_data_out      (dif.it_data_out),
        .it_data_out_vld  (dif.it_data_out_vld),
        .it_done          (dif.it_done),
        .protocol_error   (dif.protocol_error)
    );

    initial begin
        uvm_config_db #(virtual its_if)::set(null, "*", "vif", dif);
        run_test();
    end

    // Coverage taps.  These read internal state of the wrapper instance that is
    // already declared (no RTL edit) so back-pressure can be attributed to the
    // stage that was actually busy.
    assign dif.dbg_track_tus    = 1'b1;
    assign dif.dbg_desc_push    = dut.desc_push;
    assign dif.dbg_bind_event   = dut.bind_event;
    assign dif.dbg_bind_slot    = dut.bind_slot;
    assign dif.dbg_output_slot  = dut.output_slot;
    assign dif.dbg_input_fire = dut.input_fire;
    assign dif.dbg_fill_slot = dut.fill_slot;
    assign dif.dbg_end_owner_valid = dut.end_owner_valid;
    assign dif.dbg_end_owner_is_slot = dut.end_owner_is_slot;
    assign dif.dbg_end_owner_slot = dut.end_owner_slot;
    assign dif.dbg_end_owner_qidx = dut.end_owner_qidx;
    assign dif.dbg_desc_rd_ptr = dut.desc_rd_ptr;
    assign dif.dbg_kernel_clip_valid = dut.u_unified_p4_kernel.shifted_valid_q;
    assign dif.dbg_kernel_is_h = dut.kernel_stage_q;
    assign dif.dbg_lfnst_clip_valid = dut.u_bounded_lfnst_engine.red5_valid_q;
    assign dif.dbg_lfnst_start = dut.lfnst_start_q;
    assign dif.dbg_lfnst_busy_actual = dut.lfnst_busy;
    assign dif.dbg_lfnst_parameters = {dut.lfnst_ntrs48_q, dut.lfnst_nonzero8_q, dut.lfnst_set_q, dut.lfnst_idx_q};
    assign dif.dbg_compute_slot = dut.compute_slot_q;
    its_kernel_phase_checks batch2_fsm (
        .clk(clk), .rst_n(dif.rst_n), .phase(dut.kernel_phase_q),
        .running(dut.kernel_run_q), .lfnst_running(dut.lfnst_run_q),
        .kernel_busy(dut.kernel_busy), .lfnst_busy(dut.lfnst_busy),
        .admit(dut.compute_valid),
        .admit_lfnst(dut.slot_lfnst[dut.compute_slot] != 2'd0),
        .lfnst_done(dut.lfnst_done), .width(dut.kernel_w_q), .height(dut.kernel_h_q),
        .start(dut.kernel_start), .start_sent(dut.kernel_start_sent_q),
        .start_accept(dut.u_unified_p4_kernel.start_accept),
        .accept_last(dut.u_unified_p4_kernel.accept_last_c),
        .commit_last(dut.u_unified_p4_kernel.ready_enqueue_c),
        .vector_done(dut.kernel_input_vector_done), .kernel_done(dut.kernel_done),
        .output_done(dif.it_done)
    );
    for (genvar lane = 0; lane < 4; lane++) begin : v2_clip_taps
        assign dif.dbg_kernel_clip_wide[lane] = dut.u_unified_p4_kernel.shifted_wide_q[lane];
        assign dif.dbg_lfnst_clip_sum[lane] = dut.u_bounded_lfnst_engine.sum_c[lane];
    end
    assign dif.dbg_desc_count = dut.desc_count;
    assign dif.dbg_scrub_complete = dut.scrub_active &&
                                    (dut.scrub_index == dut.INPUT_VALID_WORDS - 1);
    assign dif.dbg_scrub_slot = dut.scrub_slot;
    assign dif.dbg_kernel_run = dut.kernel_run_q;
    assign dif.dbg_lfnst_run = dut.lfnst_run_q;
    assign dif.dbg_last_v_commit = dut.vwrite_cmd_commit && dut.vwrite_cmd_last_q;
    assign dif.dbg_fill_end_pending = dut.fill_end_pending_q;
    assign dif.dbg_slot_state[0] = dut.slot_state[0];
    assign dif.dbg_slot_state[1] = dut.slot_state[1];
    assign dif.dbg_scrub_active  = dut.scrub_active;
    assign dif.dbg_fill_active   = dut.fill_active;
    assign dif.dbg_lfnst_busy    = dut.lfnst_busy;
    assign dif.dbg_kernel_busy   = dut.kernel_busy;
    assign dif.dbg_output_active = dut.output_active;
    // The parameter, not a copy of its value: if a run ever elaborates the
    // wrapper with FINAL_SATURATE=0 the clip coverage switches itself off.
    assign dif.dbg_final_saturate = dut.FINAL_SATURATE;
    assign dif.dbg_out_fire      = dut.output_fire;
    assign dif.dbg_out_index     = dut.output_index;
    assign dif.dbg_h_fire        = dut.horizontal_result_fire;
    assign dif.dbg_h_lane0       = dut.kernel_out_data[15:0];
    assign dif.dbg_h_lane1       = dut.kernel_out_data[31:16];
    assign dif.dbg_h_lane2       = dut.kernel_out_data[47:32];
    assign dif.dbg_h_lane3       = dut.kernel_out_data[63:48];

    // Grant-profile audit.  One CSV row per rising clock edge, recording what the
    // DUT actually saw on that edge rather than what the driver believes it
    // drove.  The driver updates req with a non-blocking assignment on the
    // falling edge, so a reader on the falling edge would see the previous
    // value; the rising edge is the edge the DUT samples.
    //   off unless +GRANT_AUDIT=<path> is passed, so normal runs are unaffected
    int    audit_fd = 0;
    string audit_path;
    initial begin
        if ($value$plusargs("GRANT_AUDIT=%s", audit_path))
            audit_fd = $fopen(audit_path, "w");
    end

    always @(posedge clk) begin
        if (audit_fd != 0)
            $fdisplay(audit_fd, "%0t,%0d,%0d", $time, dif.rst_n,
                      dif.it_data_out_req);
    end

    final begin
        if (audit_fd != 0) $fclose(audit_fd);
    end

    // Horizontal-result audit.  Two kinds of row, both sampled through the
    // interface's #1step clocking block:
    //   H,time,fire,pre0..pre3,post0..post3
    //       pre*  are the lanes as sampled for the cycle the fire belongs to;
    //       post* are the same four signals read one picosecond later, i.e. after
    //             the edge has been processed.  They exist to show that the two
    //             differ in exactly the one-cycle way, which is the difference
    //             between "this H result's data" and "the next one's".
    //   O,time,w0..w3
    //       the four 10-bit lanes of a completed external output handshake.
    // The judge pairs the k-th fire with the k-th handshake and checks that the
    // clipped lanes of the former are the lanes of the latter.
    int    h_fd = 0;
    string h_path;
    initial begin
        if ($value$plusargs("H_AUDIT=%s", h_path))
            h_fd = $fopen(h_path, "w");
    end

    always @(dif.cb_h) begin : h_audit
        if (h_fd != 0) begin
            automatic logic signed [15:0] p0, p1, p2, p3;
            automatic logic signed [15:0] q0, q1, q2, q3;
            automatic logic [39:0]        word;
            automatic logic               vld, req, act, fire, ofire;
            automatic logic [11:0]        oidx;
            time                t;
            t  = $time;
            // Capture every clocking-block sample before anything can delay this
            // block.  A clocking block input read after a delay follows the live
            // signal in ModelSim, so a condition evaluated after the #1ps below
            // would describe the next cycle - which is exactly the off-by-one
            // this audit exists to rule out.
            p0 = dif.cb_h.dbg_h_lane0;
            p1 = dif.cb_h.dbg_h_lane1;
            p2 = dif.cb_h.dbg_h_lane2;
            p3 = dif.cb_h.dbg_h_lane3;
            word = dif.cb_h.it_data_out;
            fire = dif.cb_h.dbg_h_fire;
            vld  = dif.cb_h.it_data_out_vld;
            req  = dif.cb_h.it_data_out_req;
            act  = dif.cb_h.dbg_output_active;
            ofire = dif.cb_h.dbg_out_fire;
            oidx  = dif.cb_h.dbg_out_index;
            $fdisplay(h_fd, "H,%0t,%b,%0d,%0d,%0d,%0d,%b,%b,%b,%b,%0d",
                      t, fire, p0, p1, p2, p3, vld, req, act, ofire, oidx);
            // Emit the handshake record before the delay below.  A @(posedge)
            // block that delays can be suspended by $finish on the last edge,
            // and the last beat of a TU is exactly the one that matters for
            // the +511 / -512 bins, so it must not depend on surviving the delay.
            if (ofire === 1'b1)
                $fdisplay(h_fd, "O,%0t,%0d,%0d,%0d,%0d,%0d", t, oidx,
                          $signed(word[9:0]), $signed(word[19:10]),
                          $signed(word[29:20]), $signed(word[39:30]));
            #1ps;
            q0 = dif.dbg_h_lane0;
            q1 = dif.dbg_h_lane1;
            q2 = dif.dbg_h_lane2;
            q3 = dif.dbg_h_lane3;
            $fdisplay(h_fd, "HP,%0t,%0d,%0d,%0d,%0d", t, q0, q1, q2, q3);
        end
    end

    // A parallel reader that uses no clocking block and no delay: this is what a
    // plain @(posedge clk) consumer (the UVM monitor) sees at the same edge.  It
    // carries the production path's read of both the output handshake and the
    // four pre-clip lanes, so those can be aligned with the clocking-block
    // samples by time rather than by count.
    always @(posedge clk) begin : r_audit
        if (h_fd != 0)
            $fdisplay(h_fd, "R,%0t,%b,%b,%0d,%0d,%0d,%0d,%b,%b,%0d,%0d,%0d,%0d",
                      $time, dif.it_data_out_vld, dif.it_data_out_req,
                      $signed(dif.it_data_out[9:0]),
                      $signed(dif.it_data_out[19:10]),
                      $signed(dif.it_data_out[29:20]),
                      $signed(dif.it_data_out[39:30]), dif.it_done,
                      dif.dbg_h_fire,
                      $signed(dif.dbg_h_lane0), $signed(dif.dbg_h_lane1),
                      $signed(dif.dbg_h_lane2), $signed(dif.dbg_h_lane3));
    end

    final begin
        if (h_fd != 0) $fclose(h_fd);
    end

endmodule
