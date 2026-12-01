`timescale 1ns/1ps
module its_kernel_phase_checks_selftest_tb;
    localparam logic [3:0] IDLE=0, VS=1, VF=2, VD=3, VW=4,
                           HS=5, HF=6, HD=7, HW=8;
    logic clk = 0;
    always #1 clk = ~clk;

    logic rst_n=0, running=0, lfnst_running=0, kernel_busy=0, lfnst_busy=0;
    logic admit=0, admit_lfnst=0, lfnst_done=0;
    logic [3:0] phase=IDLE;
    logic [6:0] width=4, height=4;
    logic start=0, start_sent=0, start_accept=0;
    logic accept_last=0, commit_last=0, vector_done=0;
    logic kernel_done=0, output_done=0;
    string scenario;

    its_kernel_phase_checks checks (.*);

    // Called on a falling edge. All updates settle before the checker samples.
    task automatic run_vector(input logic [3:0] start_phase, feed_phase, drain_phase,
                              input bit corrupt_token);
        phase = start_phase;
        start = 1;
        start_accept = 1;
        accept_last = !corrupt_token;
        @(negedge clk);
        start = 0;
        start_accept = 0;
        accept_last = 0;
        start_sent = 1;
        commit_last = !corrupt_token;
        @(negedge clk);
        phase = feed_phase;
        commit_last = 0;
        vector_done = 1;
        if (corrupt_token)
            $display("CHECKER_INJECT phase=FEED vector_done=1 prior_last_commit=0");
        @(negedge clk);
        phase = drain_phase;
        start_sent = 0;
        vector_done = 0;
        kernel_done = 1;
        @(negedge clk);
        kernel_done = 0;
    endtask

    initial begin
        if (!$value$plusargs("CASE=%s", scenario))
            $fatal(1, "CHECKER_FIXTURE missing CASE");
        repeat (2) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        $display("CHECKER_SELFTEST_BEGIN %s", scenario);
        case (scenario)
            "idle_run": begin
                $display("CHECKER_INJECT phase=V_START running=0");
                phase = VS;
            end
            "lfnst_overlap": begin
                $display("CHECKER_INJECT phase=V_START running=1 lfnst_running=1");
                phase = VS;
                running = 1;
                lfnst_running = 1;
            end
            "skip_feed": begin
                running = 1;
                phase = VS;
                @(negedge clk);
                $display("CHECKER_INJECT from=V_START to=V_DRAIN");
                phase = VD;
            end
            "legal", "early_token": begin
                admit = 1;
                @(negedge clk);
                admit = 0;
                running = 1;
                run_vector(VS, VF, VD, scenario == "early_token");
                phase = VW;
                @(negedge clk);
                run_vector(HS, HF, HD, 0);
                phase = HW;
                @(negedge clk);
                running = 0;
                phase = IDLE;
                output_done = 1;
                @(negedge clk);
                output_done = 0;
            end
            default: $fatal(1, "CHECKER_FIXTURE unknown CASE=%s", scenario);
        endcase
        @(negedge clk);
        $display("CHECKER_SELFTEST_COMPLETE %s", scenario);
        $finish;
    end

    initial begin
        #100;
        $fatal(1, "CHECKER_FIXTURE watchdog");
    end
endmodule
