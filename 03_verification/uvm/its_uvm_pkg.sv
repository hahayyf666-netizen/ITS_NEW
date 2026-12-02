// D3 minimal UVM protocol layer for the VVC ITS inverse-transform DUT.
//
// Scope is deliberately narrow (plan block D3-63): agent + driver + monitor +
// scoreboard with an independent golden source, plus three sequences.  The
// numerics are NOT recomputed here: expected beats come from the project's own
// vector file produced by generate_gate_c_hdl_vectors.py from the VTM10 oracle,
// so the UVM layer adds protocol checking, not a second numeric model.

`ifndef ITS_UVM_PKG_SV
`define ITS_UVM_PKG_SV

package its_uvm_pkg;

    import uvm_pkg::*;
    `include "uvm_macros.svh"

    localparam int MAX_INPUTS = 4096;
    localparam int MAX_BEATS  = 1024;

    // A scoreboard with three analysis exports needs one declared implementation
    // type per suffix; these macros synthesise uvm_analysis_imp_<suffix>.
    `uvm_analysis_imp_decl(_expected)
    `uvm_analysis_imp_decl(_actual)
    `uvm_analysis_imp_decl(_err)
    // A subscriber can serve two item types only through the decl macro: SV has
    // no function overloading, so a second write() in the same class is an error.
    `uvm_analysis_imp_decl(_h)

    // ------------------------------------------------------------------
    // Transaction: one transform unit (TU) with its independent golden beats
    // ------------------------------------------------------------------
    typedef enum {B3_NORMAL, B3_QUEUE, B3_QUEUE_ENDED, B3_REPLACE, B3_FILL,
                  B3_STORE_SECOND, B3_REUSE_SECOND} b3_queue_op_e;

    class its_tu_item extends uvm_sequence_item;
        b3_queue_op_e b3_op = B3_NORMAL;
        logic [21:0] case_desc   = '0;
        int unsigned input_count = 0;
        int          input_addr  [MAX_INPUTS];
        int          input_value [MAX_INPUTS];
        int unsigned beat_count  = 0;
        logic [39:0] expected    [MAX_BEATS];
        string       tag         = "tu";
        bit          illegal_desc = 1'b0;

        // Stimulus controls for the negative and reset tests.  They live on the
        // item so a sequence can express "drive this, then do something odd"
        // without the driver knowing any test name.
        int unsigned coefficient_gap = 0;
        int unsigned gap_cycles    = 0;      // idle clocks before the descriptor
        bit          trigger_reset = 1'b0;   // abort mid-flight with a reset
        bit          stray_end     = 1'b0;   // end marker with no TU outstanding
        bit          skip_end      = 1'b0;   // never close the fill
        bit          short_beats   = 1'b0;   // stop halfway through the inputs
        int unsigned addr_overrun  = 0;      // added to the last beat address
        // Push this many descriptors back to back before driving data.  The
        // scrub window keeps bind_event low for INPUT_VALID_WORDS cycles, so a
        // burst larger than the queue depth drives desc_count to 2 and trips
        // the "descriptor queue full without a bind" guard.
        int unsigned desc_burst    = 1;
        // End marker that belongs to a descriptor already sitting in the queue
        // rather than to the slot being filled.  The DUT parks it in
        // end_seen_desc[] and hands it to the slot at bind time; such a TU
        // retires with zero data, so the golden expectation is all zeros.
        bit          end_only_queued = 1'b0;
        // Retire this TU as zero-data (end inside the scrub window) and check
        // it against an all-zero golden instead of the database vector.
        bit          zero_golden   = 1'b0;
        // 0 = normal; 1 = end marker once the fill window is open; 2 = end
        // marker during the pre-fill scrub window, which makes the DUT retire
        // the TU as zero-data instead of opening a fill.
        int unsigned sparse_mode   = 0;

        `uvm_object_utils(its_tu_item)

        function new(string name = "its_tu_item");
            super.new(name);
        endfunction

        function int unsigned width();
            return case_desc[6:0];
        endfunction

        function int unsigned height();
            return case_desc[13:7];
        endfunction

        virtual function string convert2string();
            return $sformatf("%s w=%0d h=%0d in=%0d beats=%0d%s",
                             tag, width(), height(), input_count, beat_count,
                             illegal_desc ? " ILLEGAL" : "");
        endfunction

        // Without this, uvm_object::copy() silently copies nothing, which makes
        // a derived item look like a zero descriptor.  Sequences copy DB entries
        // so the per-test knobs never leak back into the shared database.
        virtual function void do_copy(uvm_object rhs);
            its_tu_item src;
            if (!$cast(src, rhs)) return;
            super.do_copy(rhs);
            case_desc     = src.case_desc;
            input_count   = src.input_count;
            beat_count    = src.beat_count;
            tag           = src.tag;
            illegal_desc  = src.illegal_desc;
            gap_cycles    = src.gap_cycles;
            coefficient_gap = src.coefficient_gap;
            trigger_reset = src.trigger_reset;
            stray_end     = src.stray_end;
            skip_end      = src.skip_end;
            short_beats   = src.short_beats;
            addr_overrun  = src.addr_overrun;
            desc_burst    = src.desc_burst;
            sparse_mode   = src.sparse_mode;
            end_only_queued = src.end_only_queued;
            zero_golden   = src.zero_golden;
            b3_op         = src.b3_op;
            for (int i = 0; i < src.input_count; i++) begin
                input_addr[i]  = src.input_addr[i];
                input_value[i] = src.input_value[i];
            end
            for (int i = 0; i < src.beat_count; i++)
                expected[i] = src.expected[i];
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Report server: counts messages by (severity, id).
    //
    // UVM 1.1d only offers get_id_count(id) and get_severity_count(severity),
    // so an id-level expectation cannot be paired with its severity through the
    // stock server.  Overriding compose_message supplies that pairing without
    // having to instrument every call site.
    // ------------------------------------------------------------------
    class its_report_server extends uvm_report_server;
        int unsigned err_id[string];   // UVM_ERROR counts per id
        int unsigned fat_id[string];   // UVM_FATAL counts per id
        int unsigned tot_err = 0;
        int unsigned tot_fat = 0;

        function new();
            super.new();
        endfunction

        virtual function string compose_message(uvm_severity severity,
                                                string name,
                                                string id,
                                                string message,
                                                string filename,
                                                int line);
            if (severity == UVM_ERROR) begin
                err_id[id] = err_id.exists(id) ? (err_id[id] + 1) : 1;
                tot_err++;
            end else if (severity == UVM_FATAL) begin
                fat_id[id] = fat_id.exists(id) ? (fat_id[id] + 1) : 1;
                tot_fat++;
            end
            return super.compose_message(severity, name, id, message,
                                         filename, line);
        endfunction
    endclass

    // Package-scope handle: the result writer reads the counters from here.
    its_report_server its_srv = null;

    // ------------------------------------------------------------------
    // Output beat as observed by the monitor
    // ------------------------------------------------------------------
    class its_accepted_desc extends uvm_object;
        logic [21:0] bits;
        int unsigned epoch, sequence_no;
        time cycle_time;
        int unsigned input_count, nonzero_count, support_nnz;
        int unsigned last_address;
        int unsigned expected_index;
        bit zero_value, dc_value, support_boundary, input_gap, idle_since_input;
        bit ended, invalid_input;

        function new(string name = "accepted_desc");
            super.new(name);
        endfunction
    endclass

    class its_out_item extends uvm_object;
        logic [39:0] data = '0;
        // Four-state on purpose: the interface signal is `logic`, and folding an
        // X into 1'b0 here would let a broken beat pass the done check.
        logic        done = 1'b0;
        time         cyc  = 0;
        // Back-pressure observed before this beat: how many consecutive cycles
        // the DUT had a beat pending while the grant was low, and which stages
        // were busy during those cycles (see its_phase_e).
        int unsigned stall_depth = 0;
        bit [1:0] stall_overlap = '0; // bit 0 scrub, bit 1 fill
        its_accepted_desc owner;
        logic [11:0] output_index;

        `uvm_object_utils(its_out_item)

        function new(string name = "its_out_item");
            super.new(name);
        endfunction
    endclass

    // ------------------------------------------------------------------
    // One H result as observed at the wrapper's horizontal drain, before the
    // final 10-bit adapter clamps it.  Four signed 16-bit lanes; horizontal_
    // result_fire is what makes them one result rather than four unrelated
    // values, so the monitor emits this item only on that pulse.
    //
    // This is the only place the pre-clip values exist: the output beat carries
    // the clamped 10-bit words, so a >511 or <-512 lane can never be recovered
    // from the beat stream.
    // ------------------------------------------------------------------
    class its_h_item extends uvm_object;
        // Four-state on purpose.  An int is two-state: an X on the tap became a
        // 0 before the classifier ever saw it, and a 0 then lands in a numeric
        // bin as if the DUT had produced it.  logic keeps the unknown alive
        // until the classifier can reject it.
        logic signed [15:0] lanes[4];

        `uvm_object_utils(its_h_item)

        function new(string name = "its_h_item");
            super.new(name);
        endfunction

        function string convert2string();
            return $sformatf("H result %0d/%0d/%0d/%0d",
                             lanes[0], lanes[1], lanes[2], lanes[3]);
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Output-side back-pressure request.  its_grant_driver owns the
    // it_data_out_req pin; this item only describes the stall profile.
    // ------------------------------------------------------------------
    class its_grant_item extends uvm_sequence_item;
        rand bit          always_grant    = 1'b0;
        rand int unsigned light_mod       = 7;    // light stall period
        rand int unsigned light_off       = 11;
        rand int unsigned deep_period     = 64;   // deep stall period
        rand int unsigned deep_len        = 8;    // deep stall length
        // How long this profile applies, in sampling edges.  Randomised with a
        // legal default: a non-rand field defaulting to 0 against a [100:8000]
        // constraint makes randomize() unsatisfiable, which is silent until
        // someone actually randomises the item.
        rand int unsigned duration_cycles = 600;

        constraint c_light { light_mod   inside {[3:13]};
                             light_off   inside {[3:13]}; }
        constraint c_deep  { deep_period inside {[8:128]};
                             deep_len    inside {[1:16]}; }
        constraint c_dur   { duration_cycles inside {[100:8000]}; }

        `uvm_object_utils(its_grant_item)

        function new(string name = "its_grant_item");
            super.new(name);
        endfunction

        virtual function string convert2string();
            return $sformatf("grant always=%0b light=%0d/%0d deep=%0d/%0d dur=%0d",
                             always_grant, light_mod, light_off,
                             deep_period, deep_len, duration_cycles);
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Virtual sequencer: coordinates the stimulus agent and the back-pressure
    // agent.  The DUT has a single input channel and a single output channel,
    // so a second stimulus agent would only double-drive the same pins; the
    // second agent here is the one that genuinely has its own pin group.
    //
    // Declared before the sequences that reference it: SystemVerilog needs the
    // type to exist before `uvm_declare_p_sequencer expands.
    // ------------------------------------------------------------------
    class its_virtual_sequencer extends uvm_sequencer;
        uvm_sequencer #(its_tu_item)    in_seqr;
        uvm_sequencer #(its_grant_item) grant_seqr;

        `uvm_component_utils(its_virtual_sequencer)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Case database: loads the project vector file once per simulation
    // ------------------------------------------------------------------
    class its_case_db;
        static its_tu_item items[$];
        static bit         loaded = 1'b0;
        static int unsigned load_count = 0;

        static function int unsigned load(string path);
            int          fd;
            int          rc;
            int          n;
            int          i;
            int          j;
            int          ic;
            int          bc;
            logic [21:0] desc;
            its_tu_item  it;

            if (loaded) return load_count;
            fd = $fopen(path, "r");
            if (fd == 0) begin
                `uvm_fatal("ITS_DB", $sformatf("cannot open vector file %s", path))
                return 0;
            end
            rc = $fscanf(fd, "%d", n);
            if (rc != 1) begin
                $fclose(fd);
                `uvm_fatal("ITS_DB", $sformatf("invalid vector header in %s", path))
                return 0;
            end
            for (i = 0; i < n; i++) begin
                rc = $fscanf(fd, "%h %d %d", desc, ic, bc);
                if (rc != 3 || ic > MAX_INPUTS || bc > MAX_BEATS) begin
                    $fclose(fd);
                    `uvm_fatal("ITS_DB", $sformatf("bad case header at case %0d", i))
                    return 0;
                end
                it = its_tu_item::type_id::create($sformatf("case%0d", i));
                it.case_desc   = desc;
                it.input_count = ic;
                it.beat_count  = bc;
                it.tag         = $sformatf("case%0d", i);
                for (j = 0; j < ic; j++) begin
                    rc = $fscanf(fd, "%d %d", it.input_addr[j], it.input_value[j]);
                end
                for (j = 0; j < bc; j++) begin
                    rc = $fscanf(fd, "%h", it.expected[j]);
                end
                items.push_back(it);
            end
            $fclose(fd);
            loaded     = 1'b1;
            load_count = n;
            `uvm_info("ITS_DB", $sformatf("loaded %0d cases from %s", n, path), UVM_LOW)
            return n;
        endfunction

        // First case whose TU is not square; used by the rectangle sequence.
        static function int unsigned first_rect_index();
            foreach (items[i]) begin
                if (items[i].width() != items[i].height()) return i;
            end
            return 0;
        endfunction

        // First case with an empty input list (sparse TU driven only by end).
        static function int unsigned first_empty_index();
            foreach (items[i]) begin
                if (items[i].input_count == 0) return i;
            end
            return 0;
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Sequences
    // ------------------------------------------------------------------
    class its_single_tu_sequence extends uvm_sequence #(its_tu_item);
        int unsigned case_index = 0;

        `uvm_object_utils(its_single_tu_sequence)

        function new(string name = "its_single_tu_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")
            req = its_case_db::items[case_index % its_case_db::items.size()];
            `uvm_info("ITS_SEQ", $sformatf("single TU %s", req.convert2string()), UVM_LOW)
            start_item(req);
            finish_item(req);
        endtask
    endclass

    class its_rect_tu_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_rect_tu_sequence)

        function new(string name = "its_rect_tu_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            int unsigned idx;
            idx = its_case_db::first_rect_index();
            req = its_case_db::items[idx];
            `uvm_info("ITS_SEQ", $sformatf("rectangle TU %s", req.convert2string()), UVM_LOW)
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // Several TUs back to back.  The driver never waits for a TU to finish
    // draining, so a new TU is admitted while the previous one is still
    // producing output: this is the multi-TU overlap the plan asks for.
    class its_multi_tu_sequence extends uvm_sequence #(its_tu_item);
        int unsigned count       = 8;
        int unsigned start_index = 0;
        int unsigned stride      = 7;

        `uvm_object_utils(its_multi_tu_sequence)

        function new(string name = "its_multi_tu_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            int unsigned idx;
            int unsigned n;
            n = its_case_db::items.size();
            if (n == 0) `uvm_fatal("ITS_SEQ", "case database is empty")
            for (int unsigned i = 0; i < count; i++) begin
                idx = (start_index + i * stride) % n;
                req = its_case_db::items[idx];
                `uvm_info("ITS_SEQ", $sformatf("multi TU %0d/%0d %s",
                          i + 1, count, req.convert2string()), UVM_MEDIUM)
                start_item(req);
                finish_item(req);
            end
        endtask
    endclass

    // Every case of the vector set in order.  This is the D4 stimulus: the
    // functional coverage numbers are only meaningful if the whole set runs in
    // one simulation.
    class its_full_sweep_sequence extends uvm_sequence #(its_tu_item);
        int unsigned limit = 0;   // 0 means the whole set
        int unsigned coefficient_gap = 0;

        `uvm_object_utils(its_full_sweep_sequence)

        function new(string name = "its_full_sweep_sequence");
            super.new(name);
        endfunction

        task body();
            int unsigned n = its_case_db::items.size();
            int unsigned m = (limit == 0 || limit > n) ? n : limit;
            if (n == 0) `uvm_fatal("ITS_SEQ", "case database is empty")
            for (int unsigned i = 0; i < m; i++) begin
                its_tu_item req = its_case_db::items[i];
                req.coefficient_gap = coefficient_gap;
                start_item(req);
                finish_item(req);
            end
            `uvm_info("ITS_SEQ", $sformatf("sweep sent %0d TUs of %0d", m, n), UVM_LOW)
        endtask
    endclass

    // ------------------------------------------------------------------
    // Negative stimulus: each one violates exactly one rule the wrapper checks,
    // so the expected reaction is traceable to a specific RTL line.
    // ------------------------------------------------------------------
    // LFNST enabled while a transform type is non-zero: descriptor_legal drops
    // at unified_its_wrapper.sv:775-778, and :2430 raises protocol_error.
    class its_lfnst_xform_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_lfnst_xform_sequence)

        function new(string name = "its_lfnst_xform_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req = its_tu_item::new("lfnst_bad_xform");
            req.case_desc = '0;
            req.case_desc[6:0]   = 7'd4;   // 4 wide
            req.case_desc[13:7]  = 7'd4;   // 4 high
            req.case_desc[15:14] = 2'd1;   // DST-VII, illegal with LFNST
            req.case_desc[17:16] = 2'd0;
            req.case_desc[19:18] = 2'd0;
            req.case_desc[21:20] = 2'd1;   // LFNST set 1
            req.input_count      = 0;
            req.illegal_desc     = 1'b1;
            req.tag              = "neg_lfnst_xform";
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // LFNST mode 3: the encoding only allows 1 or 2, see
    // unified_its_wrapper.sv:780-781.
    class its_lfnst_mode3_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_lfnst_mode3_sequence)

        function new(string name = "its_lfnst_mode3_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req = its_tu_item::new("lfnst_mode3");
            req.case_desc = '0;
            req.case_desc[6:0]   = 7'd8;
            req.case_desc[13:7]  = 7'd8;
            req.case_desc[21:20] = 2'd3;   // not a legal LFNST mode
            req.input_count      = 0;
            req.illegal_desc     = 1'b1;
            req.tag              = "neg_lfnst_mode3";
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // Data beat addressed past the last point of the TU: caught by
    // unified_its_wrapper.sv:2434-2436 while filling.
    class its_addr_overrun_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_addr_overrun_sequence)

        function new(string name = "its_addr_overrun_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            req = its_tu_item::new("addr_overrun");
            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")
            req.copy(its_case_db::items[0]);
            req.tag          = "neg_addr_overrun";
            req.addr_overrun = 16;   // 4x4 has 16 points, so index 15 is last
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // End marker with no TU outstanding: unified_its_wrapper.sv:2438-2439.
    class its_stray_end_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_stray_end_sequence)

        function new(string name = "its_stray_end_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req = its_tu_item::new("stray_end");
            req.stray_end = 1'b1;
            req.tag       = "neg_stray_end";
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // Fill never closed: the TU cannot compute, so no beat may appear and the
    // scoreboard ends the run with one TU still outstanding.
    class its_no_end_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_no_end_sequence)

        function new(string name = "its_no_end_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")
            req = its_tu_item::new("no_end");
            req.copy(its_case_db::items[0]);
            req.tag      = "neg_no_end";
            req.skip_end = 1'b1;
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // Half the inputs, then end: a short TU must not reproduce the golden.
    class its_short_beats_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_short_beats_sequence)

        function new(string name = "its_short_beats_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")
            req = its_tu_item::new("short_beats");
            req.copy(its_case_db::items[0]);
            req.tag         = "neg_short_beats";
            req.short_beats = 1'b1;
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // Two real TUs, then a reset while beats are still streaming, then one more
    // TU that must come out bit-exact.  Proves the DUT restarts cleanly.
    class its_reset_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_reset_sequence)

        function new(string name = "its_reset_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            string target = "output";
            void'($value$plusargs("V2_RESET_PHASE=%s", target));
            if (its_case_db::items.size() < 3)
                `uvm_fatal("ITS_SEQ", "case database too small for reset test")
            for (int unsigned i = 0; i < 2; i++) begin
                req = its_tu_item::new($sformatf("pre_reset_%0d", i));
                req.copy(its_case_db::items[i]);
                req.tag = $sformatf("pre_reset_%0d", i);
                if (i == 1 && target == "dual") begin
                    req.input_count = 0;
                    req.skip_end = 1'b1;
                end
                start_item(req);
                finish_item(req);
            end
            req = its_tu_item::new("reset_marker");
            req.trigger_reset = 1'b1;
            req.tag           = "reset_marker";
            start_item(req);
            finish_item(req);
            req = its_tu_item::new("post_reset");
            req.copy(its_case_db::items[2]);
            req.tag = "post_reset";
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // ------------------------------------------------------------------
    // Constrained random stimulus.
    //
    // The golden beats still come from the vector file, so the randomisation is
    // over which legal cases are drawn, in what order, and with what idle gaps.
    // A shape mask makes the draw cover a random subset of the 25 legal shapes
    // instead of drifting towards whatever the file happens to list first.
    // ------------------------------------------------------------------
    class its_random_sequence extends uvm_sequence #(its_tu_item);
        rand int unsigned n_tu;
        rand bit [24:0]   shape_pick;   // one bit per (w,h) combination
        rand int unsigned max_gap;
        // Set by the test when it wants to randomize up front and know n_tu.
        bit pre_randomized = 1'b0;

        constraint c_count { n_tu inside {[8:20]}; }
        constraint c_gap   { max_gap inside {[0:6]}; }
        constraint c_pop   { $countones(shape_pick) inside {[4:10]}; }

        `uvm_object_utils(its_random_sequence)

        function new(string name = "its_random_sequence");
            super.new(name);
        endfunction

        function int unsigned shape_bit(int unsigned w, int unsigned h);
            int unsigned wi, hi;
            case (w)
                4:       wi = 0;
                8:       wi = 1;
                16:      wi = 2;
                32:      wi = 3;
                default: wi = 4;
            endcase
            case (h)
                4:       hi = 0;
                8:       hi = 1;
                16:      hi = 2;
                32:      hi = 3;
                default: hi = 4;
            endcase
            return wi * 5 + hi;
        endfunction

        task body();
            its_tu_item req;
            int unsigned pool[$];
            int unsigned total;
            int unsigned drawn;
            int unsigned tmp;
            int unsigned sel;

            total = its_case_db::items.size();
            if (total == 0) `uvm_fatal("ITS_SEQ", "case database is empty")
            if (!pre_randomized && !randomize())
                `uvm_fatal("ITS_SEQ", "cannot randomize sequence")

            // Collect the case indices whose shape is in the picked mask.
            foreach (its_case_db::items[i]) begin
                its_tu_item c = its_case_db::items[i];
                if (shape_pick[shape_bit(c.width(), c.height())])
                    pool.push_back(i);
            end
            if (pool.size() == 0)
                for (int unsigned i = 0; i < total; i++) pool.push_back(i);

            `uvm_info("ITS_RAND",
                      $sformatf("n_tu=%0d mask=%05h pool=%0d max_gap=%0d",
                                n_tu, shape_pick, pool.size(), max_gap),
                      UVM_LOW)

            for (int unsigned k = 0; k < n_tu; k++) begin
                // Fisher-Yates style draw without replacement from the pool,
                // falling back to a fresh random pick once it is exhausted.
                if (pool.size() > 0) begin
                    sel = $urandom_range(pool.size() - 1, 0);
                    drawn = pool[sel];
                    tmp = pool[sel];
                    pool[sel] = pool[pool.size() - 1];
                    pool[pool.size() - 1] = tmp;
                    void'(pool.pop_back());
                end else begin
                    drawn = $urandom_range(total - 1, 0);
                end
                req = its_tu_item::new($sformatf("rand_%0d", k));
                req.copy(its_case_db::items[drawn]);
                req.tag        = $sformatf("rand_%0d_case%0d", k, drawn);
                req.gap_cycles = $urandom_range(max_gap, 0);
                start_item(req);
                finish_item(req);
            end
        endtask
    endclass

    // ------------------------------------------------------------------
    // Multi-agent sequences
    // ------------------------------------------------------------------
    // Back-pressure profile sequence: a few disturbing windows, then the driver
    // reverts to its default profile by itself.
    class its_grant_profile_sequence extends uvm_sequence #(its_grant_item);
        `uvm_object_utils(its_grant_profile_sequence)

        // single == 1 replaces the three-window script with one window, used
        // by the tail-stress virtual sequence to hold the grant closed for a
        // long, exactly-known stretch.
        bit          single   = 1'b0;
        int unsigned s_mod    = 7;
        int unsigned s_off    = 11;
        int unsigned s_dper   = 1;
        int unsigned s_dlen   = 600;
        int unsigned s_dur    = 600;

        function new(string name = "its_grant_profile_sequence");
            super.new(name);
        endfunction

        // Transaction audit for B1.  The begin/end timestamps are printed from
        // the sequence side on purpose: "did the sequence get control back
        // before its profile had run" is a question about this task returning,
        // not about the driver's own accounting.
        int unsigned txn_idx = 0;

        task send(bit always_grant, int unsigned lmod, int unsigned loff,
                  int unsigned dper, int unsigned dlen, int unsigned dur);
            its_grant_item g = its_grant_item::type_id::create("g");
            int unsigned idx;
            idx = txn_idx++;
            g.always_grant    = always_grant;
            g.light_mod       = lmod;
            g.light_off       = loff;
            g.deep_period     = dper;
            g.deep_len        = dlen;
            g.duration_cycles = dur;
            `uvm_info("ITS_GRANT_TXN",
                      $sformatf("txn %0d begin t=%0t dur=%0d",
                                idx, $time, dur), UVM_LOW)
            start_item(g);
            finish_item(g);
            `uvm_info("ITS_GRANT_TXN",
                      $sformatf("txn %0d end   t=%0t dur=%0d",
                                idx, $time, dur), UVM_LOW)
        endtask

        task body();
            if (single) begin
                send(1'b0, s_mod, s_off, s_dper, s_dlen, s_dur);
                return;
            end
            // Tight stalls early, then a long grant-open window, then a deep
            // stall pattern.  Each window is long enough to straddle a TU
            // boundary, which is what makes the two agents actually interact.
            send(1'b0, 5, 9,  32,  4, 6000);
            send(1'b1, 7, 11, 64,  8, 3000);
            send(1'b0, 3, 5,  24, 10, 6000);
        endtask
    endclass

    // Directed two-window script for the mid-window reset case.
    //
    // The first window is always_grant so the pin is unambiguous and its end is
    // easy to see; the target window carries a deep stall that the reset will
    // interrupt.  Both are the same length, which is what makes the hand
    // computed table checkable: 100 edges, one guard edge, 24 edges, 4 reset
    // edges, 76 edges.
    class its_grant_reset_sequence extends its_grant_profile_sequence;
        `uvm_object_utils(its_grant_reset_sequence)

        int unsigned seg_a_cycles = 100;
        int unsigned seg_b_cycles = 100;

        function new(string name = "its_grant_reset_sequence");
            super.new(name);
        endfunction

        task body();
            send(1'b1,  7, 11, 64, 8, seg_a_cycles);   // always grant
            send(1'b0, 11, 11, 32, 8, seg_b_cycles);   // target: deep at cyc%32
        endtask
    endclass

    // Directed deep-stall-length script.  One window per deep_len, same
// deep_period, so global cyc decides where the stalls land: with the first edge
// at cyc=4 and one guard edge between windows the windows cover 4-103, 105-204,
// 206-305, 307-406, and the multiples of 64 inside them are 64, 128, 192, 256,
// 320 and 384 - six stalls, two of the windows seeing two.
    //
    // light_mod=10 rather than 12: at cyc=192 a two-cycle stall ends on 193, and
    // 194 % 12 == 2 would put a light stall on the release cycle, making the pin
    // low for three cycles while the driver is still correct.
    class its_grant_deep_len_sequence extends its_grant_profile_sequence;
        `uvm_object_utils(its_grant_deep_len_sequence)

        int unsigned window_cycles = 100;

        function new(string name = "its_grant_deep_len_sequence");
            super.new(name);
        endfunction

        task body();
            send(1'b0, 10, 13, 64,  1, window_cycles);
            send(1'b0, 10, 13, 64,  2, window_cycles);
            send(1'b0, 10, 13, 64, 15, window_cycles);
            send(1'b0, 10, 13, 64, 16, window_cycles);
        endtask
    endclass

    // Directed script for the duration rejection: a legal window, an item whose
// duration_cycles is 0 injected by hand, a deliberate guard stretch, then a
// second legal window with a different pattern.
    //
    // The illegal item's other fields are legal and stall often (light_mod=3,
    // deep_period=8, deep_len=16): if the driver applied it after all, the pin
    // would go low within a few cycles, so "the pin stayed in guard" is
    // evidence rather than a coincidence.
    class its_grant_dur_sequence extends its_grant_profile_sequence;
        `uvm_object_utils(its_grant_dur_sequence)

        // The gap has to be measured on the clock, and a sequence has no clock;
        // the test hands its interface over before starting this.
        virtual its_if vif;
        int unsigned   guard_cycles = 20;

        function new(string name = "its_grant_dur_sequence");
            super.new(name);
        endfunction

        task body();
            send(1'b0, 10, 13, 64, 16, 100);   // legal window, already known
            send(1'b0,  3,  5,  8, 16,   0);   // rejected: duration_cycles = 0
            if (vif != null)
                repeat (guard_cycles) @(negedge vif.clk);
            send(1'b0,  3,  5, 24, 10, 100);   // second legal window
        endtask
    endclass

    // Virtual sequence: runs the stimulus on the input agent while the
    // back-pressure agent changes the output timing underneath it.
    class its_vseq_stress extends uvm_sequence;
        `uvm_declare_p_sequencer(its_virtual_sequencer)

        int unsigned tu_count = 12;
        int unsigned tu_start = 0;

        `uvm_object_utils(its_vseq_stress)

        function new(string name = "its_vseq_stress");
            super.new(name);
        endfunction

        task body();
            its_multi_tu_sequence     stim;
            its_grant_profile_sequence prof;
            `uvm_info("ITS_VSEQ",
                      $sformatf("vseq tu_count=%0d tu_start=%0d",
                                tu_count, tu_start), UVM_LOW)
            fork
                begin
                    stim = its_multi_tu_sequence::type_id::create("stim");
                    stim.count       = tu_count;
                    stim.start_index = tu_start;
                    stim.start(p_sequencer.in_seqr);
                end
                begin
                    prof = its_grant_profile_sequence::type_id::create("prof");
                    prof.start(p_sequencer.grant_seqr);
                end
            join
            `uvm_info("ITS_VSEQ", "vseq done", UVM_LOW)
        endtask
    endclass

    // Raw-capture tail stress: the widest TU in the database driven against a
    // long output-grant blackout.
    //
    // The H read sequencer keeps one group of bank responses in a registered
    // head and has a one-deep tail for the case where the kernel consumer
    // misses a fire while the request pipeline is still producing words.  The
    // tail only fills when the consumer stalls (kernel input not accepted)
    // while at least two groups remain in the row, so this needs both a wide
    // transform (cut_w > 4, i.e. more than one H group per row) and a stall
    // long enough to reach the kernel.  Nothing in the directed flows paired
    // those two, which is why the tail path stayed dark.
    class its_vseq_tail_stress extends uvm_sequence;
        `uvm_declare_p_sequencer(its_virtual_sequencer)

        int unsigned stall_cycles = 600;
        int unsigned pick         = 0;   // index override, 0 = widest

        `uvm_object_utils(its_vseq_tail_stress)

        function new(string name = "its_vseq_tail_stress");
            super.new(name);
        endfunction

        task body();
            its_multi_tu_sequence    stim;
            its_grant_profile_sequence prof;
            int unsigned             best;
            int unsigned             cand;

            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")

            // Widest transform wins: cut_w > 4 is what gives a row more than
            // one H read group, and the tail can only fill when a second group
            // is in flight while the consumer stalls.
            best = pick;
            if (best == 0) begin
                best = 1;
                for (int i = 1; i < its_case_db::items.size(); i++)
                    if (its_case_db::items[i].beat_count >
                        its_case_db::items[best-1].beat_count)
                        best = i + 1;
            end
            cand = best - 1;
            `uvm_info("ITS_VSEQ",
                      $sformatf("tail stress: case%0d inputs=%0d beats=%0d stall=%0d",
                                cand, its_case_db::items[cand].input_count,
                                its_case_db::items[cand].beat_count,
                                stall_cycles), UVM_LOW)

            // The sequence must run on the stimulus sequencer itself; calling
            // start_item/finish_item from the virtual sequence would hand the
            // item to a sequencer that has no driver, and finish_item would
            // wait for an item_done that never comes.
            fork
                begin
                    stim = its_multi_tu_sequence::type_id::create("stim");
                    stim.count       = 1;
                    stim.start_index = cand;
                    stim.start(p_sequencer.in_seqr);
                end
                begin
                    // Held from before the descriptor, so the stall is already
                    // in force when the kernel reaches its first H row.
                    prof = its_grant_profile_sequence::type_id::create("prof");
                    prof.single = 1'b1;
                    prof.s_dper = 1;
                    prof.s_dlen = stall_cycles;
                    prof.s_dur  = stall_cycles;
                    prof.start(p_sequencer.grant_seqr);
                end
            join
        endtask
    endclass

    // Zero-data TU: the descriptor is followed by an end marker inside the scrub
    // window, so the DUT retires the slot as READY without ever opening a fill.
    class its_zero_data_sequence extends uvm_sequence #(its_tu_item);
        // 2 = end inside the scrub window (retire as zero-data),
        // 0 = end once the fill window is open (end-only marker, no beat)
        int unsigned mode = 2;

        `uvm_object_utils(its_zero_data_sequence)

        function new(string name = "its_zero_data_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")
            req = its_tu_item::new("zero_data");
            req.copy(its_case_db::items[0]);
            req.tag         = (mode == 2) ? "zero_data_scrub" : "zero_data_fill";
            req.input_count = 0;
            req.sparse_mode = mode;
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // Descriptor flood: four descriptors pushed while the scrub window still
    // blocks bind_event, so desc_count reaches 2 and the next push trips the
    // "queue full without a bind" guard.  No data follows.
    class its_desc_flood_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_desc_flood_sequence)

        function new(string name = "its_desc_flood_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")
            req = its_tu_item::new("desc_flood");
            req.copy(its_case_db::items[0]);
            req.tag         = "desc_flood";
            req.input_count = 0;
            req.skip_end    = 1'b1;
            req.desc_burst  = 4;
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // A second TU waits in the descriptor queue while the first one is still
    // being processed, and its end marker arrives before the second TU binds.
    //
    // The wrapper has an explicit path for that (end_to_queue_store): the end is
    // parked in end_seen_desc[] and handed to the slot at bind time.  Every
    // other sequence sends an end only while a slot owns it, so that whole path
    // stayed dark even though the RTL is written to accept it.
    class its_queued_end_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_queued_end_sequence)

        int unsigned pick = 0;

        function new(string name = "its_queued_end_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            its_tu_item tail;
            int unsigned cand;

            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")

            cand = pick;
            if (cand >= its_case_db::items.size()) cand = 0;

            // Head: two descriptors pushed back to back, so the second one has
            // to queue up behind the first.  The head gets its own data and end.
            req = its_tu_item::new("queued_end");
            req.copy(its_case_db::items[cand]);
            req.tag        = "queued_end";
            req.desc_burst = 2;
            req.skip_end   = 1'b0;
            start_item(req);
            finish_item(req);

            // The queued TU is still missing its end, so this extra end belongs
            // to it.  It is sent without waiting for it_data_in_req because a
            // queue-owned end never accompanies a data word.
            tail = its_tu_item::new("queued_end_tail");
            tail.copy(its_case_db::items[cand]);
            tail.tag            = "queued_end_tail";
            tail.input_count    = 0;
            tail.desc_burst     = 1;
            tail.skip_end       = 1'b0;
            tail.end_only_queued = 1'b1;
            start_item(tail);
            finish_item(tail);
        endtask
    endclass

    // Illegal descriptor: width 2 is not a legal DCT2 axis length, so the DUT
    // must raise the sticky protocol error and stop admitting input.
    class its_illegal_desc_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_illegal_desc_sequence)

        function new(string name = "its_illegal_desc_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            req = its_tu_item::type_id::create("illegal");
            req.case_desc    = 22'd2 | (22'd4 << 7);
            void'($value$plusargs("FINAL_AXIS_DESC=%h", req.case_desc));
            req.illegal_desc = 1'b1;
            req.input_count  = 0;
            req.beat_count   = 0;
            req.tag          = "illegal_desc";
            start_item(req);
            finish_item(req);
        endtask
    endclass

    // ------------------------------------------------------------------
    // Driver: owns every DUT input pin
    // ------------------------------------------------------------------
    class its_driver extends uvm_driver #(its_tu_item);
        virtual its_if             vif;
        uvm_analysis_port #(its_tu_item) ap_expected;

        `uvm_component_utils(its_driver)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            ap_expected = new("ap_expected", this);
            if (!uvm_config_db #(virtual its_if)::get(this, "", "vif", vif))
                `uvm_fatal("ITS_DRV", "driver has no virtual interface in config db")
        endfunction

        task do_reset();
            vif.drive_idle();
            repeat (4) @(negedge vif.clk);
            vif.rst_n = 1'b1;
            repeat (2) @(negedge vif.clk);
        endtask

        // Reset while the DUT is in the middle of streaming beats.
        //
        // Waiting for dbg_output_active is what makes the reset land inside a
        // TU rather than between TUs: there is a beat pending when rst_n drops.
        function bit reset_target(string target);
            case (target)
                "h": return vif.dbg_kernel_run === 1'b1 && vif.dbg_kernel_is_h === 1'b1;
                "dual": return vif.dbg_slot_state[0] inside {1,2,3,4} &&
                               vif.dbg_slot_state[1] inside {1,2,3,4};
                default: return vif.dbg_output_active === 1'b1;
            endcase
        endfunction

        function bit b3_reset_target(int stage_id);
            case (stage_id)
                0: return vif.dbg_fill_active === 1'b1;
                2: return vif.dbg_lfnst_run === 1'b1 && vif.dbg_lfnst_busy_actual === 1'b1;
                5: return vif.dbg_last_v_commit === 1'b1;
                7: return vif.dbg_output_active === 1'b1 &&
                          vif.dbg_out_index == 3 && vif.it_data_out_req === 1'b0;
                default: return 0;
            endcase
        endfunction

        task do_b3_reset(int stage_id);
            int edges = 0;
            do begin
                @(posedge vif.clk);
                edges++;
                if (edges == 50000)
                    `uvm_fatal("ITS_B3_RESET", "reset target never sampled")
            end while (!b3_reset_target(stage_id));
            // The last V commit, when selected, happens on the sampled edge.
            @(negedge vif.clk);
            vif.rst_n = 0;
            repeat (4) @(negedge vif.clk);
            vif.b3_reset_applied = 1;
            vif.rst_n = 1;
            repeat (4) @(negedge vif.clk);
        endtask

        task do_mid_reset();
            int unsigned guard = 0;
            string target = "output";
            void'($value$plusargs("V2_RESET_PHASE=%s", target));
            while (!reset_target(target) && guard < 50_000) begin
                @(negedge vif.clk);
                guard++;
            end
            if (!reset_target(target))
                `uvm_fatal("ITS_DRV", $sformatf("mid-reset never saw %s", target))
            if (target == "output") repeat (2) @(negedge vif.clk);
            vif.rst_n = 1'b0;
            repeat (4) @(negedge vif.clk);
            vif.drive_idle();
            repeat (2) @(negedge vif.clk);
            vif.rst_n = 1'b1;
            repeat (4) @(negedge vif.clk);
            `uvm_info("ITS_DRV", $sformatf("mid-TU reset completed target=%s", target),
                      UVM_LOW)
        endtask

        // Reset for a directed case that needs an exact width.
        //
        // rst_n is written low on a falling edge and high again after n falling
        // edges, so exactly n rising edges sample rst_n=0.  do_mid_reset() holds
        // it low for six by accident (four, then drive_idle() keeps it low for
        // two more), which is fine where the width does not matter and wrong
        // here.
        task do_reset_exact(int unsigned n);
            @(negedge vif.clk);
            vif.rst_n = 1'b0;
            repeat (n) @(negedge vif.clk);
            vif.rst_n = 1'b1;
            `uvm_info("ITS_DRV",
                      $sformatf("directed reset held for %0d sampling edges", n),
                      UVM_LOW)
        endtask

        task send_info(logic [21:0] value);
            @(negedge vif.clk);
            vif.it_info     = value;
            vif.it_info_vld = 1'b1;
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.it_info_vld = 1'b0;
        endtask

        task send_data(int address, int value, bit last);
            int unsigned guard = 0;
            // A guard here turns "the DUT stopped asking for input" into a
            // reported error instead of a simulation that hangs forever.
            while (!vif.it_data_in_req) begin
                @(negedge vif.clk);
                guard++;
                if (guard > 200_000) begin
                    `uvm_fatal("ITS_DRV",
                               "it_data_in_req never rose; DUT stopped accepting input")
                    return;
                end
            end
            vif.it_data_addr   = address[11:0];
            vif.it_data_in     = value[15:0];
            vif.it_data_in_vld = 1'b1;
            vif.it_data_end    = last;
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.it_data_in_vld = 1'b0;
            vif.it_data_end    = 1'b0;
        endtask

        // Sparse TU: no data beat, only the independent end marker.
        //
        // ignore_req is for the stray-end test: there is no TU in fill, so
        // it_data_in_req never rises and waiting for it would hang forever.
        task send_end_only(bit ignore_req = 1'b0);
            int unsigned guard = 0;
            if (ignore_req) @(negedge vif.clk);
            else begin
                while (!vif.it_data_in_req) begin
                    @(negedge vif.clk);
                    guard++;
                    if (guard > 200_000) begin
                        `uvm_fatal("ITS_DRV",
                                   "it_data_in_req never rose for the end marker")
                        return;
                    end
                end
            end
            vif.it_data_end = 1'b1;
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.it_data_end = 1'b0;
        endtask

        // Output grant lives in its_grant_driver now; this agent no longer owns
        // the it_data_out_req pin.

        // End marker asserted inside the pre-fill scrub window.
        //
        // Every bind raises scrub_active for INPUT_VALID_WORDS cycles before the
        // fill window opens.  An end that lands in that window (scrub_ended in
        // the RTL) tells the DUT this TU carries no data at all, so it retires
        // the slot READY instead of opening a fill.  Nothing in the directed
        // flows ever drove an end there, so the whole scrub_ended branch was
        // dark.
        task send_end_in_scrub();
            int unsigned guard = 0;
            while (!vif.dbg_scrub_active) begin
                @(negedge vif.clk);
                guard++;
                if (guard > 400) begin
                    `uvm_fatal("ITS_DRV",
                               "scrub window never observed; cannot place the end marker")
                    return;
                end
            end
            vif.it_data_end = 1'b1;
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.it_data_end = 1'b0;
        endtask

        // The input driver owns both pins during the atomic replacement.
        task drive_full_queue_item(its_tu_item tu);
            if (tu.b3_op == B3_FILL) begin
                send_data(0, tu.input_value[0], 1'b1);
                return;
            end
            if (tu.b3_op == B3_STORE_SECOND) begin
                send_end_only(1'b1);
                vif.b3_release_output = 1'b1;
                return;
            end
            ap_expected.write(tu);
            if (tu.b3_op == B3_REUSE_SECOND) begin
                int edges = 0;
                while (!vif.b3_c13_second_bound && edges < 10000) begin
                    @(negedge vif.clk);
                    edges++;
                end
                if (!vif.b3_c13_second_bound)
                    `uvm_fatal("ITS_B3_STIM", "C13 old second did not bind")
                send_info(tu.case_desc);
            end else if (tu.b3_op == B3_REPLACE) begin
                int edges;
                @(negedge vif.clk);
                if (vif.dbg_desc_count !== 2 ||
                    vif.dbg_slot_state[0] !== 3'd3 || vif.dbg_slot_state[1] !== 3'd2)
                    `uvm_fatal("ITS_B3_STIM", "expected stalled A, READY B and full queue")
                vif.b3_release_output = 1'b1;
                edges = 0;
                do begin
                    @(negedge vif.clk);
                    edges++;
                    if (edges == 10000)
                        `uvm_fatal("ITS_B3_STIM", "replacement bind window not reached")
                end while (vif.dbg_bind_event !== 1'b1);
                // send_info would add another falling edge and miss the bind.
                vif.it_info = tu.case_desc;
                vif.it_info_vld = 1'b1;
                vif.it_data_end = 1'b1;
                @(negedge vif.clk);
                vif.it_info_vld = 1'b0;
                vif.it_data_end = 1'b0;
            end else begin
                send_info(tu.case_desc);
                if (tu.b3_op == B3_QUEUE_ENDED) send_end_only(1'b1);
            end
        endtask

        task stream_items();
            int unsigned n;
            bit separate_end, scrub_last_end;
            int b3_reset_stage = -1;
            void'($value$plusargs("B3_RESET_STAGE=%d", b3_reset_stage));
            separate_end = $test$plusargs("V2_SEPARATE_END");
            scrub_last_end = $test$plusargs("V2_SCRUB_LAST_END");
            forever begin
                seq_item_port.get_next_item(req);

                if (req.b3_op != B3_NORMAL) begin
                    drive_full_queue_item(req);
                    seq_item_port.item_done();
                end else if (req.trigger_reset) begin
                    // The marker is not a TU.  Reset while the DUT is mid-beat,
                    // then tell the scoreboard to drop whatever it was still
                    // expecting: those beats are never going to arrive.
                    if (b3_reset_stage >= 0) do_b3_reset(b3_reset_stage);
                    else do_mid_reset();
                    ap_expected.write(req);
                    seq_item_port.item_done();
                end else if (req.end_only_queued) begin
                    // The descriptor is already queued; this end belongs to it.
                    // The TU retires with zero data, so the golden is all zero
                    // and the beats are still checked one by one.
                    for (int unsigned i = 0; i < req.beat_count; i++)
                        req.expected[i] = '0;
                    ap_expected.write(req);
                    send_end_only(1'b1);
                    seq_item_port.item_done();
                end else if (req.stray_end) begin
                    send_end_only(1'b1);
                    seq_item_port.item_done();
                end else if (req.illegal_desc) begin
                    // The DUT must reject the descriptor, so no data follows.
                    send_info(req.case_desc);
                    repeat (6) @(negedge vif.clk);
                    seq_item_port.item_done();
                end else begin
                    if (req.zero_golden)
                        for (int unsigned i = 0; i < req.beat_count; i++)
                            req.expected[i] = '0;
                    ap_expected.write(req);
                    repeat (req.gap_cycles) @(negedge vif.clk);
                    send_info(req.case_desc);
                    for (int unsigned b = 1; b < req.desc_burst; b++)
                        send_info(req.case_desc);
                    if (req.input_count == 0) begin
                        if (req.sparse_mode == 2) send_end_in_scrub();
                        else if (scrub_last_end) begin
                            int guard = 0;
                            while (vif.dbg_scrub_complete !== 1'b1 && guard < 4000) begin
                                @(negedge vif.clk);
                                guard++;
                            end
                            if (guard == 4000)
                                `uvm_fatal("ITS_DRV", "scrub last edge was never reached")
                            vif.it_data_end = 1'b1;
                            @(negedge vif.clk);
                            vif.it_data_end = 1'b0;
                        end else if (!req.skip_end) send_end_only();
                    end else begin
                        n = req.short_beats ? (req.input_count / 2)
                                            : req.input_count;
                        if (n == 0) n = 1;
                        for (int unsigned i = 0; i < n; i++) begin
                            int unsigned addr;
                            if (i > 0) repeat (req.coefficient_gap) @(negedge vif.clk);
                            addr = req.input_addr[i];
                            if (i == n - 1) addr = addr + req.addr_overrun;
                            send_data(addr, req.input_value[i],
                                      (i == n - 1) && !req.skip_end && !separate_end);
                        end
                        if (separate_end && !req.skip_end) send_end_only();
                    end
                    seq_item_port.item_done();
                end
            end
        endtask

        task run_phase(uvm_phase phase);
            if (vif == null) `uvm_fatal("ITS_DRV", "driver has no virtual interface")
            do_reset();
            stream_items();
        endtask
    endclass

    // ------------------------------------------------------------------
    // Back-pressure agent: owns it_data_out_req.
    //
    // A finite profile runs for exactly its duration in *sampling edges* - the
    // rising edges the DUT actually sees - and only then is the sequence told
    // the transaction is done.  Between two windows the driver holds the guard
    // state (req = 1) for one full edge, so the boundary is a defined place
    // rather than wherever the sequencer happened to be scheduled.
    //
    // Two things are deliberately separate:
    //   the persistent profile  - what the pin does when no finite window is in
    //                             force, which is the state every case without
    //                             a grant sequence runs in;
    //   the guard               - req held high, entered on expiry and while
    //                             reset is asserted.
    // ------------------------------------------------------------------
    typedef enum { GRANT_DEFAULT, GRANT_GUARD, GRANT_RUN } grant_mode_e;

    class its_grant_driver extends uvm_driver #(its_grant_item);
        virtual its_if vif;

        // Persistent profile.  Unchanged from before: it governs the cycles
        // before any window and any case that never starts one.
        bit          always_grant = 1'b0;
        int unsigned light_mod    = 7;
        int unsigned light_off    = 11;
        int unsigned deep_period  = 64;
        int unsigned deep_len     = 8;

        int unsigned cyc  = 0;
        int unsigned hold = 0;

        // Finite-window state.
        grant_mode_e mode        = GRANT_DEFAULT;
        int unsigned duration    = 0;
        int unsigned executed    = 0;      // sampling edges inside this window
        bit          pending     = 1'b0;   // a window is waiting to start
        bit          window_done = 1'b0;   // release the sequence
        int unsigned guard_left  = 0;      // guard edges before the next window

        // Set while the pin was actually driven by a finite window's pattern, so
        // that a guard edge after reset release is not counted as execution.
        //
        // Reset is not latched into a variable: drive_pins reads rst_n 1 ps after
        // the falling edge (see the note there), which is both deterministic and
        // the value the following rising edge will sample.
        bit          drove_profile = 1'b0;

        `uvm_component_utils(its_grant_driver)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db #(virtual its_if)::get(this, "", "vif", vif))
                `uvm_fatal("ITS_GRANT", "grant driver has no virtual interface")
        endfunction

        function void apply_profile(its_grant_item g);
            always_grant = g.always_grant;
            light_mod    = g.light_mod;
            light_off    = g.light_off;
            deep_period  = g.deep_period;
            deep_len     = g.deep_len;
            duration     = g.duration_cycles;
            hold         = 0;
            pending      = 1'b1;
        endfunction

        // One cycle of the profile pattern.  deep_len counts the trigger cycle
        // itself, so a deep stall drives deep_len low cycles in total.
        function void drive_pattern();
            if (always_grant) begin
                hold = 0;
                vif.it_data_out_req <= 1'b1;
            end else if (hold > 0) begin
                vif.it_data_out_req <= 1'b0;
                hold--;
            end else if (deep_period != 0 && (cyc % deep_period) == 0) begin
                hold = (deep_len > 0) ? deep_len - 1 : 0;
                vif.it_data_out_req <= 1'b0;
            end else begin
                vif.it_data_out_req <=
                    !((cyc % light_mod) == 2 || (cyc % light_off) == 5);
            end
        endfunction

        // Drives on the falling edge, which leaves the pin stable across the
        // rising edge the DUT samples.
        //
        // The 1 ps step is not decoration: the input driver writes rst_n with a
        // blocking assignment on this same falling edge, and two processes
        // reacting to one edge have no defined order.  Reading immediately could
        // therefore see the old rst_n and drive one more pattern cycle into the
        // first reset cycle - req low while the DUT samples reset, which the
        // contract forbids.  Resuming 1 ps later reads what the other driver has
        // already written, and is still well before the rising edge.
        task drive_pins();
            bit position_test;
            bit full_bind_test;
            bit output_was_active;
            int tu_number, previous_index = -1, low_cycles;
            int b3_reset_stage = -1;
            void'($value$plusargs("B3_RESET_STAGE=%d", b3_reset_stage));
            position_test = $test$plusargs("V2_POSITION_STALLS");
            full_bind_test = $test$plusargs("B3_FULL_BIND=") || $test$plusargs("B3_C13");
            forever begin
                @(negedge vif.clk);
                #1ps;
                cyc++;
                vif.dbg_grant_cyc  = int'(cyc);
                vif.dbg_grant_run  = (mode == GRANT_RUN);
                vif.dbg_grant_deep = int'(deep_period);
                if (vif.rst_n !== 1'b1) begin
                    // Reset: guard on the pin, hold cleared, counting paused.
                    // A running window keeps its `executed` count and resumes
                    // its remaining cycles after release.
                    hold          = 0;
                    drove_profile = 1'b0;
                    vif.it_data_out_req <= 1'b1;
                end else if ($test$plusargs("FINAL_SLOT1") && vif.b3_reset_applied) begin
                    vif.it_data_out_req <= vif.final_slot1_bound;
                end else if (b3_reset_stage >= 0) begin
                    vif.it_data_out_req <= b3_reset_stage != 7 || vif.b3_reset_applied ||
                                           !vif.dbg_output_active || vif.dbg_out_index != 3;
                end else if (full_bind_test) begin
                    vif.it_data_out_req <= vif.b3_release_output;
                end else if (position_test) begin
                    // A four-TU directed schedule applies depth 0, 1, 2 and
                    // 3 to every position. The DUT still owns beat progress.
                    if (vif.dbg_output_active === 1'b1) begin
                        if (!output_was_active || previous_index != int'(vif.dbg_out_index))
                            low_cycles = 0;
                        vif.it_data_out_req <= low_cycles >= tu_number;
                        low_cycles++;
                        previous_index = int'(vif.dbg_out_index);
                        output_was_active = 1'b1;
                    end else begin
                        if (output_was_active) tu_number++;
                        output_was_active = 1'b0;
                        vif.it_data_out_req <= 1'b1;
                    end
                end else if (mode == GRANT_RUN) begin
                    drove_profile = 1'b1;
                    drive_pattern();
                end else if (pending && guard_left == 0) begin
                    mode          = GRANT_RUN;
                    executed      = 0;
                    pending       = 1'b0;
                    drove_profile = 1'b1;
                    drive_pattern();
                end else if (mode == GRANT_DEFAULT) begin
                    // No finite window has ever been in force: the persistent
                    // profile, which is what every case without a grant
                    // sequence runs in.
                    drove_profile = 1'b0;
                    drive_pattern();
                end else begin
                    drove_profile = 1'b0;
                    vif.it_data_out_req <= 1'b1;
                end
            end
        endtask

        // Counts what the DUT sees: reset edges are not execution, and a guard
        // edge is not execution either.
        task count_edges();
            forever begin
                @(posedge vif.clk);
                if (vif.rst_n !== 1'b1) continue;
                if (mode == GRANT_RUN && drove_profile) begin
                    executed++;
                    if (executed >= duration) begin
                        // The Nth edge has been sampled; the next falling edge
                        // switches the pin, so exactly one guard edge follows.
                        mode        = GRANT_GUARD;
                        guard_left  = 1;
                        hold        = 0;
                        window_done = 1'b1;
                    end
                end else if (mode == GRANT_GUARD && guard_left > 0) begin
                    guard_left--;
                end
            end
        endtask

        task run_phase(uvm_phase phase);
            if (vif == null) `uvm_fatal("ITS_GRANT", "grant driver has no vif")
            // Take the pin in guard at time 0 rather than waiting for the first
            // falling edge: the interface's own initial value is guard too, and
            // this makes the driver's ownership explicit from the first edge.
            vif.it_data_out_req = 1'b1;
            fork
                drive_pins();
                count_edges();
            join_none
            forever begin
                seq_item_port.get_next_item(req);
                if (req.duration_cycles == 0) begin
                    // An illegal value the case injected by hand: the item's
                    // default is 600 and the constraint keeps it in [100:8000],
                    // so a zero can only arrive from a directed test.  A finite
                    // transaction with no duration would either never end or end
                    // immediately, and both are silent; reject it by name.
                    `uvm_error("ITS_GRANT_DUR",
                               "finite grant profile with duration_cycles=0")
                    seq_item_port.item_done();
                    continue;
                end
                apply_profile(req);
                `uvm_info("ITS_GRANT", $sformatf("profile: %s", req.convert2string()),
                          UVM_LOW)
                wait (window_done);
                window_done = 1'b0;
                seq_item_port.item_done();
                `uvm_info("ITS_GRANT",
                          $sformatf("profile done after %0d sampling edges", duration),
                          UVM_LOW)
            end
        endtask
    endclass

    // ------------------------------------------------------------------
    // Monitor: samples the output handshake and the sticky protocol error
    // ------------------------------------------------------------------
    class its_monitor extends uvm_monitor;
        virtual its_if               vif;
        uvm_analysis_port #(its_out_item) ap;
        uvm_analysis_port #(its_out_item) ap_err;
        // One item per H result, carrying the four pre-clip lanes.
        uvm_analysis_port #(its_h_item)   ap_h;
        uvm_analysis_port #(its_accepted_desc) ap_accepted_desc;
        its_accepted_desc desc_fifo[$];
        its_accepted_desc slot_owner[2];
        int unsigned reset_epoch, accept_sequence;
        bit in_reset = 1'b0;
        int unsigned sparse_hit[7];
        int unsigned intermediate_clip_hit[6];
        int unsigned lfnst_path_hit[4];
        int unsigned fifo_hit[4];
        int unsigned lifecycle_hit[7];
        int unsigned dual_slot_hit[4];
        int unsigned reset_stage_hit[9];
        int unsigned end_arrival_hit[8];
        int unsigned end_full_bind_hit[2];
        int unsigned no_end_owner;
        logic [2:0] last_slot_state[2] = '{0, 0};
        int last_fifo_depth = -1;
        bit barrier_blocked = 1'b0;
        bit [3:0] prior_overlap = '0;
        logic stalled_slot;
        logic [11:0] stalled_index;
        logic last_edge_v_commit;
        int unsigned h_results = 0;
        int unsigned h_x_lanes = 0;   // H results carrying an unknown lane
        // Stage-overlap invariant, counted on every cycle rather than only on
        // the stalled ones the stall_phase bins sample: the bins can only be
        // set while the output stage is active, so they are unreachable if the
        // compute stages are idle for the whole output window.  See
        // A_STALL_UNREACHABILITY.md for the structural argument.
        int unsigned out_cycles      = 0;  // cycles with output_active high
        int unsigned out_busy_cycles = 0;  // ... of which a compute stage was busy
        bit prev_error = 1'b0;

        // --------------------------------------------------------------
        // Independent protocol checks.
        //
        // These are separate from the scoreboard on purpose: a beat that the
        // handshake drops never reaches the scoreboard, so a protocol violation
        // would otherwise be invisible.  Every check below is reported with its
        // own id so a case can state exactly which diagnostics it accepts.
        // --------------------------------------------------------------
        int unsigned sig_errors      = 0;  // done with no completed handshake
        int unsigned x_errors        = 0;  // X/Z on a control or data signal
        int unsigned vld_stall_guard = 0;  // vld high while req low
        int unsigned in_errors       = 0;  // stimulus side: in_vld while in_req low

        // Reset state machine.  Checks only run once reset has been seen low and
        // then high for WARMUP cycles, so a half-initialised DUT cannot produce
        // a burst of spurious X reports.
        localparam int unsigned WARMUP = 3;
        bit          rst_seen_low = 1'b0;
        bit          checks_on    = 1'b0;
        int unsigned warmup       = 0;

        `uvm_component_utils(its_monitor)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        // A control signal carries information only when it is 0 or 1.  Both X
        // and Z fail this test; asking "== 1'bx" would accept Z, which is how
        // an undriven request line used to pass unnoticed.
        function automatic bit not_two_state(logic v);
            return !((v === 1'b0) || (v === 1'b1));
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            ap     = new("ap", this);
            ap_err = new("ap_err", this);
            ap_h   = new("ap_h", this);
            ap_accepted_desc = new("ap_accepted_desc", this);
            if (!uvm_config_db #(virtual its_if)::get(this, "", "vif", vif))
                `uvm_fatal("ITS_MON", "monitor has no virtual interface in config db")
        endfunction

        function bit valid_descriptor(logic [21:0] desc);
            logic [6:0] w, h;
            logic [1:0] hor, ver, idx;
            {idx, hor, ver, h, w} = {desc[21:20], desc[15:14], desc[17:16], desc[13:0]};
            return !$isunknown(desc) && w inside {4,8,16,32,64} &&
                   h inside {4,8,16,32,64} && hor <= 2 && ver <= 2 &&
                   (w != 64 || hor == 0) && (h != 64 || ver == 0) &&
                   (idx == 0 || (idx inside {1,2} && hor == 0 && ver == 0));
        endfunction

        function void observe_descriptor();
            its_accepted_desc accepted;
            bit expected_push;
            // Judge acceptance from pins and the shadow FIFO before consuming it.
            expected_push = (vif.it_info_vld === 1'b1) && valid_descriptor(vif.it_info)
                            && (desc_fifo.size() < 2 || vif.dbg_bind_event === 1'b1);
            if (vif.dbg_desc_push !== expected_push)
                `uvm_error("ITS_DESC_SAMPLE", "descriptor acceptance disagrees with pins and queue capacity")
            // Bind consumes the old head, including when push reuses its cell.
            if (vif.dbg_bind_event === 1'b1) begin
                if ($isunknown(vif.dbg_bind_slot) || desc_fifo.size() == 0)
                    `uvm_error("ITS_TU_ID", "bind has no identifiable accepted descriptor")
                else begin
                    if (slot_owner[vif.dbg_bind_slot] != null)
                        `uvm_error("ITS_TU_ID", "bind overwrote a live slot owner")
                    slot_owner[vif.dbg_bind_slot] = desc_fifo.pop_front();
                end
            end
            if (vif.dbg_desc_push === 1'b1 && expected_push) begin
                accepted = new;
                accepted.bits = vif.it_info;
                accepted.epoch = reset_epoch;
                accept_sequence++;
                accepted.sequence_no = accept_sequence;
                accepted.cycle_time = $time;
                desc_fifo.push_back(accepted);
                ap_accepted_desc.write(accepted);
                `uvm_info("ITS_DESC_ACCEPT",
                          $sformatf("epoch=%0d seq=%0d desc=%06h",
                                    accepted.epoch, accepted.sequence_no, accepted.bits), UVM_MEDIUM)
            end
        endfunction

        function int frequency_support(int n, int transform);
            if (n == 64) return 32;
            if (n == 32 && transform != 0) return 16;
            return n;
        endfunction

        function void hit_bin(ref int unsigned count, input string label, input int id,
                              input its_accepted_desc owner);
            if (count == 0)
                `uvm_info("ITS_COVERAGE_WITNESS",
                          $sformatf("group=%s bin=%0d epoch=%0d seq=%0d t=%0t",
                            label, id, reset_epoch, owner == null ? 0 : owner.sequence_no,
                            $time), UVM_MEDIUM)
            count++;
        endfunction

        function void observe_lifecycle();
            int transition_id;
            bit [3:0] overlap_now;
            if (!$isunknown(vif.dbg_desc_count) && vif.dbg_desc_count <= 2 &&
                vif.dbg_desc_count != last_fifo_depth) begin
                hit_bin(fifo_hit[vif.dbg_desc_count], "descriptor_fifo", int'(vif.dbg_desc_count), null);
                last_fifo_depth = int'(vif.dbg_desc_count);
            end
            if (vif.dbg_desc_push === 1'b1 && vif.dbg_bind_event === 1'b1)
                hit_bin(fifo_hit[3], "descriptor_fifo", 3, null);

            foreach (last_slot_state[i]) begin
                if (last_slot_state[i] !== vif.dbg_slot_state[i]) begin
                    case ({last_slot_state[i], vif.dbg_slot_state[i]})
                        {3'd0,3'd4}: transition_id = 0; // FREE to SCRUB
                        {3'd4,3'd1}: transition_id = 1; // SCRUB to FILL
                        {3'd4,3'd2}: transition_id = 2; // SCRUB to READY
                        {3'd1,3'd2}: transition_id = 3; // FILL to READY
                        {3'd2,3'd3}: transition_id = 4; // READY to OUT (compute admission)
                        {3'd3,3'd0}: transition_id = 5; // OUT to FREE
                        default: transition_id = -1;
                    endcase
                    if (transition_id < 0)
                        `uvm_error("ITS_SLOT_TRANSITION", $sformatf("slot=%0d prior=%0d current=%0d",
                            i, last_slot_state[i], vif.dbg_slot_state[i]))
                    else if (transition_id != 5)
                        hit_bin(lifecycle_hit[transition_id], "tu_lifecycle", transition_id, slot_owner[i]);
                    last_slot_state[i] = vif.dbg_slot_state[i];
                end
            end
            if (vif.dbg_fill_end_pending && !vif.dbg_scrub_active && !vif.dbg_fill_active &&
                vif.dbg_desc_count != 0 && (vif.dbg_slot_state[0] == 0 || vif.dbg_slot_state[1] == 0)) begin
                if (vif.dbg_bind_event !== 1'b0)
                    `uvm_error("ITS_BIND_BARRIER", "bound a younger TU before final write commit")
                else
                    barrier_blocked = 1'b1;
            end
            if (barrier_blocked && vif.dbg_bind_event === 1'b1) begin
                hit_bin(lifecycle_hit[6], "tu_lifecycle", 6, desc_fifo.size() != 0 ? desc_fifo[0] : null);
                barrier_blocked = 1'b0;
            end

            overlap_now[0] = slot_owner[0] != null && slot_owner[1] != null;
            overlap_now[1] = overlap_now[0] && (vif.dbg_kernel_run || vif.dbg_lfnst_run) &&
                             vif.dbg_fill_active && vif.dbg_compute_slot != vif.dbg_fill_slot;
            overlap_now[2] = overlap_now[0] && vif.dbg_output_active &&
                             vif.dbg_fill_active && vif.dbg_output_slot != vif.dbg_fill_slot;
            overlap_now[3] = overlap_now[0] && vif.dbg_output_active &&
                             vif.dbg_scrub_active && vif.dbg_output_slot != vif.dbg_scrub_slot;
            foreach (dual_slot_hit[i])
                if (overlap_now[i] && !prior_overlap[i])
                    hit_bin(dual_slot_hit[i], "dual_slot", i, slot_owner[0]);
            prior_overlap = overlap_now;
        endfunction

        task observe_reset();
            bit seen_alive = 1'b0;
            forever begin
                @(posedge vif.rst_n or negedge vif.rst_n);
                if (!vif.dbg_track_tus) continue;
                if (vif.rst_n === 1'b1) seen_alive = 1'b1;
                else if (vif.rst_n === 1'b0 && seen_alive) begin
                    // The DUT clears async-reset registers with NBA. Their old
                    // values are still visible on the assertion event.
                    bit [8:0] phases;
                    its_accepted_desc owner;
                    phases[0] = (vif.dbg_fill_active === 1'b1);
                    phases[1] = (vif.dbg_scrub_active === 1'b1);
                    phases[2] = (vif.dbg_lfnst_run === 1'b1);
                    phases[3] = (vif.dbg_kernel_run === 1'b1 && vif.dbg_kernel_is_h === 1'b0);
                    phases[4] = (vif.dbg_kernel_run === 1'b1 && vif.dbg_kernel_is_h === 1'b1);
                    phases[5] = last_edge_v_commit === 1'b1;
                    phases[6] = (vif.dbg_output_active === 1'b1);
                    phases[7] = phases[6] && (vif.it_data_out_req === 1'b0);
                    phases[8] = slot_owner[0] != null && slot_owner[1] != null;
                    foreach (reset_stage_hit[i]) begin
                        if (!phases[i]) continue;
                        case (i)
                            0: owner = slot_owner[vif.dbg_fill_slot];
                            1: owner = slot_owner[vif.dbg_scrub_slot];
                            2,3,4,5: owner = slot_owner[vif.dbg_compute_slot];
                            6,7: owner = slot_owner[vif.dbg_output_slot];
                            8: begin
                                if (reset_stage_hit[i] == 0)
                                    `uvm_info("ITS_RESET_PAIR", $sformatf("epoch=%0d slot0_seq=%0d slot1_seq=%0d",
                                         reset_epoch, slot_owner[0].sequence_no, slot_owner[1].sequence_no), UVM_MEDIUM)
                                owner = slot_owner[0];
                            end
                        endcase
                        hit_bin(reset_stage_hit[i], "reset_stage", i, owner);
                    end
                end
            end
        endtask

        function void observe_sparse();
            its_accepted_desc owner;
            int unsigned w, h, cw, ch, addr, row, col, support_count, final_addr;
            bit in_support;
            int owner_kind, arrival;
            // Input and end both consume pre-edge owners. Process input first
            // so a coincident final input is included when the TU is closed.
            if (vif.dbg_input_fire === 1'b1) begin
                owner = slot_owner[vif.dbg_fill_slot];
                if (owner == null)
                    `uvm_error("ITS_TU_ID", "input beat lacks a bound fill owner")
                else if ($isunknown({vif.it_data_addr, vif.it_data_in}))
                    `uvm_error("ITS_INPUT_SAMPLE", "accepted address or data contains X/Z")
                else begin
                    w = owner.bits[6:0];
                    h = owner.bits[13:7];
                    addr = int'(vif.it_data_addr);
                    if (addr >= w*h || (owner.input_count != 0 && addr <= owner.last_address))
                        owner.invalid_input = 1'b1;
                    else begin
                        row = addr / w;
                        col = addr % w;
                        cw = frequency_support(w, int'(owner.bits[15:14]));
                        ch = frequency_support(h, int'(owner.bits[17:16]));
                        in_support = row < ch && col < cw;
                        final_addr = (ch-1)*w + cw-1;
                        if (owner.bits[21:20] != 0) begin
                            // Prefix of the fixed 4x4 gather coordinates.
                            in_support = row < 4 && col < 4;
                            final_addr = 3*w + 3;
                            if ((w == 4 && h == 4) || (w == 8 && h == 8)) begin
                                in_support &= row+col <= 3 && !(row == 1 && col == 2)
                                              && !(row == 0 && col == 3);
                                final_addr = 2*w + 1;
                            end
                        end
                        if (vif.it_data_in == 0) owner.zero_value = 1'b1;
                        else begin
                            owner.nonzero_count++;
                            if (addr == 0) owner.dc_value = 1'b1;
                            if (in_support) owner.support_nnz++;
                            if (addr == final_addr) owner.support_boundary = 1'b1;
                        end
                        if (owner.idle_since_input) owner.input_gap = 1'b1;
                    end
                    owner.last_address = addr;
                    owner.input_count++;
                    owner.idle_since_input = 1'b0;
                end
            end else if (vif.it_data_in_req === 1'b1 && vif.it_data_in_vld === 1'b0) begin
                owner = slot_owner[vif.dbg_fill_slot];
                if (owner != null && owner.input_count != 0)
                    owner.idle_since_input = 1'b1;
            end

            if (vif.it_data_end !== 1'b1) return;
            owner = null;
            owner_kind = -1;
            if (vif.dbg_scrub_active === 1'b1)
                owner = slot_owner[vif.dbg_scrub_slot];
            else if (vif.dbg_fill_active === 1'b1)
                owner = slot_owner[vif.dbg_fill_slot];
            if (owner != null && !owner.ended)
                owner_kind = 0;
            else begin
                owner = null;
                foreach (desc_fifo[i]) begin
                    if (!desc_fifo[i].ended) begin
                        owner = desc_fifo[i];
                        owner_kind = i + 1;
                        break;
                    end
                end
            end
            if (vif.dbg_end_owner_valid !== (owner != null) ||
                (owner != null && vif.dbg_end_owner_is_slot !== (owner_kind == 0)) ||
                (owner_kind == 0 &&
                 vif.dbg_end_owner_slot !== (vif.dbg_scrub_active ? vif.dbg_scrub_slot : vif.dbg_fill_slot)) ||
                (owner_kind > 0 &&
                 vif.dbg_end_owner_qidx !== (owner_kind == 1 ? vif.dbg_desc_rd_ptr : ~vif.dbg_desc_rd_ptr))) begin
                `uvm_error("ITS_END_OWNER", "DUT end owner differs from oldest accepted unfinished TU")
                return;
            end
            if (owner == null) begin
                no_end_owner++;
                return;
            end
            if (owner_kind == 0 && vif.dbg_scrub_active)
                arrival = vif.dbg_scrub_complete ? 1 : 0;
            else if (owner_kind == 0)
                arrival = vif.dbg_input_fire ? 3 : (owner.input_count == 0 ? 2 : 4);
            else if (owner_kind == 1)
                arrival = vif.dbg_bind_event ? 5 : 6;
            else
                arrival = 7;
            hit_bin(end_arrival_hit[arrival], "end_arrival", arrival, owner);
            if (owner_kind > 0 && vif.dbg_desc_count == 2 && vif.dbg_desc_push && vif.dbg_bind_event)
                hit_bin(end_full_bind_hit[owner_kind-1], "end_full_bind", owner_kind-1, owner);
            owner.ended = 1'b1;
            if (owner.invalid_input) return;
            w = owner.bits[6:0];
            h = owner.bits[13:7];
            support_count = frequency_support(w, int'(owner.bits[15:14])) *
                            frequency_support(h, int'(owner.bits[17:16]));
            if (owner.bits[21:20] != 0)
                support_count = ((w == 4 && h == 4) || (w == 8 && h == 8)) ? 8 : 16;
            if (owner.input_count == 0) hit_bin(sparse_hit[0], "sparse_input", 0, owner);
            if (owner.zero_value) hit_bin(sparse_hit[1], "sparse_input", 1, owner);
            if (owner.dc_value && owner.nonzero_count == 1) hit_bin(sparse_hit[2], "sparse_input", 2, owner);
            if (owner.support_nnz > 0 && 2*owner.support_nnz < support_count) hit_bin(sparse_hit[3], "sparse_input", 3, owner);
            if (2*owner.support_nnz >= support_count) hit_bin(sparse_hit[4], "sparse_input", 4, owner);
            if (owner.support_boundary) hit_bin(sparse_hit[5], "sparse_input", 5, owner);
            if (owner.input_gap) hit_bin(sparse_hit[6], "sparse_input", 6, owner);
        endfunction

        function void record_clip(int bin_id, int lane, logic signed [39:0] wide);
            its_accepted_desc owner = slot_owner[vif.dbg_compute_slot];
            if (owner == null) begin
                `uvm_error("ITS_TU_ID", "intermediate clip lacks a compute owner")
                return;
            end
            if (intermediate_clip_hit[bin_id] == 0)
                `uvm_info("ITS_COVERAGE_WITNESS",
                          $sformatf("group=intermediate_clip bin=%0d epoch=%0d seq=%0d lane=%0d wide=%0d",
                                    bin_id, owner.epoch, owner.sequence_no, lane, wide), UVM_MEDIUM)
            intermediate_clip_hit[bin_id]++;
        endfunction

        function void observe_clip();
            logic signed [39:0] wide;
            its_accepted_desc owner;
            if (vif.dbg_lfnst_start === 1'b1 && vif.dbg_lfnst_busy_actual === 1'b0) begin
                logic [5:0] expected_params;
                owner = slot_owner[vif.dbg_compute_slot];
                if (owner == null || owner.bits[21:20] == 0)
                    `uvm_error("ITS_LFNST_SAMPLE", "LFNST start lacks active owner")
                else begin
                    expected_params = {
                        owner.bits[6:0] != 4 && owner.bits[13:7] != 4,
                        (owner.bits[6:0] == owner.bits[13:7]) && (owner.bits[6:0] inside {4,8}),
                        owner.bits[19:18], owner.bits[21:20]
                    };
                    if (vif.dbg_lfnst_parameters !== expected_params)
                        `uvm_error("ITS_LFNST_SAMPLE", "LFNST parameters disagree with accepted descriptor")
                    else
                        lfnst_path_hit[expected_params[5:4]]++;
                end
            end
            for (int lane = 0; lane < 4; lane++) begin
                if (vif.dbg_kernel_clip_valid === 1'b1) begin
                    wide = vif.dbg_kernel_clip_wide[lane];
                    if ($isunknown({wide, vif.dbg_kernel_is_h}))
                        `uvm_error("ITS_INTERMEDIATE_X", "unknown V/H clip token")
                    else if (wide > 32767)
                        record_clip(vif.dbg_kernel_is_h ? 2 : 0, lane, wide);
                    else if (wide < -32768)
                        record_clip(vif.dbg_kernel_is_h ? 3 : 1, lane, wide);
                end
                if (vif.dbg_lfnst_clip_valid === 1'b1) begin
                    wide = ($signed(vif.dbg_lfnst_clip_sum[lane]) + 40'sd64) >>> 7;
                    if ($isunknown(wide))
                        `uvm_error("ITS_INTERMEDIATE_X", "unknown LFNST clip token")
                    else if (wide > 32767)
                        record_clip(4, lane, wide);
                    else if (wide < -32768)
                        record_clip(5, lane, wide);
                end
            end
        endfunction

        task run_phase(uvm_phase phase);
            its_out_item item;
            int unsigned depth   = 0;
            bit   [1:0]  overlap = '0;
            bit          stalled = 1'b0;
            if (vif == null) `uvm_fatal("ITS_MON", "monitor has no virtual interface")
            fork
                observe_reset();
            join_none
            forever begin
                @(posedge vif.clk);

                // ---- reset state machine -----------------------------
                if (vif.rst_n === 1'b0) begin
                    if (!in_reset) begin
                        in_reset = 1'b1;
                        reset_epoch++;
                        desc_fifo.delete();
                        foreach (slot_owner[i]) slot_owner[i] = null;
                        last_slot_state = '{0, 0};
                        last_fifo_depth = -1;
                        prior_overlap = '0;
                        barrier_blocked = 1'b0;
                        last_edge_v_commit = 1'b0;
                    end
                    rst_seen_low = 1'b1;
                    checks_on    = 1'b0;
                    warmup       = 0;
                    depth        = 0;
                    overlap      = '0;
                    prev_error   = 1'b0;
                end else if (vif.rst_n === 1'b1) begin
                    in_reset = 1'b0;
                    if (vif.dbg_track_tus) begin
                        observe_lifecycle();
                        observe_sparse();
                        observe_clip();
                        last_edge_v_commit = vif.dbg_last_v_commit;
                        observe_descriptor();
                    end
                    if (!checks_on) begin
                        warmup++;
                        if (rst_seen_low && warmup >= WARMUP) checks_on = 1'b1;
                    end
                end else begin
                    // rst_n itself is X/Z: report once and stop checking until
                    // the next clean reset.
                    if (checks_on) begin
                        x_errors++;
                        `uvm_error("ITS_RST_X",
                                   $sformatf("rst_n is %b while checking t=%0t",
                                             vif.rst_n, $time))
                    end
                    checks_on  = 1'b0;
                    warmup     = 0;
                    depth      = 0;
                    overlap    = '0;
                    prev_error = 1'b0;
                end

                if (checks_on) begin
                    // Control signals must be two-state while checking: a value
                    // that is neither 0 nor 1 makes every downstream decision
                    // meaningless, so it is an error rather than a warning.
                    // Testing "not 0 and not 1" covers X and Z; the earlier
                    // "=== 1'bx" form silently accepted Z, and it never looked
                    // at req or protocol_error at all.
                    if (not_two_state(vif.it_data_out_vld) ||
                        not_two_state(vif.it_done)         ||
                        not_two_state(vif.it_data_out_req) ||
                        not_two_state(vif.protocol_error)  ||
                        not_two_state(vif.it_data_in_vld)  ||
                        not_two_state(vif.it_data_in_req)) begin
                        x_errors++;
                        `uvm_error("ITS_SIG_X",
                                   $sformatf("control not two-state: out_vld=%b done=%b out_req=%b perr=%b in_vld=%b in_req=%b t=%0t",
                                             vif.it_data_out_vld, vif.it_done,
                                             vif.it_data_out_req, vif.protocol_error,
                                             vif.it_data_in_vld, vif.it_data_in_req,
                                             $time))
                    end
                    // vld while req is low.  The current RTL gates the external
                    // valid by the request (wrapper:1678), so this state cannot
                    // arise from legal behaviour today.  It is still an error:
                    // a checker that stays quiet when a contract is violated
                    // would pass exactly the regression it exists to catch.
                    // The counter stays separate from the error count so the
                    // runner can cross-check that the two paths agree.
                    if ((vif.it_data_out_vld === 1'b1) &&
                        (vif.it_data_out_req === 1'b0)) begin
                        vld_stall_guard++;
                        `uvm_error("ITS_VLD_STALL",
                                   $sformatf("vld high while req low: t=%0t", $time))
                    end
                    // done must ride a completed handshake.
                    if ((vif.it_done === 1'b1) &&
                        !((vif.it_data_out_vld === 1'b1) &&
                          (vif.it_data_out_req === 1'b1))) begin
                        sig_errors++;
                        `uvm_error("ITS_DONE_NO_FIRE",
                                   $sformatf("src=done_no_fire done without a completed handshake: vld=%b req=%b t=%0t",
                                             vif.it_data_out_vld, vif.it_data_out_req,
                                             $time))
                    end
                    // Stimulus side: the driver must not present a beat while
                    // the DUT is not asking for one, otherwise a lost input word
                    // would be blamed on the DUT.
                    if ((vif.it_data_in_vld === 1'b1) &&
                        (vif.it_data_in_req === 1'b0)) begin
                        in_errors++;
                        `uvm_error("ITS_IN_VLD_NO_REQ",
                                   $sformatf("stimulus presented in_vld while in_req low: addr=%0h t=%0t",
                                             vif.it_data_addr, $time))
                    end
                end

                // ---- H result: the four pre-clip lanes -------------------
                // Sampled at the same posedge as everything else here; B2 step 1
                // measured this read to equal the clocking-block sample on every
                // shared edge, so the association below is not an assumption.
                if (vif.dbg_h_fire === 1'b1) begin
                    h_results++;
                    // An unknown lane inside a valid window is an integrity
                    // failure, not a value to classify.  It is reported here so
                    // the case goes red, and the coverage subscriber excludes the
                    // lane from every numeric bin.  Reporting without excluding
                    // would poison a count; excluding without reporting would
                    // hide the fault, so both halves are required.
                    if (checks_on &&
                        ($isunknown(vif.dbg_h_lane0) ||
                         $isunknown(vif.dbg_h_lane1) ||
                         $isunknown(vif.dbg_h_lane2) ||
                         $isunknown(vif.dbg_h_lane3))) begin
                        h_x_lanes++;
                        `uvm_error("ITS_H_DATA_X",
                                   $sformatf("H result carries an unknown pre-clip lane: %b %b %b %b t=%0t",
                                             vif.dbg_h_lane0, vif.dbg_h_lane1,
                                             vif.dbg_h_lane2, vif.dbg_h_lane3,
                                             $time))
                    end
                    if (vif.dbg_final_saturate === 1'b1) begin
                        its_h_item h;
                        h = its_h_item::type_id::create("h");
                        h.lanes[0] = vif.dbg_h_lane0;
                        h.lanes[1] = vif.dbg_h_lane1;
                        h.lanes[2] = vif.dbg_h_lane2;
                        h.lanes[3] = vif.dbg_h_lane3;
                        ap_h.write(h);
                    end
                end

                // ---- stage-overlap invariant -----------------------------
                // The stall_phase lfnst/compute bins require a stalled cycle,
                // so they require output_active and a busy compute stage on the
                // same edge.  That combination is claimed to be structurally
                // impossible, which is a property of every cycle, not only of
                // the cycles some bin happens to sample - so it is counted
                // here on every edge.  A case where it fires is evidence the
                // claim is wrong, which is exactly when the report must stop
                // saying "unreachable".
                if (vif.dbg_output_active === 1'b1) begin
                    out_cycles++;
                    if ((vif.dbg_lfnst_busy  === 1'b1) ||
                        (vif.dbg_kernel_busy === 1'b1)) begin
                        out_busy_cycles++;
                        if (checks_on) begin
                            `uvm_error("ITS_OUT_STAGE_BUSY",
                                       $sformatf("compute stage busy while output is active: lfnst=%b kernel=%b t=%0t",
                                                 vif.dbg_lfnst_busy,
                                                 vif.dbg_kernel_busy, $time))
                        end
                    end
                end

                stalled = (vif.rst_n === 1'b1) &&
                          (vif.dbg_output_active === 1'b1) &&
                          (vif.it_data_out_req === 1'b0);
                if (stalled) begin
                    if (depth == 0 && vif.dbg_track_tus) begin
                        stalled_slot = vif.dbg_output_slot;
                        stalled_index = vif.dbg_out_index;
                    end
                    depth++;
                    if (vif.dbg_scrub_active === 1'b1) overlap[0] = 1'b1;
                    if (vif.dbg_fill_active === 1'b1)  overlap[1] = 1'b1;
                end
                if (vif.dbg_track_tus && depth != 0 && vif.rst_n === 1'b1 &&
                    (vif.dbg_output_active !== 1'b1 || stalled_slot !== vif.dbg_output_slot ||
                     stalled_index !== vif.dbg_out_index))
                    `uvm_error("ITS_STALL_ID", "output ownership or index changed before stalled beat was accepted")
                if (vif.it_data_out_vld && vif.it_data_out_req) begin
                    if (checks_on && ((^vif.it_data_out) === 1'bx)) begin
                        x_errors++;
                        `uvm_error("ITS_DATA_X",
                                   $sformatf("accepted beat carries X: data=%010h t=%0t",
                                             vif.it_data_out, $time))
                    end
                    item      = its_out_item::type_id::create("beat");
                    item.data = vif.it_data_out;
                    item.done = vif.it_done;
                    item.cyc  = $time;
                    item.stall_depth  = depth;
                    item.stall_overlap = overlap;
                    if (vif.dbg_track_tus && vif.rst_n === 1'b1) begin
                        item.output_index = vif.dbg_out_index;
                        if ($isunknown(vif.dbg_output_slot) || slot_owner[vif.dbg_output_slot] == null)
                            `uvm_error("ITS_TU_ID", "output beat has no accepted TU owner")
                        else begin
                            item.owner = slot_owner[vif.dbg_output_slot];
                            if (item.output_index !== 12'(item.owner.expected_index))
                                `uvm_error("ITS_TU_INDEX", "output index disagrees with observed beat count")
                            item.owner.expected_index++;
                            if (item.done === 1'b1) begin
                                hit_bin(lifecycle_hit[5], "tu_lifecycle", 5, item.owner);
                                `uvm_info("ITS_DESC_RETIRED", $sformatf("epoch=%0d seq=%0d desc=%06h",
                                          item.owner.epoch, item.owner.sequence_no, item.owner.bits), UVM_MEDIUM)
                                slot_owner[vif.dbg_output_slot] = null;
                            end
                        end
                    end
                    ap.write(item);
                    depth   = 0;
                    overlap = '0;
                end
                if (vif.protocol_error && !prev_error) begin
                    item      = its_out_item::type_id::create("err");
                    item.data = '0;
                    item.done = 1'b0;
                    item.cyc  = $time;
                    ap_err.write(item);
                end
                prev_error = vif.protocol_error;
            end
        endtask
    endclass

    // ------------------------------------------------------------------
    // Scoreboard: ordered beat comparison against the independent golden
    // ------------------------------------------------------------------
    class its_scoreboard extends uvm_scoreboard;
        uvm_analysis_imp_expected #(its_tu_item,  its_scoreboard) imp_expected;
        uvm_analysis_imp_actual   #(its_out_item, its_scoreboard) imp_actual;
        uvm_analysis_imp_err      #(its_out_item, its_scoreboard) imp_err;

        its_tu_item  pending[$];
        int unsigned beat_idx       = 0;
        int unsigned tus_completed  = 0;
        int unsigned beats_seen     = 0;
        int unsigned data_errors    = 0;
        int unsigned done_errors    = 0;
        int unsigned protocol_errors = 0;
        int unsigned unexpected     = 0;
        // Counts how many TUs were admitted while an earlier TU still had
        // beats outstanding: proof that TUs actually overlap in the DUT.
        int unsigned overlap_admissions = 0;
        // Resets that aborted in-flight TUs.  Their remaining beats will never
        // arrive, so the expectation queue is dropped at the marker.
        int unsigned resets_seen    = 0;
        bit          wrong_golden   = 1'b0;

        `uvm_component_utils(its_scoreboard)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            imp_expected = new("imp_expected", this);
            imp_actual   = new("imp_actual",   this);
            imp_err      = new("imp_err",      this);
            if ($test$plusargs("WRONG_GOLDEN")) wrong_golden = 1'b1;
        endfunction

        function void write_expected(its_tu_item t);
            // A marker arrives after the driver has already deasserted reset;
            // every TU still queued was aborted by it, so drop them.
            if (t.trigger_reset) begin
                resets_seen++;
                if (pending.size() > 0)
                    `uvm_info("ITS_RESET",
                              $sformatf("reset aborted %0d in-flight TU(s)",
                                        pending.size()), UVM_LOW)
                pending.delete();
                beat_idx = 0;
                return;
            end
            // A descriptor that is not even admitted by the DUT never produces
            // beats, so it must not occupy the expectation queue.
            if (t.illegal_desc) return;
            if (pending.size() > 0) overlap_admissions++;
            pending.push_back(t);
        endfunction

        function void write_actual(its_out_item item);
            its_tu_item  cur;
            logic [39:0] exp;
            bit          exp_done;

            if (pending.size() == 0) begin
                unexpected++;
                `uvm_error("ITS_UNEXPECTED_BEAT",
                           $sformatf("beat with no outstanding TU data=%010h t=%0t",
                                     item.data, item.cyc))
                return;
            end
            cur      = pending[0];
            exp      = cur.expected[beat_idx];
            exp_done = (beat_idx == cur.beat_count - 1);
            // Negative control: corrupt the golden so a vacuous checker would
            // still report a pass.
            if (wrong_golden) exp = exp ^ 40'h1;

            if (item.data !== exp) begin
                data_errors++;
                `uvm_error("ITS_DATA_MISMATCH",
                           $sformatf("%s beat=%0d/%0d got=%010h expected=%010h",
                                     cur.tag, beat_idx, cur.beat_count - 1,
                                     item.data, exp))
            end
            if (item.done !== exp_done) begin
                done_errors++;
                `uvm_error("ITS_DONE_MISMATCH",
                           $sformatf("%s beat=%0d/%0d done=%0b expected=%0b",
                                     cur.tag, beat_idx, cur.beat_count - 1,
                                     item.done, exp_done))
            end

            beats_seen++;
            if (exp_done) begin
                tus_completed++;
                void'(pending.pop_front());
                beat_idx = 0;
                `uvm_info("ITS_TU_COMPLETE",
                          $sformatf("%s finished beats=%0d tus_completed=%0d",
                                    cur.tag, cur.beat_count, tus_completed),
                          UVM_MEDIUM)
            end else begin
                beat_idx++;
            end
        endfunction

        function void write_err(its_out_item item);
            protocol_errors++;
            `uvm_error("ITS_PROTOCOL_ERROR",
                       $sformatf("sticky protocol error observed at t=%0t", item.cyc))
        endfunction

        function void check_phase(uvm_phase phase);
            super.check_phase(phase);
            if (pending.size() != 0)
                `uvm_error("ITS_INCOMPLETE_TU",
                           $sformatf("%0d TU(s) never drained their outputs",
                                     pending.size()))
            if (data_errors == 0 && done_errors == 0 && protocol_errors == 0 &&
                unexpected == 0 && pending.size() == 0)
                `uvm_info("ITS_CHECK_PASS",
                          $sformatf("tus=%0d beats=%0d overlap=%0d data_err=0 done_err=0 proto_err=0",
                                    tus_completed, beats_seen, overlap_admissions), UVM_LOW)
            else
                `uvm_info("ITS_CHECK_FAIL",
                          $sformatf("tus=%0d beats=%0d overlap=%0d data_err=%0d done_err=%0d proto_err=%0d unexpected=%0d pending=%0d",
                                    tus_completed, beats_seen, overlap_admissions,
                                    data_errors, done_errors, protocol_errors,
                                    unexpected, pending.size()), UVM_LOW)
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Functional coverage, descriptor side.
    //
    // The six dimensions come from the D4 coverage table in the plan.  Bins are
    // limited to values the DUT actually accepts (see shape_supported and
    // axis_supported in the wrapper), so a bin that never fills is a stimulus
    // gap rather than an illegal value.
    // ------------------------------------------------------------------
    class its_desc_coverage extends uvm_subscriber #(its_accepted_desc);

        int unsigned n_tu = 0;
        int unsigned transform_config_hit[169];
        int unsigned lfnst_config_hit[200];
        `include "its_cov_config_ids.svh"
        int unsigned shape_hit[5][5];   // [w][h]
        int unsigned xform_hit[3][3];   // [t0][t1]
        int unsigned lfnst_idx_hit[3]; // indexed by active transform index 1 or 2
        int unsigned lfnst_set_hit[4];
        int unsigned lfnst_enable_hit[2];

        int unsigned cur_w, cur_h, cur_t0, cur_t1, cur_idx, cur_set;

        covergroup cg_shape;
            option.per_instance = 1;
            option.name         = "its_shape";
            cp_w: coverpoint cur_w {
                bins b4[] = {4}; bins b8[] = {8}; bins b16[] = {16};
                bins b32[] = {32}; bins b64[] = {64};
            }
            cp_h: coverpoint cur_h {
                bins b4[] = {4}; bins b8[] = {8}; bins b16[] = {16};
                bins b32[] = {32}; bins b64[] = {64};
            }
            cx_wh: cross cp_w, cp_h;
        endgroup

        covergroup cg_xform;
            option.per_instance = 1;
            option.name         = "its_xform";
            cp_t0: coverpoint cur_t0 {
                bins dct2[] = {0}; bins dst7[] = {1}; bins dct8[] = {2};
            }
            cp_t1: coverpoint cur_t1 {
                bins dct2[] = {0}; bins dst7[] = {1}; bins dct8[] = {2};
            }
            cx_tt: cross cp_t0, cp_t1;
        endgroup

        covergroup cg_lfnst_enable;
            option.per_instance = 1;
            option.name = "its_lfnst_enable";
            cp_enable: coverpoint (cur_idx != 0) {
                bins disabled = {0};
                bins enabled = {1};
            }
        endgroup

        covergroup cg_lfnst_idx;
            option.per_instance = 1;
            option.name         = "its_lfnst_idx";
            cp_mode: coverpoint cur_idx {
                bins idx1[] = {1};
                bins idx2[] = {2};
            }
        endgroup

        // Only sampled when LFNST is enabled, so all four indices are legal
        // samples rather than dead bins.
        covergroup cg_lfnst_set;
            option.per_instance = 1;
            option.name         = "its_lfnst_tr_set_idx";
            cp_idx: coverpoint cur_set {
                bins set0[] = {0}; bins set1[] = {1}; bins set2[] = {2}; bins set3[] = {3};
            }
        endgroup

        `uvm_component_utils(its_desc_coverage)

        function new(string name, uvm_component parent);
            super.new(name, parent);
            cg_shape       = new();
            cg_xform       = new();
            cg_lfnst_enable = new();
            cg_lfnst_idx  = new();
            cg_lfnst_set   = new();
        endfunction

        function void write(its_accepted_desc t);
            int id;
            if (t.bits[21:20] == 0) begin
                id = transform_config_id(t.bits);
                if (id < 0) `uvm_error("ITS_CONFIG_SAMPLE", "unsupported LFNST-off key")
                else transform_config_hit[id]++;
            end else begin
                id = lfnst_config_id(t.bits);
                if (id < 0) `uvm_error("ITS_CONFIG_SAMPLE", "unsupported LFNST-on key")
                else lfnst_config_hit[id]++;
            end
            n_tu++;
            cur_w  = t.bits[6:0];
            cur_h  = t.bits[13:7];
            cur_t0 = t.bits[15:14];
            cur_t1 = t.bits[17:16];
            cur_idx = t.bits[21:20];
            cur_set  = t.bits[19:18];
            cg_shape.sample();
            cg_xform.sample();
            cg_lfnst_enable.sample();
            if (cur_idx inside {1,2}) begin
                cg_lfnst_idx.sample();
                cg_lfnst_set.sample();
            end
            if (cur_w inside {4,8,16,32,64} && cur_h inside {4,8,16,32,64})
                shape_hit[wid(cur_w)][wid(cur_h)]++;
            if (cur_t0 <= 2 && cur_t1 <= 2) xform_hit[cur_t0][cur_t1]++;
            lfnst_enable_hit[cur_idx != 0]++;
            if (cur_idx inside {1,2}) begin
                lfnst_idx_hit[cur_idx]++;
                lfnst_set_hit[cur_set]++;
            end
        endfunction

        function int unsigned wid(int unsigned v);
            case (v)
                4:       return 0;
                8:       return 1;
                16:      return 2;
                32:      return 3;
                default: return 4;
            endcase
        endfunction

        function int unsigned xform_hit_total();
            int unsigned n = 0;
            foreach (xform_hit[i, j]) if (xform_hit[i][j] > 0) n++;
            return n;
        endfunction

        function int unsigned shape_hit_total();
            int unsigned n = 0;
            foreach (shape_hit[i, j]) if (shape_hit[i][j] > 0) n++;
            return n;
        endfunction

        function void report_phase(uvm_phase phase);
            int unsigned mode_bins = 0;
            int unsigned idx_bins  = 0;
            super.report_phase(phase);
            foreach (lfnst_idx_hit[i]) if (lfnst_idx_hit[i] > 0) mode_bins++;
            foreach (lfnst_set_hit[i])  if (lfnst_set_hit[i]  > 0) idx_bins++;
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG shape %.2f bins=%0d/25 tus=%0d",
                                cg_shape.get_coverage(), shape_hit_total(), n_tu),
                      UVM_LOW)
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG xform %.2f bins=%0d/9",
                                cg_xform.get_coverage(), xform_hit_total()),
                      UVM_LOW)
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG lfnst_idx %.2f bins=%0d/2 idx1=%0d idx2=%0d",
                                cg_lfnst_idx.get_coverage(), mode_bins,
                                lfnst_idx_hit[1], lfnst_idx_hit[2]), UVM_LOW)
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG lfnst_tr_set_idx %.2f bins=%0d/4 set0=%0d set1=%0d set2=%0d set3=%0d",
                                cg_lfnst_set.get_coverage(), idx_bins,
                                lfnst_set_hit[0], lfnst_set_hit[1],
                                lfnst_set_hit[2], lfnst_set_hit[3]), UVM_LOW)
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Functional coverage, output side: saturation class, back-pressure depth
    // and which stage was busy while the beat was held.
    // ------------------------------------------------------------------
    class its_out_coverage extends uvm_subscriber #(its_out_item);

        int unsigned n_beats = 0;
        int unsigned rail_hit[3];       // -512 / -511..510 / +511, per lane
        int unsigned clip_hit[2];       // >511 / <-512 on a pre-clip lane
        int unsigned position_depth_hit[12];
        int unsigned depth_hit[4];      // 0 / 1 / 2 / 3+
        int unsigned overlap_hit[2];    // scrub/fill during a stalled beat

        int unsigned cur_rail, cur_clip, cur_depth, cur_overlap;

        // Pre-clip lanes arrive on their own port, not on the beat stream: the
        // beat carries the clamped word, where a >511 lane no longer exists.
        // write_h comes from the uvm_analysis_imp_decl(_h) at package scope.
        uvm_analysis_imp_h #(its_h_item, its_out_coverage) imp_h;
        int unsigned n_h_results = 0;
        // Unknown lanes seen on each path.  Counted and reported, never binned.
        int unsigned x_lanes_out = 0;
        int unsigned x_lanes_h   = 0;

        // Which 10-bit value each clamp rail carries.  The adapter clamps to
        // +511 and -512, so the rails are those two values and nothing else.
        localparam logic signed [9:0] RAIL_POS = 10'sd511;
        localparam logic signed [9:0] RAIL_NEG = -10'sd512;

        covergroup cg_rail;
            option.per_instance = 1;
            option.name         = "its_out_rail";
            cp_rail: coverpoint cur_rail {
                bins neg_rail[] = {0};
                bins mid[]      = {1};
                bins pos_rail[] = {2};
            }
        endgroup

        covergroup cg_clip;
            option.per_instance = 1;
            option.name         = "its_clip_signed10";
            cp_clip: coverpoint cur_clip {
                bins over[]  = {0};
                bins under[] = {1};
            }
        endgroup

        covergroup cg_depth;
            option.per_instance = 1;
            option.name         = "its_backpressure";
            cp_depth: coverpoint cur_depth {
                bins d0[]    = {0};
                bins d1[]    = {1};
                bins d2[]    = {2};
                bins d3plus[] = {3};
            }
        endgroup

        covergroup cg_overlap;
            option.per_instance = 1;
            option.name         = "its_stall_overlap";
            cp_overlap: coverpoint cur_overlap {
                bins scrub[] = {0};
                bins fill[]  = {1};
            }
        endgroup

        `uvm_component_utils(its_out_coverage)

        function new(string name, uvm_component parent);
            super.new(name, parent);
            imp_h    = new("imp_h", this);
            cg_rail  = new();
            cg_clip  = new();
            cg_depth = new();
            cg_overlap = new();
        endfunction

        // One H result, four pre-clip lanes.  Each lane is classified on its own:
        // a single result can carry a positive and a negative clip at once, and
        // folding the four into one class per result would lose that.
        function void write_h(its_h_item t);
            n_h_results++;
            for (int i = 0; i < 4; i++) begin
                // An unknown lane is not a data point: it is excluded from the
                // numeric bins and counted on its own, so it can neither create a
                // hit nor hide one.  The error itself is raised by the monitor
                // (ITS_H_DATA_X), which is what turns a case red.
                if ($isunknown(t.lanes[i])) begin
                    x_lanes_h++;
                    continue;
                end
                if (t.lanes[i] > 511) begin
                    cur_clip = 0;
                    clip_hit[0]++;
                    cg_clip.sample();
                end else if (t.lanes[i] < -512) begin
                    cur_clip = 1;
                    clip_hit[1]++;
                    cg_clip.sample();
                end
                // A lane inside [-512:511] is not a clip event; the in-range
                // distribution is what out_rail measures, on the clamped word.
            end
        endfunction

        // One 10-bit lane of a handshake word, against the two clamp rails.
        function automatic int unsigned rail_of(logic signed [9:0] v);
            if (v == RAIL_NEG) return 0;
            if (v == RAIL_POS) return 2;
            return 1;
        endfunction

        function void write(its_out_item t);
            its_out_item item;
            item = t;
            n_beats++;
            for (int i = 0; i < 4; i++) begin
                // Same rule as the H side.  rail_of() compares with ==, and a
                // comparison against X is X, so an unknown lane used to fall
                // through to the in-range branch and be counted as mid.
                if ($isunknown(item.data[i*10 +: 10])) begin
                    x_lanes_out++;
                    continue;
                end
                cur_rail = rail_of($signed(item.data[i*10 +: 10]));
                rail_hit[cur_rail]++;
                cg_rail.sample();
            end

            cur_depth = (item.stall_depth >= 3) ? 3 : item.stall_depth;
            cg_depth.sample();
            depth_hit[cur_depth]++;
            if (item.owner != null && !$isunknown(item.output_index)) begin
                int last_index, position, bin_id;
                last_index = (int'(item.owner.bits[6:0]) * int'(item.owner.bits[13:7])) / 4 - 1;
                position = item.output_index == 0 ? 0 : (item.output_index == last_index ? 2 : 1);
                bin_id = 4 * position + cur_depth;
                if (position_depth_hit[bin_id] == 0)
                    `uvm_info("ITS_COVERAGE_WITNESS",
                        $sformatf("group=output_position_depth bin=%0d epoch=%0d seq=%0d index=%0d depth=%0d",
                            bin_id, item.owner.epoch, item.owner.sequence_no, item.output_index,
                            item.stall_depth), UVM_MEDIUM)
                position_depth_hit[bin_id]++;
            end

            for (int p = 0; p < 2; p++) begin
                if (item.stall_overlap[p]) begin
                    cur_overlap = p;
                    cg_overlap.sample();
                    overlap_hit[p]++;
                end
            end
        endfunction

        function void report_phase(uvm_phase phase);
            int unsigned rail_bins = 0, clip_bins = 0, depth_bins = 0;
            super.report_phase(phase);
            foreach (rail_hit[i])  if (rail_hit[i]  > 0) rail_bins++;
            foreach (clip_hit[i])  if (clip_hit[i]  > 0) clip_bins++;
            foreach (depth_hit[i]) if (depth_hit[i] > 0) depth_bins++;
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG out_rail %.2f bins=%0d/3 neg=%0d mid=%0d pos=%0d x_lanes=%0d",
                                cg_rail.get_coverage(), rail_bins, rail_hit[0],
                                rail_hit[1], rail_hit[2], x_lanes_out), UVM_LOW)
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG clip_signed10 %.2f bins=%0d/2 over=%0d under=%0d h_results=%0d x_lanes=%0d",
                                cg_clip.get_coverage(), clip_bins, clip_hit[0],
                                clip_hit[1], n_h_results, x_lanes_h), UVM_LOW)
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG backpressure %.2f bins=%0d/4 d0=%0d d1=%0d d2=%0d d3plus=%0d",
                                cg_depth.get_coverage(), depth_bins,
                                depth_hit[0], depth_hit[1], depth_hit[2],
                                depth_hit[3]), UVM_LOW)
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG stall_overlap %.2f scrub=%0d fill=%0d",
                                    cg_overlap.get_coverage(), overlap_hit[0], overlap_hit[1]),
                          UVM_LOW)
            `uvm_info("ITS_CG",
                      $sformatf("ITS_CG beats=%0d", n_beats), UVM_LOW)
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Environment
    // ------------------------------------------------------------------
    class its_env extends uvm_env;
        // Stimulus agent
        uvm_sequencer #(its_tu_item) seqr;
        its_driver   drv;
        // Observation
        its_monitor  mon;
        its_scoreboard sb;
        its_desc_coverage desc_cov;
        its_out_coverage  out_cov;
        // Back-pressure agent, plus the virtual sequencer that ties it to the
        // stimulus side.
        uvm_sequencer #(its_grant_item) grant_seqr;
        its_grant_driver grant_drv;
        its_virtual_sequencer vseqr;

        `uvm_component_utils(its_env)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            seqr     = new("seqr", this);
            drv      = its_driver::type_id::create("drv", this);
            mon      = its_monitor::type_id::create("mon", this);
            sb       = its_scoreboard::type_id::create("sb", this);
            desc_cov = its_desc_coverage::type_id::create("desc_cov", this);
            out_cov  = its_out_coverage::type_id::create("out_cov", this);
            grant_seqr = new("grant_seqr", this);
            grant_drv  = its_grant_driver::type_id::create("grant_drv", this);
            vseqr      = its_virtual_sequencer::type_id::create("vseqr", this);
        endfunction

        function void connect_phase(uvm_phase phase);
            super.connect_phase(phase);
            drv.seq_item_port.connect(seqr.seq_item_export);
            grant_drv.seq_item_port.connect(grant_seqr.seq_item_export);
            drv.ap_expected.connect(sb.imp_expected);
            mon.ap.connect(sb.imp_actual);
            mon.ap_err.connect(sb.imp_err);
            mon.ap_accepted_desc.connect(desc_cov.analysis_export);
            mon.ap.connect(out_cov.analysis_export);
            mon.ap_h.connect(out_cov.imp_h);
            // The virtual sequencer only holds handles; it is not connected to
            // any driver itself.
            vseqr.in_seqr    = seqr;
            vseqr.grant_seqr = grant_seqr;
            `uvm_info("ITS_ENV", "stimulus agent, back-pressure agent, scoreboard, coverage and virtual sequencer attached", UVM_LOW)
        endfunction
    endclass

    // ------------------------------------------------------------------
    // Tests
    // ------------------------------------------------------------------
    class its_base_test extends uvm_test;
        its_env      env;
        virtual its_if vif;
        string       vector_file = "unified_gate_c_vectors.txt";
        // Run identity: written into the result file so a reader can prove the
        // file belongs to this run and this case, not to a stale artefact.
        string       run_id    = "unknown";
        string       case_name = "unknown";

        `uvm_component_utils(its_base_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        function void build_phase(uvm_phase phase);
            int unsigned n;
            super.build_phase(phase);
            void'($value$plusargs("VECTOR_FILE=%s", vector_file));
            void'($value$plusargs("RUN_ID=%s", run_id));
            void'($value$plusargs("CASE_NAME=%s", case_name));
            // Install the id-counting server before any child can report.
            if (its_srv == null) begin
                its_srv = new();
                uvm_report_server::set_server(its_srv);
            end
            if (!uvm_config_db #(virtual its_if)::get(this, "", "vif", vif))
                `uvm_fatal("ITS_TEST", "no virtual interface in config db")
            uvm_config_db #(virtual its_if)::set(this, "env.drv", "vif", vif);
            uvm_config_db #(virtual its_if)::set(this, "env.mon", "vif", vif);
            n = its_case_db::load(vector_file);
            `uvm_info("ITS_TEST", $sformatf("case database holds %0d cases", n), UVM_LOW)
            env = its_env::type_id::create("env", this);
        endfunction

        // Wait until the scoreboard has retired `want` TUs, or time out.
        task wait_for_tus(int unsigned want, int unsigned max_cycles = 1_000_000);
            fork
                begin
                    forever begin
                        @(posedge vif.clk);
                        if (env.sb.tus_completed >= want) break;
                    end
                end
                begin
                    repeat (max_cycles) @(posedge vif.clk);
                    `uvm_fatal("ITS_TIMEOUT",
                               $sformatf("only %0d of %0d TUs completed",
                                         env.sb.tus_completed, want))
                end
            join_any
            disable fork;
        endtask

        // Plain cycle budget, for negative tests where no TU is expected to
        // retire and wait_for_tus would only ever report a timeout.
        task wait_cycles(int unsigned n);
            repeat (n) @(posedge vif.clk);
        endtask

        // Machine-readable result file.
        //
        // The regression runner decides pass/fail from this file only; it never
        // parses log text.  Every value is a plain key=value pair on its own
        // line so a reader does not depend on message formatting.
        // A function, not a task: report_phase is a function and cannot call a
        // task.  Only file I/O happens here, so nothing needs time.
        function void write_result_file();
            int               fd;
            string            path;
            string            k;
            uvm_report_server srv;
            if (!$value$plusargs("RESULT_FILE=%s", path)) return;
            fd = $fopen(path, "w");
            if (fd == 0) begin
                `uvm_error("ITS_RESULT",
                           $sformatf("cannot open result file %s", path))
                return;
            end
            srv = uvm_report_server::get_server();
            $fdisplay(fd, "test=%s",    get_type_name());
            $fdisplay(fd, "tus=%0d",    env.sb.tus_completed);
            $fdisplay(fd, "beats=%0d",  env.sb.beats_seen);
            $fdisplay(fd, "data_errors=%0d",     env.sb.data_errors);
            $fdisplay(fd, "done_errors=%0d",     env.sb.done_errors);
            $fdisplay(fd, "protocol_errors=%0d", env.sb.protocol_errors);
            $fdisplay(fd, "unexpected=%0d",      env.sb.unexpected);
            $fdisplay(fd, "pending=%0d",         env.sb.pending.size());
            $fdisplay(fd, "overlap=%0d",         env.sb.overlap_admissions);
            $fdisplay(fd, "resets=%0d",          env.sb.resets_seen);
            $fdisplay(fd, "uvm_error=%0d", srv.get_severity_count(UVM_ERROR));
            $fdisplay(fd, "uvm_fatal=%0d", srv.get_severity_count(UVM_FATAL));
            // ---- run identity -------------------------------------------
            $fdisplay(fd, "run_id=%s", run_id);
            $fdisplay(fd, "case=%s", case_name);
            // ---- independent protocol checks -----------------------------
            $fdisplay(fd, "sig_errors=%0d",       env.mon.sig_errors);
            $fdisplay(fd, "x_errors=%0d",         env.mon.x_errors);
              // Unknown lanes on the pre-clip tap.  Separate from x_errors,
              // which is the output-beat tap: the two paths are independent.
              $fdisplay(fd, "h_x_lanes=%0d",        env.mon.h_x_lanes);
            // The stage-overlap invariant, with its denominator: a zero is
            // only meaningful next to the number of cycles it was measured on.
            $fdisplay(fd, "out_cycles=%0d",       env.mon.out_cycles);
            $fdisplay(fd, "out_busy_cycles=%0d",  env.mon.out_busy_cycles);
            $fdisplay(fd, "vld_stall_guard=%0d",  env.mon.vld_stall_guard);
            $fdisplay(fd, "in_errors=%0d",        env.mon.in_errors);
            // ---- per-id severity counts ---------------------------------
            // The runner asserts on ids, not just totals, so that a case can
            // say which diagnostics it accepts and reject every other one.
            if (its_srv != null) begin
                if (its_srv.err_id.first(k)) begin
                    do begin
                        $fdisplay(fd, "err.error.%s=%0d", k, its_srv.err_id[k]);
                    end while (its_srv.err_id.next(k));
                end
                if (its_srv.fat_id.first(k)) begin
                    do begin
                        $fdisplay(fd, "err.fatal.%s=%0d", k, its_srv.fat_id[k]);
                    end while (its_srv.fat_id.next(k));
                end
                $fdisplay(fd, "err_server_total_error=%0d", its_srv.tot_err);
                $fdisplay(fd, "err_server_total_fatal=%0d", its_srv.tot_fat);
            end
            // Functional coverage counters, one line per bin.
            for (int i = 0; i < 5; i++)
                for (int j = 0; j < 5; j++)
                    $fdisplay(fd, "cg.shape.%0d_%0d=%0d", i, j,
                              env.desc_cov.shape_hit[i][j]);
            for (int i = 0; i < 3; i++)
                for (int j = 0; j < 3; j++)
                    $fdisplay(fd, "cg.xform.%0d_%0d=%0d", i, j,
                              env.desc_cov.xform_hit[i][j]);
            for (int i = 1; i <= 2; i++)
                $fdisplay(fd, "cg.lfnst_idx.%0d=%0d", i,
                          env.desc_cov.lfnst_idx_hit[i]);
            for (int i = 0; i < 4; i++)
                $fdisplay(fd, "cg.lfnst_tr_set_idx.%0d=%0d", i,
                          env.desc_cov.lfnst_set_hit[i]);
            for (int i = 0; i < 2; i++)
                $fdisplay(fd, "cg.lfnst_enable.%0d=%0d", i,
                          env.desc_cov.lfnst_enable_hit[i]);
            $fdisplay(fd, "accepted_tus=%0d", env.mon.accept_sequence);
            foreach (env.desc_cov.transform_config_hit[i])
                $fdisplay(fd, "cg.transform_config.%0d=%0d", i, env.desc_cov.transform_config_hit[i]);
            foreach (env.desc_cov.lfnst_config_hit[i])
                $fdisplay(fd, "cg.lfnst_config.%0d=%0d", i, env.desc_cov.lfnst_config_hit[i]);
            foreach (env.mon.sparse_hit[i])
                $fdisplay(fd, "cg.sparse_input.%0d=%0d", i, env.mon.sparse_hit[i]);
            foreach (env.mon.intermediate_clip_hit[i])
                $fdisplay(fd, "cg.intermediate_clip.%0d=%0d", i, env.mon.intermediate_clip_hit[i]);
            foreach (env.mon.lfnst_path_hit[i])
                $fdisplay(fd, "cg.lfnst_path.%0d=%0d", i, env.mon.lfnst_path_hit[i]);
            for (int i = 0; i < 3; i++)
                $fdisplay(fd, "cg.out_rail.%0d=%0d", i,
                          env.out_cov.rail_hit[i]);
            for (int i = 0; i < 2; i++)
                $fdisplay(fd, "cg.clip_signed10.%0d=%0d", i,
                          env.out_cov.clip_hit[i]);
            for (int i = 0; i < 4; i++)
                $fdisplay(fd, "cg.backpressure.%0d=%0d", i,
                          env.out_cov.depth_hit[i]);
            for (int i = 0; i < 2; i++)
                $fdisplay(fd, "cg.stall_overlap.%0d=%0d", i,
                          env.out_cov.overlap_hit[i]);
            foreach (env.mon.fifo_hit[i])
                $fdisplay(fd, "cg.descriptor_fifo.%0d=%0d", i, env.mon.fifo_hit[i]);
            foreach (env.mon.lifecycle_hit[i])
                $fdisplay(fd, "cg.tu_lifecycle.%0d=%0d", i, env.mon.lifecycle_hit[i]);
            foreach (env.mon.dual_slot_hit[i])
                $fdisplay(fd, "cg.dual_slot.%0d=%0d", i, env.mon.dual_slot_hit[i]);
            foreach (env.mon.reset_stage_hit[i])
                $fdisplay(fd, "cg.reset_stage.%0d=%0d", i, env.mon.reset_stage_hit[i]);
            foreach (env.mon.end_arrival_hit[i])
                $fdisplay(fd, "cg.end_arrival.%0d=%0d", i, env.mon.end_arrival_hit[i]);
            foreach (env.mon.end_full_bind_hit[i])
                $fdisplay(fd, "cg.end_full_bind.%0d=%0d", i, env.mon.end_full_bind_hit[i]);
            foreach (env.out_cov.position_depth_hit[i])
                $fdisplay(fd, "cg.output_position_depth.%0d=%0d", i, env.out_cov.position_depth_hit[i]);
            $fdisplay(fd, "end_no_owner=%0d", env.mon.no_end_owner);
            $fclose(fd);
            `uvm_info("ITS_RESULT", $sformatf("result file written: %s", path),
                      UVM_LOW)
        endfunction

        function void report_phase(uvm_phase phase);
            super.report_phase(phase);
            write_result_file();
        endfunction

        // Fault injection for the A5 self-test only: report_phase has already
        // written and closed a complete result file by the time final_phase
        // runs, so this reproduces the one path where a fatal leaves a clean,
        // finished-looking artefact behind.  The regression must judge it FAIL;
        // nothing in normal operation sets the plusarg.
        function void final_phase(uvm_phase phase);
            bit inject;
            super.final_phase(phase);
            if (!$value$plusargs("FATAL_IN_FINAL=%b", inject)) inject = 1'b0;
            if (inject)
                uvm_report_fatal("ITS_INJECTED_FINAL_FATAL",
                                 "injected in final_phase for the A5 self-test");
        endfunction
    endclass

    class its_single_tu_test extends its_base_test;
        `uvm_component_utils(its_single_tu_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_single_tu_sequence seq;
            int unsigned idx;
            phase.raise_objection(this);
            idx = 0;
            void'($value$plusargs("CASE_INDEX=%d", idx));
            seq = its_single_tu_sequence::type_id::create("seq");
            seq.case_index = idx;
            seq.start(env.seqr);
            wait_for_tus(1);
            phase.drop_objection(this);
        endtask
    endclass

    class its_rect_tu_test extends its_base_test;
        `uvm_component_utils(its_rect_tu_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_rect_tu_sequence seq;
            phase.raise_objection(this);
            seq = its_rect_tu_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_for_tus(1);
            phase.drop_objection(this);
        endtask
    endclass

    class its_multi_tu_test extends its_base_test;
        `uvm_component_utils(its_multi_tu_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_multi_tu_sequence seq;
            int unsigned count;
            int unsigned start;
            phase.raise_objection(this);
            count = 8;
            start = 0;
            void'($value$plusargs("TU_COUNT=%d", count));
            void'($value$plusargs("TU_START=%d", start));
            seq = its_multi_tu_sequence::type_id::create("seq");
            seq.count       = count;
            seq.start_index = start;
            seq.start(env.seqr);
            wait_for_tus(count);
            phase.drop_objection(this);
        endtask
    endclass

    class its_illegal_desc_test extends its_base_test;
        `uvm_component_utils(its_illegal_desc_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_illegal_desc_sequence seq;
            phase.raise_objection(this);
            seq = its_illegal_desc_sequence::type_id::create("seq");
            seq.start(env.seqr);
            // The DUT must answer with the sticky protocol error, not silence.
            fork
                begin
                    forever begin
                        @(posedge vif.clk);
                        if (env.sb.protocol_errors > 0) break;
                    end
                end
                begin
                    repeat (50_000) @(posedge vif.clk);
                    `uvm_fatal("ITS_NO_PROTOCOL_ERROR",
                               "illegal descriptor did not raise protocol_error")
                end
            join_any
            disable fork;
            `uvm_info("ITS_NEGATIVE_CONTROL",
                      $sformatf("illegal descriptor detected, protocol_errors=%0d",
                                env.sb.protocol_errors), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass

    class its_sweep_test extends its_base_test;
        `uvm_component_utils(its_sweep_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_full_sweep_sequence seq;
            int unsigned limit;
            int unsigned total;
            phase.raise_objection(this);
            limit = 0;
            void'($value$plusargs("SWEEP_LIMIT=%d", limit));
            total = its_case_db::items.size();
            if (limit != 0 && limit < total) total = limit;
            seq = its_full_sweep_sequence::type_id::create("seq");
            void'($value$plusargs("COEFF_GAP=%d", seq.coefficient_gap));
            seq.limit = limit;
            seq.start(env.seqr);
            wait_for_tus(total, 50_000_000);
            `uvm_info("ITS_SWEEP",
                      $sformatf("sweep done tus=%0d beats=%0d",
                                env.sb.tus_completed, env.sb.beats_seen), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass

    // ------------------------------------------------------------------
    // Negative tests.  Each drives one protocol violation and expects the
    // DUT to flag it; the runner checks the resulting error counts.
    // ------------------------------------------------------------------
    class its_lfnst_xform_test extends its_base_test;
        `uvm_component_utils(its_lfnst_xform_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_lfnst_xform_sequence seq;
            phase.raise_objection(this);
            seq = its_lfnst_xform_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(400);
            phase.drop_objection(this);
        endtask
    endclass

    class its_lfnst_mode3_test extends its_base_test;
        `uvm_component_utils(its_lfnst_mode3_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_lfnst_mode3_sequence seq;
            phase.raise_objection(this);
            seq = its_lfnst_mode3_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(400);
            phase.drop_objection(this);
        endtask
    endclass

    class its_addr_overrun_test extends its_base_test;
        `uvm_component_utils(its_addr_overrun_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_addr_overrun_sequence seq;
            phase.raise_objection(this);
            seq = its_addr_overrun_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(4_000);
            phase.drop_objection(this);
        endtask
    endclass

    class its_stray_end_test extends its_base_test;
        `uvm_component_utils(its_stray_end_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_stray_end_sequence seq;
            phase.raise_objection(this);
            seq = its_stray_end_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(400);
            phase.drop_objection(this);
        endtask
    endclass

    class its_no_end_test extends its_base_test;
        `uvm_component_utils(its_no_end_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_no_end_sequence seq;
            phase.raise_objection(this);
            seq = its_no_end_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(6_000);
            phase.drop_objection(this);
        endtask
    endclass

    class its_short_beats_test extends its_base_test;
        `uvm_component_utils(its_short_beats_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_short_beats_sequence seq;
            phase.raise_objection(this);
            seq = its_short_beats_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(6_000);
            phase.drop_objection(this);
        endtask
    endclass

    // Reset in the middle of streaming beats, then a clean TU.
    class its_b3_reset_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_b3_reset_sequence)
        int stage_id;

        function new(string name = "its_b3_reset_sequence");
            super.new(name);
        endfunction

        task submit(its_tu_item item);
            start_item(item);
            finish_item(item);
        endtask

        task body();
            its_tu_item old_tu, queued_tu, ready_tu, marker, recovery;
            bit slot1 = $test$plusargs("FINAL_SLOT1");
            old_tu = new("aborted_old_tu");
            old_tu.case_desc = stage_id == 2 ? 22'h100204 : 22'h000204;
            old_tu.tag = "aborted_old_tu";
            old_tu.beat_count = 4;
            old_tu.input_count = 1;
            old_tu.input_addr[0] = 0;
            old_tu.input_value[0] = 512;
            old_tu.skip_end = stage_id == 0;
            for (int i=0; i<4; i++) old_tu.expected[i] = {4{10'sd16}};
            submit(old_tu);
            if (stage_id == 7) begin
                ready_tu = new("aborted_ready_tu");
                ready_tu.case_desc = 22'h000404;
                ready_tu.tag = "aborted_ready_tu";
                ready_tu.beat_count = 8;
                ready_tu.zero_golden = 1;
                if (slot1) begin
                    ready_tu.input_count = 1;
                    ready_tu.input_addr[0] = 0;
                    ready_tu.input_value[0] = 512;
                end
                submit(ready_tu);
            end
            if (stage_id inside {0,7}) begin
                queued_tu = new("aborted_queued_tu");
                queued_tu.case_desc = 22'h000804;
                queued_tu.tag = "aborted_queued_tu";
                queued_tu.beat_count = 16;
                queued_tu.b3_op = stage_id == 7 ? B3_QUEUE_ENDED : B3_QUEUE;
                submit(queued_tu);
            end
            marker = new("b3_reset_marker");
            marker.trigger_reset = 1;
            submit(marker);
            recovery = new("post_reset_zero_tu");
            recovery.case_desc = 22'h000204;
            recovery.tag = "post_reset_zero_tu";
            recovery.beat_count = 4;
            recovery.zero_golden = 1;
            submit(recovery);
            if (slot1) begin
                recovery = new("post_reset_slot1_zero");
                recovery.case_desc = 22'h000404;
                recovery.tag = "post_reset_slot1_zero";
                recovery.beat_count = 8;
                recovery.zero_golden = 1;
                submit(recovery);
            end
        endtask
    endclass

    class its_b3_reset_test extends its_base_test;
        `uvm_component_utils(its_b3_reset_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_b3_reset_sequence seq;
            int target;
            phase.raise_objection(this);
            if (!$value$plusargs("B3_RESET_STAGE=%d",target) || !(target inside {0,2,5,7}))
                `uvm_fatal("ITS_B3_RESET", "invalid reset target")
            seq = its_b3_reset_sequence::type_id::create("seq");
            seq.stage_id = target;
            seq.start(env.seqr);
            wait_for_tus($test$plusargs("FINAL_SLOT1") ? 2 : 1, 50000);
            wait_cycles(8);
            if (!vif.b3_reset_verified)
                `uvm_fatal("ITS_B3_RESET", "independent reset checks did not finish")
            phase.drop_objection(this);
        endtask
    endclass

    class its_reset_test extends its_base_test;
        `uvm_component_utils(its_reset_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_reset_sequence seq;
            phase.raise_objection(this);
            seq = its_reset_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_for_tus(1, 400_000);
            wait_cycles(200);
            phase.drop_objection(this);
        endtask
    endclass

    // Constrained random run.  The seed is reported so a failure can be
    // replayed with -sv_seed.
    class its_random_test extends its_base_test;
        `uvm_component_utils(its_random_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_random_sequence seq;
            phase.raise_objection(this);
            seq = its_random_sequence::type_id::create("seq");
            if (!seq.randomize())
                `uvm_fatal("ITS_RAND", "sequence randomization failed")
            seq.pre_randomized = 1'b1;
            seq.print();
            seq.start(env.seqr);
            wait_for_tus(seq.n_tu, 600_000);
            `uvm_info("ITS_RAND",
                      $sformatf("random run done tus=%0d of %0d",
                                env.sb.tus_completed, seq.n_tu), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass

    // Virtual sequence test: two agents, two sequencers, one coordinator.
    class its_vseq_test extends its_base_test;
        `uvm_component_utils(its_vseq_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_vseq_stress vseq;
            int unsigned    n;
            n = 12;
            void'($value$plusargs("VSEQ_TUS=%d", n));
            phase.raise_objection(this);
            vseq = its_vseq_stress::type_id::create("vseq");
            vseq.tu_count = n;
            vseq.start(env.vseqr);
            wait_for_tus(n, 900_000);
            `uvm_info("ITS_VSEQ",
                      $sformatf("vseq complete tus=%0d beats=%0d overlap=%0d",
                                env.sb.tus_completed, env.sb.beats_seen,
                                env.sb.overlap_admissions), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass

    // Directed case: a reset asserted inside an active finite window.
    //
    // The reset is placed on the cycle after the target window's first deep
    // stall, so the pin is low when it arrives and the release cycle is the one
    // that shows whether hold was cleared.  The window must then run its
    // remaining cycles and be acknowledged exactly once.
    //
    // No TU is driven.  The subject here is the grant driver's reset contract,
    // and a reset timed to a profile cycle cannot be aligned to an item
    // boundary: with a TU in flight the reset lands between descriptor and
    // beats, the DUT legitimately drops the transaction and stops asserting
    // it_data_in_req, and the pin record then has a second possible explanation.
    // Keeping the DUT idle makes the waveform the only evidence in play.
    class its_grant_reset_test extends its_base_test;
        `uvm_component_utils(its_grant_reset_test)

        int unsigned reset_cycles = 4;
        int unsigned seg_a_cycles = 100;
        int unsigned seg_b_cycles = 100;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_grant_reset_sequence prof;
            void'($value$plusargs("RESET_CYCLES=%d", reset_cycles));
            void'($value$plusargs("GRANT_SEG_A=%d", seg_a_cycles));
            void'($value$plusargs("GRANT_SEG_B=%d", seg_b_cycles));
            phase.raise_objection(this);
            fork
                begin
                    prof = its_grant_reset_sequence::type_id::create("prof");
                    prof.seg_a_cycles = seg_a_cycles;
                    prof.seg_b_cycles = seg_b_cycles;
                    prof.start(env.grant_seqr);
                end
                begin : reset_at_deep
                    // Sampling on the rising edge, where the tap has settled.
                    // Reading it on the falling edge races the grant driver's
                    // own update on that edge, and the reset then lands one
                    // cycle late - exactly the defect this case exists to catch.
                    forever begin
                        @(posedge vif.clk);
                        if (vif.dbg_grant_run && vif.dbg_grant_deep == 32 &&
                            (vif.dbg_grant_cyc % 32) == 0) break;
                    end
                    // The DUT has just sampled the deep stall; the reset starts
                    // on the next falling edge.
                    env.drv.do_reset_exact(reset_cycles);
                end
            join
            wait_cycles(8);
            `uvm_info("ITS_GRANT_RST",
                      $sformatf("directed reset done reset=%0d seg_a=%0d seg_b=%0d",
                                reset_cycles, seg_a_cycles, seg_b_cycles), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass

    // Directed case: the length of the deep stall, measured on the pin at both
    // ends of the legal range and twice in between.
    //
    // The criteria are positions, not lengths found in the recording: for each
    // agreed trigger the cycle before must be high, the stall must be exactly
    // deep_len cycles low, and the cycle after must be high again.  A window
    // that drops its second stall is then still a failure, which "at least one
    // stall per window" would have missed.
    //
    // Like the reset case this drives no TU: the subject is the grant driver's
    // stall width, and traffic could only add a second explanation.
    class its_grant_deep_len_test extends its_base_test;
        `uvm_component_utils(its_grant_deep_len_test)

        int unsigned window_cycles = 100;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_grant_deep_len_sequence prof;
            void'($value$plusargs("GRANT_SEG_B=%d", window_cycles));
            phase.raise_objection(this);
            prof = its_grant_deep_len_sequence::type_id::create("prof");
            prof.window_cycles = window_cycles;
            prof.start(env.grant_seqr);
            wait_cycles(8);
            `uvm_info("ITS_GRANT_DL",
                      $sformatf("deep_len script done windows=4 x %0d edges",
                                window_cycles), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass

    // Directed negative case: the driver refuses duration_cycles=0 by name, the
    // refusal leaves no trace on the pin, and the next window still runs.
    //
    // Three behaviours, separated so that one cannot cover for another: exactly
    // one ITS_GRANT_DUR report, a guard stretch as long as the injected gap, and
    // a second window whose first edge, executed count and completion time all
    // match the contract.  The last one is what catches "the right error was
    // reported, but the driver then stalled or poisoned the next profile".
    class its_grant_dur_test extends its_base_test;
        `uvm_component_utils(its_grant_dur_test)

        int unsigned guard_cycles = 20;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_grant_dur_sequence prof;
            void'($value$plusargs("DUR_GUARD_CYCLES=%d", guard_cycles));
            phase.raise_objection(this);
            prof = its_grant_dur_sequence::type_id::create("prof");
            prof.vif          = vif;
            prof.guard_cycles = guard_cycles;
            prof.start(env.grant_seqr);
            wait_cycles(8);
            `uvm_info("ITS_GRANT_DUR_CASE",
                      $sformatf("duration rejection done guard_cycles=%0d",
                                guard_cycles), UVM_LOW)
            phase.drop_objection(this);
        endtask
    endclass

    class its_vseq_tail_test extends its_base_test;
        `uvm_component_utils(its_vseq_tail_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_vseq_tail_stress seq;
            int unsigned stall;
            stall = 600;
            void'($value$plusargs("TAIL_STALL=%d", stall));
            phase.raise_objection(this);
            seq = its_vseq_tail_stress::type_id::create("seq");
            seq.stall_cycles = stall;
            seq.start(env.vseqr);
            wait_cycles(6_000);
            phase.drop_objection(this);
        endtask
    endclass

    class its_zero_data_test extends its_base_test;
        `uvm_component_utils(its_zero_data_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_zero_data_sequence seq;
            int unsigned mode;
            mode = 2;
            void'($value$plusargs("SPARSE_MODE=%d", mode));
            phase.raise_objection(this);
            seq = its_zero_data_sequence::type_id::create("seq");
            seq.mode = mode;
            seq.start(env.seqr);
            wait_cycles(8_000);
            phase.drop_objection(this);
        endtask
    endclass

    class its_desc_flood_test extends its_base_test;
        `uvm_component_utils(its_desc_flood_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_desc_flood_sequence seq;
            phase.raise_objection(this);
            seq = its_desc_flood_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(8_000);
            phase.drop_objection(this);
        endtask
    endclass

    // Same queue ownership, but the end has to be parked instead of handed over
    // on the bind edge.
    //
    // The head TU closes its end inside the scrub window, so the slot retires as
    // zero-data while still holding scrub_active.  At that moment the queued TU
    // is the only owner left, and bind_event is blocked by the active scrub, so
    // the end cannot be popped straight into a slot: the wrapper has to store it
    // in end_seen_desc[] (end_to_queue_store).  The second TU then binds later
    // and inherits the stored end.
    class its_queued_end_store_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_queued_end_store_sequence)

        int unsigned pick = 0;

        function new(string name = "its_queued_end_store_sequence");
            super.new(name);
        endfunction

        task body();
            its_tu_item req;
            its_tu_item tail;
            int unsigned cand;

            if (its_case_db::items.size() == 0)
                `uvm_fatal("ITS_SEQ", "case database is empty")

            cand = pick;
            if (cand >= its_case_db::items.size()) cand = 0;

            req = its_tu_item::new("queued_end_store");
            req.copy(its_case_db::items[cand]);
            req.tag         = "queued_end_store";
            req.input_count = 0;
            req.desc_burst  = 2;
            req.sparse_mode = 2;      // end inside the scrub window
            req.zero_golden = 1'b1;   // such a TU retires with zero data
            start_item(req);
            finish_item(req);

            tail = its_tu_item::new("queued_end_store_tail");
            tail.copy(its_case_db::items[cand]);
            tail.tag             = "queued_end_store_tail";
            tail.input_count     = 0;
            tail.desc_burst      = 1;
            tail.end_only_queued = 1'b1;
            start_item(tail);
            finish_item(tail);
        endtask
    endclass

    class its_queued_end_test extends its_base_test;
        `uvm_component_utils(its_queued_end_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_queued_end_sequence seq;
            phase.raise_objection(this);
            seq = its_queued_end_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(8_000);
            phase.drop_objection(this);
        endtask
    endclass

    class its_queued_end_store_test extends its_base_test;
        `uvm_component_utils(its_queued_end_store_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_queued_end_store_sequence seq;
            phase.raise_objection(this);
            seq = its_queued_end_store_sequence::type_id::create("seq");
            seq.start(env.seqr);
            wait_cycles(8_000);
            phase.drop_objection(this);
        endtask
    endclass

    class its_full_queue_sequence extends uvm_sequence #(its_tu_item);
        `uvm_object_utils(its_full_queue_sequence)
        bit end_to_second;
        bit store_without_bind;

        function new(string name = "its_full_queue_sequence");
            super.new(name);
        endfunction

        task issue(input string tag, input int height, input int dc,
                   input logic signed [9:0] sample, input b3_queue_op_e operation);
            its_tu_item item = new(tag);
            item.tag = tag;
            item.case_desc = {8'b0, 7'(height), 7'd4};
            item.beat_count = height;
            item.input_count = dc == 0 ? 0 : 1;
            item.input_addr[0] = 0;
            item.input_value[0] = dc;
            item.b3_op = operation;
            for (int i = 0; i < height; i++) item.expected[i] = {4{sample}};
            start_item(item);
            finish_item(item);
        endtask

        task body();
            // Distinct lengths distinguish every zero TU in the ordered output.
            issue("A_stalled",     4, 0, 0, B3_NORMAL);
            issue("B_ready",       8, 0, 0, B3_NORMAL);
            issue("C_old_head",   16, 0, 0, end_to_second ? B3_QUEUE_ENDED : B3_QUEUE);
            issue("D_old_second", 32, 0, end_to_second ? 10'sd0 : 10'sd16, B3_QUEUE);
            if (store_without_bind) begin
                issue("D_queue_end",       32, 0, 0, B3_STORE_SECOND);
                // The next push uses C's cell. The following push reuses D's cell.
                issue("E_first_new",       4, 0, 10'sd16, B3_REUSE_SECOND);
                issue("F_reuses_D_cell",  64, 0, -10'sd16, B3_QUEUE);
                issue("E_end",            4, 512, 10'sd16, B3_FILL);
            end else begin
                issue("E_new_tail",   64, 0, -10'sd16, B3_REPLACE);
            end
            if (!end_to_second) issue("D_end", 32, 512, 10'sd16, B3_FILL);
            issue("last_end", 64, -512, -10'sd16, B3_FILL);
        endtask
    endclass

    class its_full_queue_test extends its_base_test;
        `uvm_component_utils(its_full_queue_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_full_queue_sequence seq;
            int scenario;
            phase.raise_objection(this);
            if ($test$plusargs("B3_C13")) scenario = 3;
            else if (!$value$plusargs("B3_FULL_BIND=%d", scenario) || !(scenario inside {1,2}))
                `uvm_fatal("ITS_B3_STIM", "select B3_FULL_BIND=1 (S01) or 2 (S02)")
            seq = its_full_queue_sequence::type_id::create("seq");
            seq.end_to_second = scenario inside {2,3};
            seq.store_without_bind = scenario == 3;
            seq.start(env.seqr);
            wait_for_tus(scenario == 3 ? 6 : 5, 50000);
            wait_cycles(4);
            if (scenario == 3 && (!vif.b3_c13_second_bound || !vif.b3_c13_new_open))
                `uvm_fatal("ITS_B3_WITNESS", "C13 store, bind and reused-cell checks did not complete")
            if (scenario != 3 && vif.b3_checked_replacements != 1)
                `uvm_fatal("ITS_B3_WITNESS", "full-queue replacement was not verified exactly once")
            phase.drop_objection(this);
        endtask
    endclass

    class its_wrong_golden_test extends its_base_test;
        `uvm_component_utils(its_wrong_golden_test)

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction

        task run_phase(uvm_phase phase);
            its_single_tu_sequence seq;
            phase.raise_objection(this);
            seq = its_single_tu_sequence::type_id::create("seq");
            seq.case_index = 0;
            seq.start(env.seqr);
            wait_for_tus(1);
            // This test is SUPPOSED to fail its data comparison; the runner
            // checks that the mismatch was reported.
            phase.drop_objection(this);
        endtask
    endclass

endpackage

`endif