// D3 UVM interface for the VVC ITS inverse-transform DUT.
//
// The DUT is unified_its_wrapper with FINAL_SATURATE=1, which is what
// its_unified_submission_top instantiates; using the wrapper directly keeps
// protocol_error observable (the competition-facing top hides it).
//
// Signals are driven on the falling edge and sampled on the rising edge, the
// same discipline the existing directed testbenches use.

`ifndef ITS_IF_SV
`define ITS_IF_SV

interface its_if (input logic clk);
    logic        rst_n          = 1'b0;
    logic [21:0] it_info        = '0;
    logic        it_info_vld    = 1'b0;
    logic signed [15:0] it_data_in  = '0;
    logic [11:0] it_data_addr   = '0;
    logic        it_data_in_vld = 1'b0;
    logic        it_data_end    = 1'b0;
    logic        it_data_in_req;
    // The pin starts in guard, not at 0.  its_grant_driver only takes the pin on
    // its first falling edge, so a 0 here leaves the first rising edge of reset
    // with req low, which contradicts "the guard owns req while reset is
    // asserted" - the first edge of a run would be the one cycle where the rule
    // does not hold.
    logic        it_data_out_req = 1'b1;
    logic [39:0] it_data_out;
    logic        it_data_out_vld;
    logic        it_done;
    logic        protocol_error;

    // Debug taps used by functional coverage.  These are connected in the TB
    // top module from ports/instances the wrapper already exposes; no RTL is
    // modified for coverage.
    // TU ownership events, sampled before the edge updates queue/slot state.
    bit          dbg_track_tus;
    bit          b3_release_output = 0;
    int unsigned b3_checked_replacements = 0;
    bit b3_c13_second_bound = 0;
    bit b3_c13_new_open = 0;
    bit b3_reset_applied = 0;
    bit b3_reset_verified = 0;
    bit final_slot1_bound = 0;
    logic        dbg_desc_push;
    logic        dbg_bind_event;
    logic        dbg_bind_slot;
    logic        dbg_output_slot;
    logic  dbg_input_fire;
    logic  dbg_fill_slot;
    logic  dbg_end_owner_valid;
    logic  dbg_end_owner_is_slot;
    logic  dbg_end_owner_slot;
    logic  dbg_end_owner_qidx;
    logic  dbg_desc_rd_ptr;
    logic  dbg_kernel_clip_valid;
    logic  dbg_kernel_is_h;
    logic  dbg_lfnst_clip_valid;
    logic  dbg_lfnst_start;
    logic  dbg_lfnst_busy_actual;
    logic [5:0] dbg_lfnst_parameters;
    logic  dbg_compute_slot;
    logic signed [39:0] dbg_kernel_clip_wide[4];
    logic signed [39:0] dbg_lfnst_clip_sum[4];
    logic [1:0] dbg_desc_count;
    logic  dbg_scrub_complete;
    logic  dbg_scrub_slot;
    logic  dbg_kernel_run;
    logic  dbg_lfnst_run;
    logic  dbg_last_v_commit;
    logic  dbg_fill_end_pending;
    logic [2:0]  dbg_slot_state[2];
    logic        dbg_scrub_active;
    logic        dbg_fill_active;
    logic        dbg_lfnst_busy;
    logic        dbg_kernel_busy;
    logic        dbg_output_active;

    // Grant-driver taps.  A directed case has to place a reset on a specific
    // profile cycle; waiting a fixed number of cycles would re-encode the
    // schedule, so the stimulus reads where the driver actually is.
    int          dbg_grant_cyc;
    bit          dbg_grant_run;
    int          dbg_grant_deep;

    // Horizontal-result taps for the output-rail coverage.  kernel_out_data holds
    // the four pre-clip signed 16-bit lanes the wrapper is about to write into
    // the four banks; horizontal_result_fire is the combinational condition that
    // makes those four values one H result.  Both come out of the same
    // combinational cone, so they describe the same cycle - but only if they are
    // sampled at the same instant.
    logic               dbg_out_fire;   // the DUT's own output_fire
    logic [11:0]        dbg_out_index;  // the DUT's own output_index
    logic               dbg_h_fire;
    logic signed [15:0] dbg_h_lane0;
    logic signed [15:0] dbg_h_lane1;
    logic signed [15:0] dbg_h_lane2;
    logic signed [15:0] dbg_h_lane3;
    // The wrapper's FINAL_SATURATE parameter, carried on the interface so the
    // clip coverage is gated on the value the DUT was actually elaborated with
    // rather than on a number copied into the testbench.
    logic               dbg_final_saturate;

    // Every coverage sample in this interface goes through here, with an explicit
    // #1step input skew.
    //
    // Measured on this testbench (single_tu, B2 step 1): a clocking-block read
    // gives the values the DUT acted on at the edge *only* when the reading
    // process is triggered by the clocking event itself (`always @(cb_h)`).  A
    // process triggered by `@(posedge clk)` reads the sample from the previous
    // clocking event, i.e. one whole cycle earlier - verified by comparing the
    // req sequence against the pin model.  Triggered correctly, the clocking
    // sample and a plain Active-region read agree value for value, and the
    // record in b2_h_single_tu.csv shows 0 disagreements over the shared edges.
    // The lanes and the fire are sampled together for exactly that reason: one
    // of them a cycle late would silently pair this cycle's fire with the next
    // cycle's data.
    clocking cb_h @(posedge clk);
        default input #1step;
        input dbg_h_fire;
        input dbg_h_lane0;
        input dbg_h_lane1;
        input dbg_h_lane2;
        input dbg_h_lane3;
        input it_data_out;
        input it_data_out_vld;
        input it_data_out_req;
        input dbg_output_active;
        input dbg_out_fire;
        input dbg_out_index;
    endclocking

    task automatic drive_idle();
        rst_n          = 1'b0;
        it_info        = '0;
        it_info_vld    = 1'b0;
        it_data_in     = '0;
        it_data_addr   = '0;
        it_data_in_vld = 1'b0;
        it_data_end    = 1'b0;
        // it_data_out_req is deliberately not touched here: its_grant_driver
        // owns that pin, and two procedural writers would race.
    endtask
endinterface

`endif