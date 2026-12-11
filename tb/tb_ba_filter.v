// tb_ba_filter.v - drives the filter with events from the Python golden model and checks
// every pass/fail decision against it (bit-exact). Also checks bypass mode.
// Vectors: python3 host/make_test_vectors.py
`timescale 1ns/1ps
`default_nettype none
`include "vectors/counts.vh"
module tb_ba_filter;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg  enable = 1;
    reg  in_valid = 0; wire in_ready;
    reg  [30:0] ev = 0;
    wire out_valid; wire [6:0] ox, oy; wire op; wire [15:0] ot;
    wire init_done, decision, decision_pass;

    ba_filter #(.XW(7), .YW(7), .TW(16), .W(128), .H(128)) dut (
        .clk(clk), .rst(rst), .enable(enable), .dt(16'd5000),
        .in_valid(in_valid), .in_ready(in_ready),
        .in_x(ev[22:16]), .in_y(ev[29:23]), .in_p(ev[30]), .in_t(ev[15:0]),
        .out_valid(out_valid), .out_ready(1'b1), .out_x(ox), .out_y(oy), .out_p(op), .out_t(ot),
        .init_done(init_done), .decision(decision), .decision_pass(decision_pass));

    reg [30:0] events   [0:`N_BA_EVENTS-1];
    reg        expected [0:`N_BA_EVENTS-1];
    integer i, ndec = 0, npass = 0, nout = 0, errors = 0;
    integer t_start, t_end;

    always @(posedge clk) begin
        if (decision) begin
            if (enable && decision_pass !== expected[ndec]) begin
                errors = errors + 1;
                if (errors < 10) $display("MISMATCH event %0d (%h): hw=%b model=%b", ndec, events[ndec], decision_pass, expected[ndec]);
            end
            if (decision_pass) npass = npass + 1;
            ndec = ndec + 1;
        end
        if (out_valid) nout = nout + 1;
    end

    initial begin
        $timeformat(-6, 1, " us", 10);
        $readmemh("vectors/ba_in.hex", events);
        $readmemh("vectors/ba_expected.hex", expected);
        repeat (5) @(posedge clk); rst = 0;
        wait (init_done);
        $display("map cleared after %0t", $time);
        @(posedge clk);
        t_start = $time;
        for (i = 0; i < `N_BA_EVENTS; i = i + 1) begin
            ev <= events[i]; in_valid <= 1;
            @(posedge clk); while (!in_ready) @(posedge clk);
            in_valid <= 0;
            @(posedge clk);
        end
        repeat (20) @(posedge clk);
        t_end = $time;
        if (ndec == `N_BA_EVENTS && errors == 0 && nout == npass)
            $display("PASS tb_ba_filter: %0d events, %0d passed, bit-exact with golden model (%0d cycles/event)",
                     ndec, npass, (t_end - t_start) / 10 / `N_BA_EVENTS);
        else
            $display("FAIL tb_ba_filter: decisions %0d/%0d, %0d mismatches, out %0d vs pass %0d",
                     ndec, `N_BA_EVENTS, errors, nout, npass);

        // bypass mode: every event must come out
        enable = 0; ndec = 0; npass = 0;
        for (i = 0; i < 100; i = i + 1) begin
            ev <= events[i]; in_valid <= 1;
            @(posedge clk); while (!in_ready) @(posedge clk);
            in_valid <= 0;
        end
        repeat (5) @(posedge clk);
        if (npass == 100) $display("PASS tb_ba_filter bypass: 100/100 passed");
        else              $display("FAIL tb_ba_filter bypass: %0d/100 passed", npass);
        $finish;
    end
endmodule
