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


    // Queue checkers observe DUT state; the UVM monitor owns the bins.
    int b3_scenario = 0;
    initial begin
        if ($test$plusargs("B3_C13")) b3_scenario = 3;
        else void'($value$plusargs("B3_FULL_BIND=%d", b3_scenario));
    end
    typedef enum {C13_WAIT_STORE, C13_STORE_POST, C13_WAIT_BIND, C13_BIND_POST,
                  C13_WAIT_FIRST_PUSH, C13_WAIT_MARKED_PUSH, C13_PUSH_POST,
                  C13_WAIT_NEW_BIND, C13_NEW_BIND_POST, C13_COMPLETE} c13_stage_e;
    always @(posedge clk) begin : full_queue_checker
        static int accepted = 0, retired = 0;
        static int edge_number = 0;
        static int q_id[2] = '{0,0};
        static int slot_id[2] = '{0,0};
        static logic [21:0] new_tail, old_head, old_second;
        static bit post_pending = 0, popped_index, bound_slot;
        static bit saw_new_tail_input = 0, saw_first_output_stall = 0;
        static c13_stage_e c13 = C13_WAIT_STORE;
        static int c13_cell, c13_head, c13_slot;
        int rd, wr, slot;
        if (b3_scenario inside {1,2,3} && dif.rst_n === 1'b1) begin
            edge_number++;
            rd = int'(dut.desc_rd_ptr);
            wr = int'(dut.desc_wr_ptr);
            slot = int'(dut.bind_slot);
            if (post_pending) begin
                if (dut.desc_count !== 2 ||
                    dut.desc_rd_ptr !== ~popped_index || dut.desc_wr_ptr !== ~popped_index ||
                    dut.desc_mem[1-int'(popped_index)] !== old_second ||
                    dut.desc_mem[popped_index] !== new_tail ||
                    dut.end_seen_desc[1-int'(popped_index)] !== (b3_scenario == 2) ||
                    dut.end_seen_desc[popped_index] !== 1'b0 ||
                    dut.end_seen_slot[bound_slot] !== 1'b1 ||
                    dut.slot_state[bound_slot] !== 3'd4 ||
                    {dut.slot_lfnst[bound_slot], dut.slot_set[bound_slot],
                     dut.slot_ver[bound_slot], dut.slot_hor[bound_slot],
                     dut.slot_height[bound_slot], dut.slot_width[bound_slot]} !== old_head ||
                    q_id[1-int'(popped_index)] != 4 || q_id[popped_index] != 5 || slot_id[bound_slot] != 3)
                    $fatal(1, "ITS_B3_POST: FIFO pointers, descriptor identity or End transfer mismatch");
                dif.b3_checked_replacements++;
                post_pending = 0;
                $display("ITS_B3_REPLACEMENT scenario=%0d POST edge=%0d depth=%0d rd=%0d wr=%0d slot=%0d slot_tu=3 head=4 tail=5 head_end=%0b tail_end=%0b slot_end=%0b",
                         b3_scenario, edge_number, dut.desc_count, dut.desc_rd_ptr, dut.desc_wr_ptr,
                         bound_slot, dut.end_seen_desc[1-int'(popped_index)],
                         dut.end_seen_desc[popped_index], dut.end_seen_slot[bound_slot]);
            end
            if (dut.output_active && !dif.it_data_out_req && slot_id[dut.output_slot] == 1)
                saw_first_output_stall = 1;

            if (b3_scenario == 3) begin
                case (c13)
                    C13_WAIT_STORE: if (dif.it_data_end && accepted == 4) begin
                        if (!saw_first_output_stall || retired != 0 || dut.desc_count !== 2 ||
                            dut.bind_event !== 1'b0 || dut.desc_push !== 1'b0 ||
                            dif.it_data_in_req !== 1'b0 || dut.input_fire !== 1'b0 ||
                            dif.it_data_out_req !== 1'b0 ||
                            q_id[rd] != 3 || q_id[1-rd] != 4 ||
                            dut.end_seen_desc[rd] !== 1'b1 || dut.end_seen_desc[1-rd] !== 1'b0 ||
                            dut.end_owner_valid !== 1'b1 || dut.end_owner_is_slot !== 1'b0 ||
                            dut.end_owner_qidx !== ~dut.desc_rd_ptr ||
                            dut.end_to_queue_store !== 1'b1 || dut.end_to_queue_pop !== 1'b0)
                            $fatal(1, "ITS_C13_STORE: no-Bind second-owner conditions failed");
                        c13_head = rd;
                        c13_cell = 1-rd;
                        old_head = dut.desc_mem[rd];
                        old_second = dut.desc_mem[c13_cell];
                        c13 = C13_STORE_POST;
                        $display("ITS_C13 STORE edge=%0d t=%0t depth=2 bind=0 push=0 store=1 pop=0 seq=4 cell=%0d",
                                 edge_number,$time,c13_cell);
                    end
                    C13_STORE_POST: begin
                        if (dut.desc_count !== 2 || rd != c13_head || wr != c13_head ||
                            dut.desc_mem[rd] !== old_head || dut.desc_mem[c13_cell] !== old_second ||
                            dut.end_seen_desc[rd] !== 1'b1 || dut.end_seen_desc[c13_cell] !== 1'b1)
                            $fatal(1, "ITS_C13_STORED: old second End did not persist in place");
                        c13 = C13_WAIT_BIND;
                        $display("ITS_C13 STORED edge=%0d t=%0t seq=4 cell=%0d end=1",
                                 edge_number,$time,c13_cell);
                    end
                    C13_WAIT_BIND: if (dut.bind_event && q_id[rd] == 4) begin
                        if (rd != c13_cell || dut.desc_count !== 1 || dut.desc_push !== 1'b0 ||
                            dif.it_data_end !== 1'b0 || dut.end_seen_desc[rd] !== 1'b1 ||
                            dut.end_to_queue_pop !== 1'b0)
                            $fatal(1, "ITS_C13_BIND: binding D lost the stored End");
                        c13_slot = slot;
                        c13 = C13_BIND_POST;
                        $display("ITS_C13 BIND edge=%0d t=%0t seq=4 cell=%0d slot=%0d",
                                 edge_number,$time,c13_cell,c13_slot);
                    end
                    C13_BIND_POST: begin
                        if (slot_id[c13_slot] != 4 || dut.desc_count !== 0 ||
                            dut.slot_state[c13_slot] !== 3'd4 ||
                            {dut.slot_lfnst[c13_slot],dut.slot_set[c13_slot],
                             dut.slot_ver[c13_slot],dut.slot_hor[c13_slot],
                             dut.slot_height[c13_slot],dut.slot_width[c13_slot]} !== old_second ||
                            dut.end_seen_slot[c13_slot] !== 1'b1)
                            $fatal(1, "ITS_C13_BOUND: D did not inherit its End");
                        dif.b3_c13_second_bound = 1;
                        c13 = C13_WAIT_FIRST_PUSH;
                        $display("ITS_C13 BOUND edge=%0d t=%0t seq=4 slot=%0d slot_end=1",
                                 edge_number,$time,c13_slot);
                    end
                    C13_WAIT_FIRST_PUSH: if (dut.desc_push) begin
                        if (accepted != 4 || wr != c13_head || dut.desc_count !== 0)
                            $fatal(1, "ITS_C13_FIRST_NEW: unexpected FIFO pointer");
                        c13 = C13_WAIT_MARKED_PUSH;
                    end
                    C13_WAIT_MARKED_PUSH: if (dut.desc_push) begin
                        if (accepted != 5 || wr != c13_cell || dut.end_seen_desc[wr] !== 1'b1 ||
                            dif.it_data_end !== 1'b0)
                            $fatal(1, "ITS_C13_REUSE: new TU missed D's marked cell");
                        new_tail = dif.it_info;
                        c13 = C13_PUSH_POST;
                        $display("ITS_C13 REUSE edge=%0d t=%0t seq=6 cell=%0d old_end=1",
                                 edge_number,$time,wr);
                    end
                    C13_PUSH_POST, C13_WAIT_NEW_BIND: begin
                        if (q_id[c13_cell] != 6 || dut.desc_mem[c13_cell] !== new_tail ||
                            dut.end_seen_desc[c13_cell] !== 1'b0)
                            $fatal(1, "ITS_C13_CLEAR: new descriptor inherited D's End");
                        if (c13 == C13_PUSH_POST)
                            $display("ITS_C13 CLEARED edge=%0d t=%0t seq=6 cell=%0d end=0",
                                     edge_number,$time,c13_cell);
                        c13 = C13_WAIT_NEW_BIND;
                        if (dut.bind_event && q_id[rd] == 6) begin
                            c13_slot = slot;
                            c13 = C13_NEW_BIND_POST;
                            $display("ITS_C13 NEW_BIND edge=%0d t=%0t seq=6 cell=%0d slot=%0d new_end=%0b",
                                     edge_number,$time,rd,slot,dut.end_seen_desc[rd]);
                        end
                    end
                    C13_NEW_BIND_POST: begin
                        if (slot_id[c13_slot] != 6 || dut.slot_state[c13_slot] !== 3'd4 ||
                            dut.end_seen_slot[c13_slot] !== 1'b0)
                            $fatal(1, "ITS_C13_NEW_BOUND: new slot inherited D's End");
                        dif.b3_c13_new_open = 1;
                        c13 = C13_COMPLETE;
                        $display("ITS_C13 NEW_OPEN edge=%0d t=%0t seq=6 slot=%0d slot_end=0",
                                 edge_number,$time,c13_slot);
                    end
                    default: ;
                endcase
            end

            if (b3_scenario inside {1,2} && dut.desc_push && dut.bind_event) begin
                if (!saw_first_output_stall || retired != 1 || accepted != 4 ||
                    dif.b3_checked_replacements != 0 || dut.desc_count !== 2 ||
                    $isunknown({dut.desc_rd_ptr,dut.desc_wr_ptr,dut.bind_slot}) ||
                    rd != wr || q_id[rd] != 3 || q_id[1-rd] != 4 || slot_id[slot] != 0 ||
                    dut.slot_state[slot] !== 3'd0 || slot_id[1-slot] != 2 ||
                    dut.slot_state[1-slot] !== 3'd2 ||
                    dif.it_data_end !== 1'b1 || dut.input_fire !== 1'b0 ||
                    dut.end_seen_desc[rd] !== (b3_scenario == 2) ||
                    dut.end_seen_desc[1-rd] !== 1'b0 ||
                    dut.end_owner_valid !== 1'b1 || dut.end_owner_is_slot !== 1'b0 ||
                    dut.end_owner_qidx !== (b3_scenario == 1 ? dut.desc_rd_ptr : ~dut.desc_rd_ptr))
                    $fatal(1, "ITS_B3_PRE: full queue, exact owners or same-edge End not observed");
                popped_index = dut.desc_rd_ptr;
                bound_slot = dut.bind_slot;
                old_head = dut.desc_mem[rd];
                old_second = dut.desc_mem[1-rd];
                new_tail = dif.it_info;
                if (old_head == old_second || old_head == new_tail || old_second == new_tail)
                    $fatal(1, "ITS_B3_PRE: descriptors do not distinguish transaction identities");
                post_pending = 1;
                $display("ITS_B3_REPLACEMENT scenario=%0d PRE edge=%0d depth=%0d rd=%0d wr=%0d slot=%0d old_head=3 old_second=4 new_tail=5 end_tu=%0d",
                         b3_scenario,edge_number,dut.desc_count,rd,wr,slot,b3_scenario == 1 ? 3 : 4);
            end

            if (dut.bind_event) begin
                if (q_id[rd] == 0 || slot_id[slot] != 0)
                    $fatal(1, "ITS_B3_ID: bind lacks a queued owner or targets a live slot");
                slot_id[slot] = q_id[rd];
                q_id[rd] = 0;
            end
            if (dut.desc_push) begin
                accepted++;
                if (accepted > (b3_scenario == 3 ? 6 : 5) || q_id[wr] != 0)
                    $fatal(1, "ITS_B3_ID: unexpected or overwriting push");
                q_id[wr] = accepted;
            end
            if (dut.input_fire) begin
                if (b3_scenario == 3 && slot_id[dut.fill_slot] == 5) begin
                    if (dif.it_data_addr !== 0 || dif.it_data_in !== 16'sd512 ||
                        dif.it_data_end !== 1'b1)
                        $fatal(1, "ITS_C13_FIRST_NEW: incorrect explicit data/End");
                end else if (slot_id[dut.fill_slot] == (b3_scenario == 3 ? 6 : 5)) begin
                    if (saw_new_tail_input || dif.it_data_addr !== 0 ||
                        dif.it_data_in !== -16'sd512 || dif.it_data_end !== 1'b1)
                        $fatal(1, "ITS_B3_TAIL: explicit new-tail point/End mismatch");
                    if (b3_scenario == 3) begin
                        if (c13 != C13_COMPLETE)
                            $fatal(1, "ITS_C13_FILL: new slot not verified open");
                        $display("ITS_C13 FILL edge=%0d t=%0t seq=6 slot=%0d dc=%0d end=%0b",
                                 edge_number,$time,dut.fill_slot,dif.it_data_in,dif.it_data_end);
                    end
                    saw_new_tail_input = 1;
                end else if (b3_scenario != 1 || slot_id[dut.fill_slot] != 4 ||
                             dif.it_data_addr !== 0 || dif.it_data_in !== 16'sd512 ||
                             dif.it_data_end !== 1'b1)
                    $fatal(1, "ITS_B3_ID: coefficient accepted by wrong TU");
            end
            if (dif.it_done) begin
                retired++;
                if (slot_id[dut.output_slot] != retired ||
                    (retired == (b3_scenario == 3 ? 6 : 5) && !saw_new_tail_input))
                    $fatal(1, "ITS_B3_ID: output order or explicit tail End mismatch");
                $display("ITS_B3_RETIRED scenario=%0d seq=%0d slot=%0d", b3_scenario,retired,dut.output_slot);
                slot_id[dut.output_slot] = 0;
            end
        end
    end


    // Reset-specific checker. Snapshot pre-reset state on the same event that
    // schedules the wrapper's async-reset NBA, then verify settled state.
    int b3_reset_stage = -1;
    bit b3_reset_seen = 0;
    bit b3_last_v_sample = 0;
    int b3_old_beats = 0;
    wire b3_old_tag = dut.gen_input_slots[0].gen_input_banks[0].u_input_cache_bank.valid_mem[0];
    wire [15:0] b3_old_payload =
        dut.gen_input_slots[0].gen_input_banks[0].u_input_cache_bank.data_mem[0];
    initial if (!$test$plusargs("FINAL_SLOT1"))
        void'($value$plusargs("B3_RESET_STAGE=%d", b3_reset_stage));

    always @(negedge dif.rst_n) begin
        if (b3_reset_stage >= 0 && dut.slot_state[0] !== 3'd0) begin
            if (b3_reset_seen || b3_old_tag !== 1'b1 || b3_old_payload !== 16'd512)
                $fatal(1, "ITS_B3_RESET_PRE missing unique stale RAM witness");
            case (b3_reset_stage)
                0: if (dut.fill_active !== 1'b1 || dut.fill_slot !== 0 ||
                       dut.slot_state[0] !== 3'd1 || dut.desc_count !== 1 || b3_old_beats != 0)
                    $fatal(1, "ITS_B3_RESET_PRE fill/queued TU missing");
                2: if (dut.lfnst_run_q !== 1'b1 || dut.lfnst_busy !== 1'b1 ||
                       dut.compute_slot_q !== 0 || b3_old_beats != 0)
                    $fatal(1, "ITS_B3_RESET_PRE LFNST engine not busy");
                5: if (!b3_last_v_sample || dut.vwrite_last_commit_seen_q !== 1'b1 ||
                       dut.kernel_phase_q !== 4'd4 || dut.kernel_stage_q !== 0 ||
                       dut.compute_slot_q !== 0 || b3_old_beats != 0)
                    $fatal(1, "ITS_B3_RESET_PRE last V commit boundary not observed");
                7: if (dut.output_active !== 1'b1 || dut.output_slot !== 0 ||
                       dut.output_index !== 3 || b3_old_beats != 3 ||
                       dif.it_data_out_req !== 0 || dif.it_data_out_vld !== 0 || dif.it_done !== 0 ||
                       dut.slot_state[1] !== 3'd2 || dut.desc_count !== 1 ||
                       dut.end_seen_desc[dut.desc_rd_ptr] !== 1'b1)
                    $fatal(1, "ITS_B3_RESET_PRE stalled final beat or ended queued TU missing");
                default: $fatal(1, "ITS_B3_RESET_PRE unexpected stage");
            endcase
            b3_reset_seen = 1;
            $display("ITS_B3_RESET PRE stage=%0d t=%0t slots=%0d,%0d fifo=%0d end_desc=%0b%0b fill=%0b lfnst_busy=%0b last_v=%0b out_idx=%0d old_beats=%0d old_tag=%0b",
                     b3_reset_stage,$time,dut.slot_state[0],dut.slot_state[1],dut.desc_count,
                     dut.end_seen_desc[1],dut.end_seen_desc[0],dut.fill_active,dut.lfnst_busy,
                     b3_last_v_sample,dut.output_index,b3_old_beats,b3_old_tag);
        end
    end

    always @(posedge clk) begin : reset_recovery_checker
        static int reset_edges = 0, scrub_edges = 0, recovery_beats = 0, recovery_descs = 0;
        static bit recovery_ended = 0;
        logic [7:0] fill_targets, data_writes, valid_writes, result_writes;
        logic [3:0] v_writes;
        if (b3_reset_stage >= 0) begin
            if (!b3_reset_seen) begin
                b3_last_v_sample = dut.vwrite_cmd_commit && dut.vwrite_cmd_last_q;
                if (dif.rst_n && dif.it_data_out_vld && dif.it_data_out_req) begin
                    if (b3_reset_stage != 7 || b3_old_beats >= 3 || dif.it_done !== 0 ||
                        dif.it_data_out !== {4{10'sd16}})
                        $fatal(1, "ITS_B3_RESET_PRE incorrect pre-reset beat");
                    b3_old_beats++;
                end
            end else if (dif.rst_n === 0 || (reset_edges != 0 && recovery_descs == 0)) begin
                // Check until the recovery descriptor is actually accepted.
                if ({dut.slot_state[0],dut.slot_state[1],dut.desc_count,
                     dut.desc_rd_ptr,dut.desc_wr_ptr,dut.end_seen_desc[0],dut.end_seen_desc[1],
                     dut.end_seen_slot[0],dut.end_seen_slot[1],dut.fill_end_pending_q,
                     dut.fill_wr_cmd_valid_q,dut.scrub_active,dut.fill_active,dut.output_active,
                     dut.kernel_run_q,dut.lfnst_run_q,dut.vwrite_cmd_valid_q,dut.result_cmd_valid_q,
                     dif.it_data_out_vld,dif.it_done,
                     dif.protocol_error} !== '0)
                    $fatal(1, "ITS_B3_RESET_CLEAR stale control state or output");
                for (int bank = 0; bank < 4; bank++) begin
                    v_writes[bank] = dut.tmp_wr_en[bank];
                    for (int slot = 0; slot < 2; slot++) begin
                        fill_targets[4*slot+bank] = dut.fill_wr_bank_target_q[slot][bank];
                        data_writes[4*slot+bank] = dut.input_data_wr_en[slot][bank];
                        valid_writes[4*slot+bank] = dut.input_valid_wr_en[slot][bank];
                        result_writes[4*slot+bank] = dut.result_wr_en[slot][bank];
                    end
                end
                if ({fill_targets,data_writes,valid_writes,v_writes,result_writes} !== '0)
                    $fatal(1, "ITS_B3_RESET_WRITE still enabled fill=%h data=%h valid=%h v=%h result=%h",
                           fill_targets,data_writes,valid_writes,v_writes,result_writes);
                if (b3_old_tag !== 1'b1 || b3_old_payload !== 16'd512)
                    $fatal(1, "ITS_B3_RESET_CLEAR stale RAM witness missing before scrub");
                if (dif.rst_n === 0) begin
                    reset_edges++;
                    if (reset_edges == 1)
                        $display("ITS_B3_RESET CLEARED stage=%0d t=%0t slots=0,0 fifo=0 pointers=0,0 ends=0 stale_tag=1 fill_target=%02h input_data_we=%02h input_valid_we=%02h v_we=%01h result_we=%02h",
                                 b3_reset_stage,$time,fill_targets,data_writes,valid_writes,v_writes,result_writes);
                end else if (dut.desc_push === 1'b1) begin
                    if (reset_edges != 4 || dif.it_info !== 22'h000204)
                        $fatal(1, "ITS_B3_RESET_RECOVERY unexpected reset width or descriptor");
                    recovery_descs++;
                    $display("ITS_B3_RESET ACCEPT stage=%0d t=%0t reset_edges=%0d",
                             b3_reset_stage,$time,reset_edges);
                end
            end else begin
                if (dut.desc_push || dut.input_fire)
                    $fatal(1, "ITS_B3_RESET_RECOVERY unexpected input after fresh descriptor");
                if (dut.scrub_active === 1'b1) begin
                    if (dut.scrub_slot !== 0 || int'(dut.scrub_index) != scrub_edges)
                        $fatal(1, "ITS_B3_RESET_SCRUB slot or address sequence mismatch");
                    for (int bank = 0; bank < 4; bank++)
                        if (dut.input_valid_wr_en[0][bank] !== 1'b1 ||
                            int'(dut.input_valid_wr_addr[0][bank]) != scrub_edges ||
                            dut.input_valid_wr_data[0][bank] !== 0 ||
                            dut.input_data_wr_en[0][bank] !== 0)
                            $fatal(1, "ITS_B3_RESET_SCRUB invalid physical valid/data write");
                    scrub_edges++;
                end
                if (scrub_edges > 0 && b3_old_tag !== 0)
                    // First scrub edge writes the old tag in NBA; check from next sample.
                    if (!(dut.scrub_active && scrub_edges == 1))
                        $fatal(1, "ITS_B3_RESET_SCRUB stale tag survived clearing");
                if (dut.fill_active && (scrub_edges != dut.INPUT_VALID_WORDS ||
                                       b3_old_tag !== 0 || b3_old_payload !== 16'd512))
                    $fatal(1, "ITS_B3_RESET_RECOVERY fill exposed before all tags cleared");
                if (dut.input_end_fire) begin
                    if (recovery_ended || dut.fill_slot !== 0 ||
                        scrub_edges != dut.INPUT_VALID_WORDS || b3_old_tag !== 0)
                        $fatal(1, "ITS_B3_RESET_RECOVERY wrong recovery End");
                    recovery_ended = 1;
                    $display("ITS_B3_RESET SCRUB stage=%0d t=%0t slot=%0d addresses=%0d banks=4 tag=%0b payload=%0d",
                             b3_reset_stage,$time,dut.fill_slot,scrub_edges,b3_old_tag,b3_old_payload);
                end
                if ((dif.it_data_out_vld || dif.it_done) && !recovery_ended)
                    $fatal(1, "ITS_B3_RESET_RECOVERY output before new TU End");
                if (dif.it_done && !(dif.it_data_out_vld && dif.it_data_out_req))
                    $fatal(1, "ITS_B3_RESET_RECOVERY done without handshake");
                if (dif.it_data_out_vld && dif.it_data_out_req) begin
                    if (scrub_edges != dut.INPUT_VALID_WORDS || b3_old_tag !== 0 ||
                        b3_old_payload !== 16'd512 || dut.output_slot !== 0 ||
                        dif.it_data_out !== 40'd0 || recovery_beats >= 4 ||
                        dif.it_done !== (recovery_beats == 3))
                        $fatal(1, "ITS_B3_RESET_RECOVERY old data/output leaked");
                    recovery_beats++;
                    if (dif.it_done) begin
                        dif.b3_reset_verified = 1;
                        $display("ITS_B3_RESET RECOVERED stage=%0d t=%0t scrub_edges=%0d tag=0 payload=512 beats=%0d done=1",
                                 b3_reset_stage,$time,scrub_edges,recovery_beats);
                    end
                end
            end
        end
    end


    logic [21:0] final_axis_desc;
    bit final_axis, axis_seen = 0;
    initial final_axis = $value$plusargs("FINAL_AXIS_DESC=%h", final_axis_desc);
    always @(posedge clk) begin : final_axis_checker
        bit h_ok, v_ok;
        if (final_axis && dif.rst_n === 1'b1) begin
            if ({dut.desc_push,dut.bind_event,dut.desc_rd_ptr,dut.desc_wr_ptr,dut.desc_count,
                 dut.slot_state[0],dut.slot_state[1],dif.it_data_in_req,
                 dif.it_data_out_vld,dif.it_done} !== '0)
                $fatal(1, "FINAL_AXIS_STATE");
            if (dif.protocol_error !== axis_seen)
                $fatal(1, "FINAL_AXIS_RESPONSE");
            if (dif.it_info_vld) begin
                h_ok = dut.axis_supported(dif.it_info[15:14],dif.it_info[6:0]);
                v_ok = dut.axis_supported(dif.it_info[17:16],dif.it_info[13:7]);
                if (axis_seen || dif.it_info !== final_axis_desc ||
                    dut.descriptor_shape_ok !== 1 || dut.descriptor_legal !== 0 ||
                    {h_ok,v_ok} !== (dif.it_info[21:20] != 0 ? 2'b11 :
                                      dif.it_info[15:14] != 0 ? 2'b01 : 2'b10))
                    $fatal(1, "FINAL_AXIS_PATH");
                axis_seen = 1;
                $display("FINAL_AXIS t=%0t desc=%h shape=1 h_ok=%0d v_ok=%0d lfnst=%0d push=0",
                         $time,dif.it_info,h_ok,v_ok,dif.it_info[21:20]);
            end
        end
    end

    int final_write_stage = 0, final_write_mut = 0;
    int final_wr_slot, final_wr_bank, final_wr_addr;
    logic [15:0] final_wr_data;
    logic final_write_check;
    wire [15:0] final_mem_data [2][4];
    wire final_mem_tag [2][4];
    wire [3:0] final_s1_tags;
    int final_s1_addr = 0;
    initial begin
        final_write_check = $test$plusargs("FINAL_WRITE_CHECK");
        void'($value$plusargs("FINAL_WRITE_MUT=%d",final_write_mut));
    end
    for (genvar sl=0; sl<2; sl++) begin : final_observe_slots
        for (genvar b=0; b<4; b++) begin : final_observe_banks
            assign final_mem_data[sl][b] =
                dut.gen_input_slots[sl].gen_input_banks[b].u_input_cache_bank.data_mem[final_wr_addr];
            assign final_mem_tag[sl][b] =
                dut.gen_input_slots[sl].gen_input_banks[b].u_input_cache_bank.valid_mem[final_wr_addr];
            if (sl==1) assign final_s1_tags[b] =
                dut.gen_input_slots[sl].gen_input_banks[b].u_input_cache_bank.valid_mem[final_s1_addr];
        end
    end

    always @(posedge clk) begin : final_write_checker
        int row, col, width;
        logic [1:0] enables;
        logic [9:0] data_addr, valid_addr;
        logic [15:0] data_word;
        logic valid_word;
        if (final_write_check && dif.rst_n === 1'b1) begin
            case (final_write_stage)
                0: if (dut.input_fire && dut.input_end_fire) begin
                    if ($isunknown({dut.fill_slot,dif.it_data_addr,dif.it_data_in,
                                    dut.slot_width[dut.fill_slot]}) ||
                        dut.slot_state[dut.fill_slot] !== 3'd1)
                        $fatal(1, "FINAL_WRITE_CAPTURE");
                    final_wr_slot = int'(dut.fill_slot);
                    width = int'(dut.slot_width[final_wr_slot]);
                    row = int'(dif.it_data_addr) / width;
                    col = int'(dif.it_data_addr) % width;
                    final_wr_bank = (row ^ col) & 3;
                    final_wr_addr = row*16 + col/4;
                    final_wr_data = dif.it_data_in;
                    final_write_stage = 1;
                    $display("FINAL_WRITE ACCEPT t=%0t slot=%0d bank=%0d addr=%0d data=%h",
                             $time,final_wr_slot,final_wr_bank,final_wr_addr,final_wr_data);
                end
                1: begin
                    if ({dut.fill_wr_cmd_commit,dut.fill_end_pending_q,dut.bind_event} !== 3'b110 ||
                        dut.fill_end_slot_q !== final_wr_slot[0] ||
                        dut.slot_state[final_wr_slot] !== 3'd1)
                        $fatal(1, "FINAL_WRITE_BARRIER");
                    for (int s=0; s<2; s++) for (int b=0; b<4; b++) begin
                        enables = {dut.input_data_wr_en[s][b],dut.input_valid_wr_en[s][b]};
                        if (s==final_wr_slot && b==final_wr_bank) begin
                            data_addr = dut.input_data_wr_addr[s][b];
                            valid_addr = dut.input_valid_wr_addr[s][b];
                            data_word = dut.input_data_wr_data[s][b];
                            valid_word = dut.input_valid_wr_data[s][b];
                            // Mutation affects only the checker observation.
                            case (final_write_mut)
                                1: enables[1] = 0;
                                2: valid_addr = valid_addr ^ 10'd1;
                                3: data_word[0] = 1'bx;
                                4: valid_word = 0;
                                default: ;
                            endcase
                            if (enables !== 2'b11) $fatal(1, "FINAL_WRITE_WE");
                            if (data_addr !== final_wr_addr[9:0] || valid_addr !== data_addr)
                                $fatal(1, "FINAL_WRITE_ADDRESS");
                            if (data_word !== final_wr_data) $fatal(1, "FINAL_WRITE_DATA");
                            if (valid_word !== 1) $fatal(1, "FINAL_WRITE_VALID");
                        end else if (enables !== 0) $fatal(1, "FINAL_WRITE_EXTRA_TARGET");
                    end
                    $display("FINAL_WRITE COMMIT t=%0t", $time);
                    final_write_stage = 2;
                end
                2: begin
                    if (final_mem_tag[final_wr_slot][final_wr_bank] !== 1 ||
                        final_mem_data[final_wr_slot][final_wr_bank] !== final_wr_data ||
                        dut.slot_state[final_wr_slot] !== 3'd2 || dut.fill_end_pending_q !== 0)
                        $fatal(1, "FINAL_WRITE_READBACK");
                    $display("FINAL_WRITE RAM_READY t=%0t", $time);
                    final_write_stage = 3;
                end
                default: ;
            endcase
            if (dif.it_done && final_write_stage != 3) $fatal(1,"FINAL_WRITE_NO_WITNESS");
        end
    end

    bit final_s1_case, final_s1_reset = 0;
    wire [15:0] final_s1_payload = dut.gen_input_slots[1].gen_input_banks[0].u_input_cache_bank.data_mem[0];
    wire final_s1_old_tag = dut.gen_input_slots[1].gen_input_banks[0].u_input_cache_bank.valid_mem[0];
    initial final_s1_case = $test$plusargs("FINAL_SLOT1");

    always @(negedge dif.rst_n) if (final_s1_case && dut.output_active === 1) begin
        if (dut.slot_state[1] !== 3'd2 || final_s1_old_tag !== 1 ||
            final_s1_payload !== 16'd512 || dif.it_data_out_req !== 0)
            $fatal(1,"FINAL_SLOT1_PRE");
        final_s1_reset = 1;
        $display("FINAL_SLOT1 PRE t=%0t slot=1 tag=1 payload=512",$time);
    end

    always @(posedge clk) begin : final_slot1_checker
        static int addresses = 0, done_count = 0, beats = 0;
        static bit reread = 0, ended = 0;
        if (final_s1_case && final_s1_reset) begin
            if (dif.rst_n === 0) begin
                if ({dut.slot_state[0],dut.slot_state[1],dut.desc_count,dif.it_data_out_vld,
                     dif.it_done} !== '0 || final_s1_old_tag !== 1 || final_s1_payload !== 16'd512)
                    $fatal(1,"FINAL_SLOT1_RESET");
            end else begin
                if (dut.bind_event && dut.bind_slot === 1) begin
                    if (dif.final_slot1_bound || dut.slot_state[0] === 0 ||
                        dut.desc_mem[dut.desc_rd_ptr] !== 22'h000404)
                        $fatal(1,"FINAL_SLOT1_BIND");
                    dif.final_slot1_bound = 1;
                    $display("FINAL_SLOT1 BIND t=%0t slot=1",$time);
                end
                // Compare the RAM's stored tag bits after the prior clock writes them.
                if (reread && ((final_s1_tags ^ ($test$plusargs("FINAL_SLOT1_MUT")
                                                 ? 4'b0001 : 4'b0000)) !== 4'b0))
                    $fatal(1,"FINAL_SLOT1_TAG");
                reread = 0;
                if (dut.scrub_active && dut.scrub_slot === 1) begin
                    if (!dif.final_slot1_bound || dut.scrub_index !== addresses[11:0])
                        $fatal(1,"FINAL_SLOT1_SCRUB");
                    for (int b=0;b<4;b++)
                        if ({dut.input_valid_wr_en[1][b],dut.input_valid_wr_data[1][b],
                             dut.input_data_wr_en[1][b]} !== 3'b100 ||
                             dut.input_valid_wr_addr[1][b] !== addresses[9:0])
                            $fatal(1,"FINAL_SLOT1_WE");
                    final_s1_addr = addresses;
                    addresses++;
                    reread = 1;
                end
                if (dut.input_end_fire && dut.fill_slot === 1) begin
                    if (ended || addresses != 1024 || final_s1_payload !== 16'd512 ||
                        final_s1_old_tag !== 0 || dut.input_fire !== 0)
                        $fatal(1,"FINAL_SLOT1_END");
                    ended = 1;
                    $display("FINAL_SLOT1 SCRUB t=%0t slot=1 addresses=1024 banks=4 payload=512 tag=0",$time);
                end
                if (dif.it_data_out_vld && dif.it_data_out_req) begin
                    beats++;
                    if (done_count > 1 || dut.output_slot !== done_count[0] ||
                        dif.it_data_out !== 40'd0 ||
                        dif.it_done !== (beats == (done_count == 0 ? 4 : 8)) ||
                        (done_count == 1 && !ended))
                        $fatal(1,"FINAL_SLOT1_OUTPUT");
                    if (dif.it_done) begin
                        done_count++;
                        beats = 0;
                        if (done_count == 2) begin
                            dif.b3_reset_verified = 1;
                            $display("FINAL_SLOT1 DONE t=%0t slot=1 beats=8",$time);
                        end
                    end
                end
            end
        end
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
