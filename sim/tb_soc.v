// tb_soc.v - the whole system: event packets in over UART -> filter -> SNN -> SERV running the
// real firmware -> result packets out over UART. Every packet is checked against expected.csv
// and logged to sim_out/sim_results.csv; SNN activity goes to sim_out/snn_activity.csv.
//   +steps=N   stop after N time steps (default: all)
//   -DGATE_LEVEL  test the Yosys iCE40 netlist instead of the RTL (make psimulate)
`timescale 1ns / 1ps
`default_nettype none
`include "config.vh"
`ifdef GATE_LEVEL
 `define OUT(f) {"sim_out/gate_", f}
`else
 `define OUT(f) {"sim_out/", f}
`endif
module tb_soc;
    localparam integer CLK_FREQ = 24_000_000, BAUD = 2_000_000, C = `APP_N_CLASSES, PKT = 8 + 2 * C;
`ifndef MAP
 `define MAP "SPRAM"
`endif
    reg clk = 0; always #20.833 clk = ~clk;
    reg rst = 1;
    wire to_fpga, from_fpga, ack, ovf, busy; wire [7:0] led;
`ifdef GATE_LEVEL                       // synthesised netlist: parameters are already applied
    dvs_soc dut (
`else
    dvs_soc #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD), .MAP_IMPL(`MAP), .LOG2_H(`APP_LOG2_HIDDEN), .N_OUT(C)) dut (
`endif
        .clk(clk), .rst(rst), .rx(to_fpga), .tx(from_fpga), .aer_addr(15'd0), .aer_req(1'b1), .aer_ack(ack),
        .led(led), .overflow(ovf), .snn_busy(busy));

    reg [7:0] hb = 0; reg hv = 0; wire hr;
    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) pc_tx (.clk(clk), .rst(1'b0), .data(hb), .valid(hv), .ready(hr), .tx(to_fpga));
    wire [7:0] rb; wire rv, rf;
    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) pc_rx (.clk(clk), .rst(1'b0), .rx(from_fpga), .data(rb), .valid(rv), .frame_err(rf));

    // ---- SNN activity: start cycle and duration of every step
    integer act, cyc = 0, t0 = 0, busy_total = 0; reg busy_d = 0, skip_first = 1;
    initial begin act = $fopen(`OUT("snn_activity.csv"), "w"); $fwrite(act, "start_cycle,cycles\n"); end
    always @(posedge clk) if (!rst) begin
        cyc <= cyc + 1; busy_d <= busy;
        if (busy && !busy_d) t0 <= cyc;
        if (!busy && busy_d) skip_first <= 0;             // the first busy period is the state clear
        if (!busy && busy_d && !skip_first) begin
            $fwrite(act, "%0d,%0d\n", t0, cyc - t0); busy_total <= busy_total + cyc - t0;
        end
    end

    // ---- result packets
    integer fe, fo, r, k, n = 0, err = 0, idx = 0, limit = 1 << 30, st, lab, win, dec, ev, hs, es, total = 0;
    reg [1023:0] line; reg [7:0] p [0:63]; reg [7:0] x; reg finished = 0;
    reg signed [15:0] sc;
    task check; begin
        r = $fscanf(fe, "%d,%d,%d,%d,%d,%d", st, lab, win, dec, ev, hs);
        if (r != 6) begin err = err + 1; $display("MISMATCH: unexpected extra packet"); end
        else begin
            if (p[0] !== 8'hA5 || x !== 8'h00 || p[1] !== n[7:0] || p[2] !== win[7:0] || p[3] !== dec[7:0]
                || {p[4], p[5]} !== ev[15:0] || p[6] !== hs[7:0]) begin
                err = err + 1; $display("MISMATCH step %0d header %h %h %h %h %h%h %h", n, p[0], p[1], p[2], p[3], p[4], p[5], p[6]);
            end
            $fwrite(fo, "%0d,%0d,%0d,%0d,%0d", n, p[2], p[3], {p[4], p[5]}, p[6]);
            for (k = 0; k < C; k = k + 1) begin
                r = $fscanf(fe, ",%d", es); sc = {p[7 + 2*k], p[8 + 2*k]};
                $fwrite(fo, ",%0d", sc);
                if (sc !== es) begin err = err + 1; if (err < 10) $display("MISMATCH step %0d class %0d: %0d expected %0d", n, k, sc, es); end
            end
            $fwrite(fo, "\n");
        end
        n = n + 1;
        if (n >= total || n >= limit) finished = 1;
    end endtask
    always @(posedge clk) if (rv && !finished) begin
        x = (idx == 0) ? rb : x ^ rb;
        p[idx] = rb;
        if (idx == PKT - 1) begin idx = 0; check; end else idx = idx + 1;
    end

    // ---- stimulus: 2 Mbaud, no gaps
    integer fi, b;
    initial begin
        if (!$value$plusargs("steps=%d", limit)) limit = 1 << 30;
        fe = $fopen("work/app/expected.csv", "r"); r = $fgets(line, fe);
        while ($fgets(line, fe)) total = total + 1;
        $fclose(fe); fe = $fopen("work/app/expected.csv", "r"); r = $fgets(line, fe);
        fo = $fopen(`OUT("sim_results.csv"), "w"); $fwrite(fo, "step,winner,decision,events,hidden_spikes");
        for (k = 0; k < C; k = k + 1) $fwrite(fo, ",score%0d", k);
        $fwrite(fo, "\n");
        repeat (20) @(posedge clk); rst = 0;
        wait (led[7]);                                  // firmware finished its set-up
        $display("firmware ready after %0d cycles", cyc);
        fi = $fopen("work/app/input_events.hex", "r");
        r = $fscanf(fi, "%h", b);
        while (r == 1 && !finished) begin
            @(posedge clk); while (!hr) @(posedge clk);
            hb <= b[7:0]; hv <= 1; @(posedge clk); hv <= 0; @(posedge clk);
            r = $fscanf(fi, "%h", b);
        end
        for (k = 0; k < 200000 && !finished; k = k + 1) @(posedge clk);
        if (finished && err == 0 && !ovf)
            $display("PASS tb_soc: %0d steps bit-exact through UART + RISC-V, no FIFO overflow, SNN busy %0d of %0d cycles", n, busy_total, cyc);
        else $display("FAIL tb_soc: %0d of %0d steps, %0d mismatches, overflow=%b", n, total, err, ovf);
        $finish;
    end
endmodule
