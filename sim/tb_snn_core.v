// tb_snn_core.v - drives the SNN alone with binary input spikes and compares every score of every
// step with the integer model (apps/<app>/expected.csv).
`timescale 1ns / 1ps
`default_nettype none
`include "config.vh"
module tb_snn_core;
    reg clk = 0; always #5 clk = ~clk;
    reg rst = 1, start = 0;
    reg [127:0] spk [0:8191]; reg [127:0] cur;
    wire idle, done, clr; wire [6:0] sa; reg [3:0] cnt; wire [15:0] cyc, score; wire [7:0] hs; reg [2:0] sel = 0;
    always @(posedge clk) cnt <= cur[sa] ? `APP_BIN_THR_SIM : `APP_BIN_THR_SIM - 1;
    snn_core #(.LOG2_H(`APP_LOG2_HIDDEN), .N_OUT(`APP_N_CLASSES)) dut (
        .clk(clk), .rst(rst), .bin_thr(4'd`APP_BIN_THR_SIM), .vth(16'd`APP_VTH_SIM),
        .ku1(3'd`APP_KU1_SIM), .kv1(3'd`APP_KV1_SIM), .ku2(3'd`APP_KU2_SIM), .kv2(3'd`APP_KV2_SIM),
        .start(start), .idle(idle), .done(done), .cycles(cyc), .hidden_spikes(hs),
        .scan_addr(sa), .scan_count(cnt), .scan_clear(clr), .score_sel(sel), .score(score));

    integer f, r, n = 0, k, err = 0, st, lab, win, dec, ev, ehs, es, cmax = 0, csum = 0;
    reg [1023:0] line;
    initial begin
        $readmemb("work/app/input_spikes.bin.txt", spk);
        f = $fopen("work/app/expected.csv", "r"); r = $fgets(line, f);
        repeat (4) @(posedge clk); rst <= 0;
        r = $fscanf(f, "%d,%d,%d,%d,%d,%d", st, lab, win, dec, ev, ehs);
        while (r == 6) begin
            wait (idle); @(posedge clk); cur <= spk[n]; start <= 1; @(posedge clk); start <= 0;
            @(posedge done); @(negedge clk);
            if (hs !== ehs[7:0]) begin err = err + 1; $display("MISMATCH step %0d: %0d hidden spikes, expected %0d", n, hs, ehs); end
            for (k = 0; k < `APP_N_CLASSES; k = k + 1) begin
                r = $fscanf(f, ",%d", es); sel = k; #1;
                if ($signed(score) !== es) begin
                    err = err + 1;
                    if (err < 10) $display("MISMATCH step %0d class %0d: %0d expected %0d", n, k, $signed(score), es);
                end
            end
            csum = csum + cyc; if (cyc > cmax) cmax = cyc;
            n = n + 1;
            r = $fscanf(f, "%d,%d,%d,%d,%d,%d", st, lab, win, dec, ev, ehs);
        end
        if (err == 0 && n > 0) $display("PASS tb_snn_core: %0d steps x %0d scores bit-exact, %0d cycles/step mean, %0d max", n, `APP_N_CLASSES, csum / n, cmax);
        else $display("FAIL tb_snn_core: %0d mismatches in %0d steps", err, n);
        $finish;
    end
endmodule
