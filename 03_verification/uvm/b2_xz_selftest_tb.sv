// B2 reverse self-test for the numeric coverage paths.
//
// No DUT.  This test drives the *real* components - its_out_coverage with its
// two covergroups, plus its_monitor - with exactly the values a real run must
// never be able to hide behind:
//
//   classic      lanes +511 / -511 / +510 / -512: the boundary neighbours.
//                Expected neg=1 mid=2 pos=1, nothing excluded, no clip event.
//   rail_x       one word with lanes +511 / -512 / X / Z.  A two-state bug
//                counts the unknown lanes as in-range, so the expected result
//                is neg=1 mid=0 pos=1 with 2 lanes excluded.
//   clip_x       one H result with lanes X / 600 / Z / -600.  Expected
//                over=1 under=1 with 2 lanes excluded.
//   out_x_case   an output beat carrying X through the monitor.  The beat is
//                still published and the case must go red via ITS_DATA_X.
//   h_x_case     an H result carrying X through the monitor.  The case must go
//                red via ITS_H_DATA_X while the lanes stay out of the bins.
//
// Every scenario prints ITS_B2XZ_COUNTS, which the runner asserts on by exact
// value; the subscriber's own ITS_CG lines also appear, because it is the real
// component doing the reporting.

`timescale 1ps/1ps

`include "uvm_macros.svh"
import uvm_pkg::*;
import its_uvm_pkg::*;

module b2_xz_selftest_tb;

    logic clk = 1'b0;
    always #1 clk = ~clk;

    its_if dif (.clk(clk));

    // The DUT parameter this TB stands in for; the real TB drives it from
    // dut.FINAL_SATURATE.
    assign dif.dbg_final_saturate = 1'b1;

    initial begin
        string scen;
        if (!$value$plusargs("SCEN=%s", scen)) scen = "classic";
        uvm_config_db #(virtual its_if)::set(null, "*", "vif", dif);
        run_test("b2_xz_selftest_test");
    end

endmodule

class b2_xz_selftest_test extends uvm_test;

    virtual its_if vif;
    its_out_coverage cov;
    its_monitor      mon;

    `uvm_component_utils(b2_xz_selftest_test)

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db #(virtual its_if)::get(this, "", "vif", vif))
            `uvm_fatal("B2_XZ", "no vif")
        cov = its_out_coverage::type_id::create("cov", this);
        mon = its_monitor::type_id::create("mon", this);
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        mon.ap.connect(cov.analysis_export);
        mon.ap_h.connect(cov.imp_h);
    endfunction

    // One output beat straight into the real subscriber.
    task feed_word(logic [39:0] word);
        its_out_item item;
        item = its_out_item::type_id::create("beat");
        item.data = word;
        item.done = 1'b0;
        item.cyc  = $time;
        cov.write(item);
    endtask

    // One H result straight into the real subscriber.
    task feed_h(logic signed [15:0] a, b, c, d);
        its_h_item h;
        h = its_h_item::type_id::create("h");
        h.lanes[0] = a;
        h.lanes[1] = b;
        h.lanes[2] = c;
        h.lanes[3] = d;
        cov.write_h(h);
    endtask

    function logic [39:0] pack(input logic signed [9:0] l0, l1, l2, l3);
        return {l3, l2, l1, l0};
    endfunction

    task idle_pins();
        // Drive every pin the interface owns, not just the ones under test:
        // leftover X on an unrelated pin would raise ITS_SIG_X and make it
        // impossible to say the case went red for the reason under test.
        vif.drive_idle();
        vif.it_data_out_req = 1'b1;
        vif.it_data_out_vld = 1'b0;
        vif.it_data_out     = 40'd0;
        vif.it_done         = 1'b0;
        vif.dbg_h_fire      = 1'b0;
        vif.dbg_h_lane0     = 16'd0;
        vif.dbg_h_lane1     = 16'd0;
        vif.dbg_h_lane2     = 16'd0;
        vif.dbg_h_lane3     = 16'd0;
        repeat (4) @(posedge vif.clk);
        vif.rst_n = 1'b1;
        repeat (6) @(posedge vif.clk);   // past the monitor's WARMUP
    endtask

    task run_phase(uvm_phase phase);
        string scen;
        phase.raise_objection(this);
        if (!$value$plusargs("SCEN=%s", scen)) scen = "classic";

        case (scen)
            "classic": begin
                feed_word(pack(10'sd511, -10'sd511, 10'sd510, -10'sd512));
            end
            "rail_x": begin
                feed_word(pack(10'sd511, -10'sd512, 10'bx, 10'bz));
            end
            "clip_x": begin
                feed_h(16'bx, 16'sd600, 16'bz, -16'sd600);
            end
            "out_x_case": begin
                idle_pins();
                // Drive strictly between edges.  Setting a pin in the same time
                // step as a posedge races the monitor, and one beat counted
                // twice would make the expected count meaningless.
                @(negedge vif.clk);
                vif.it_data_out     = {10'd3, 10'bz, 10'd511, 10'bx};
                vif.it_data_out_vld = 1'b1;
                vif.it_data_out_req = 1'b1;
                @(posedge vif.clk);          // the one handshake edge
                @(negedge vif.clk);
                vif.it_data_out_vld = 1'b0;
                repeat (3) @(posedge vif.clk);
            end
            "h_x_case": begin
                idle_pins();
                @(negedge vif.clk);
                vif.dbg_h_lane0 = 16'bx000_0000_0000_0000;
                vif.dbg_h_lane1 = 16'sd600;
                vif.dbg_h_lane2 = 16'bz000_0000_0000_0001;
                vif.dbg_h_lane3 = -16'sd600;
                vif.dbg_h_fire  = 1'b1;
                @(posedge vif.clk);          // the one H result
                @(negedge vif.clk);
                vif.dbg_h_fire = 1'b0;
                repeat (4) @(posedge vif.clk);
            end
            default: `uvm_fatal("B2_XZ", $sformatf("unknown scenario %s", scen))
        endcase

        repeat (2) @(posedge vif.clk);
        `uvm_info("B2_XZ_RAN", $sformatf("ITS_B2XZ_RAN scen=%s", scen), UVM_LOW)
        phase.drop_objection(this);
    endtask

    function void report_phase(uvm_phase phase);
        string scen;
        super.report_phase(phase);
        if (!$value$plusargs("SCEN=%s", scen)) scen = "classic";
        `uvm_info("B2_XZ_COUNTS",
                  $sformatf("ITS_B2XZ_COUNTS scen=%s neg=%0d mid=%0d pos=%0d x_out=%0d over=%0d under=%0d x_h=%0d h_results=%0d",
                            scen, cov.rail_hit[0], cov.rail_hit[1],
                            cov.rail_hit[2], cov.x_lanes_out, cov.clip_hit[0],
                            cov.clip_hit[1], cov.x_lanes_h, cov.n_h_results),
                  UVM_LOW)
    endfunction

endclass