// snn_core.v - event-driven two-layer spiking neural network, one synapse per clock.
//
//   layer 0: 128 inputs  -> 2^LOG2_H hidden CUBA leaky integrate-and-fire neurons
//   layer 1: hidden      -> N_OUT non-spiking integrators; their V is the class score
//
//   U += w                                   for every input that spiked (skipped otherwise)
//   V  = V - (V >>> kv) + U                  hidden: if V >= vth then spike, V = 0
//   U  = U - (U >>> ku)
//
// U, V: 16-bit, saturating. Weights: int8 in block RAM. Bit-exact with python/snn_model.py.
// Cycles per step = 128*2 + spikes_in*(2^LOG2_H + 1) + 3*2^LOG2_H + ... (about 1000 at 24 MHz = 40 us)
`timescale 1ns / 1ps
`default_nettype none
module snn_core #(
    parameter integer LOG2_H  = 5,
    parameter integer N_OUT   = 6,                 // 2..8
    parameter         WEIGHTS = "work/app/weights.hex"
) (
    input  wire        clk,
    input  wire        rst,
    // configuration (written by the RISC-V core)
    input  wire [3:0]  bin_thr,
    input  wire [15:0] vth,
    input  wire [2:0]  ku1, kv1, ku2, kv2,
    // time step
    input  wire        start,
    output wire        idle,
    output reg         done,                       // 1-cycle pulse, scores valid
    output reg  [15:0] cycles,                     // clocks spent on the last step
    output reg  [7:0]  hidden_spikes,              // hidden spikes in the last step
    // input spike counts
    output wire [6:0]  scan_addr,
    input  wire [3:0]  scan_count,
    output wire        scan_clear,
    // class scores
    input  wire [2:0]  score_sel,
    output wire [15:0] score
);
    localparam integer H  = 1 << LOG2_H;
    localparam integer WD = 128 * H + 8 * H;
    localparam integer WA = LOG2_H + 8;            // layer bit on top: L0 {0,i,j}, L1 {1,0..,i,j[2:0]}
    localparam integer SA = LOG2_H + 1;

    localparam [2:0] S_CLR = 3'd0, S_IDLE = 3'd1, S_SCAN = 3'd2, S_CHECK = 3'd3, S_INT = 3'd4,
                     S_N0  = 3'd5, S_N1   = 3'd6, S_N2   = 3'd7;
    reg [2:0]        state = S_CLR;
    reg              layer = 1'b0;
    reg [6:0]        i     = 7'd0;                 // presynaptic index
    reg [LOG2_H-1:0] j     = {LOG2_H{1'b0}};       // postsynaptic index
    reg [SA-1:0]     clr   = {SA{1'b0}};
    reg [H-1:0]      hid   = {H{1'b0}};            // hidden spikes of this step

    // ---------------- weights ----------------
    reg signed [7:0] wmem [0:WD-1];
    initial $readmemh(WEIGHTS, wmem);
    reg signed [7:0] w = 8'sd0;
    wire [WA-1:0] waddr = layer ? ((1 << (WA-1)) | {i[LOG2_H-1:0], j[2:0]}) : {1'b0, i, j};
    always @(posedge clk) w <= wmem[waddr];

    // ---------------- neuron state ----------------
    reg signed [15:0] umem [0:2*H-1], vmem [0:2*H-1];
    reg signed [15:0] u = 16'sd0, v = 16'sd0;
    wire [SA-1:0] raddr = {layer, j};
    reg  [SA-1:0] raddr_d = {SA{1'b0}};
    reg           int_we = 1'b0;                   // second half of an integrate cycle
    always @(posedge clk) begin raddr_d <= raddr; u <= umem[raddr]; v <= vmem[raddr]; end

    function signed [15:0] sat18(input signed [17:0] x);
        sat18 = (x > 18'sd32767) ? 16'sd32767 : (x < -18'sd32768) ? -16'sd32768 : x[15:0];
    endfunction

    wire signed [17:0] u_sum  = {{2{u[15]}}, u} + {{10{w[7]}}, w};
    wire [2:0] ku = layer ? ku2 : ku1;
    wire [2:0] kv = layer ? kv2 : kv1;
    wire signed [15:0] v_leak = v >>> kv;
    wire signed [15:0] u_leak = u >>> ku;
    wire signed [17:0] v_sum  = {{2{v[15]}}, v} - {{2{v_leak[15]}}, v_leak} + {{2{u[15]}}, u};
    reg  signed [15:0] v_new = 16'sd0, u_new = 16'sd0;
    wire               fire  = !layer && (v_new >= $signed(vth));

    wire          st_clr = (state == S_CLR);
    wire          uwe    = st_clr | int_we | (state == S_N2);
    wire          vwe    = st_clr | (state == S_N2);
    wire [SA-1:0] uwa    = st_clr ? clr : int_we ? raddr_d : raddr;
    wire [SA-1:0] vwa    = st_clr ? clr : raddr;
    wire signed [15:0] uwd = st_clr ? 16'sd0 : int_we ? sat18(u_sum) : u_new;
    wire signed [15:0] vwd = (st_clr | fire) ? 16'sd0 : v_new;
    always @(posedge clk) begin
        if (uwe) umem[uwa] <= uwd;
        if (vwe) vmem[vwa] <= vwd;
    end

    // ---------------- scores: shadow copy the CPU can read at leisure ----------------
    reg signed [15:0] score_r [0:7];
    always @(posedge clk) if (state == S_N2 && layer) score_r[j[2:0]] <= v_new;
    assign score = score_r[score_sel];

    // ---------------- control ----------------
    assign idle       = (state == S_IDLE);
    assign scan_addr  = i;
    assign scan_clear = (state == S_CHECK) && !layer;
    wire   spike      = layer ? hid[i[LOG2_H-1:0]] : (scan_count >= bin_thr);
    wire   last_i     = layer ? (i[LOG2_H-1:0] == H - 1) : (i == 7'd127);
    wire   last_j     = layer ? (j == N_OUT - 1) : (j == H - 1);
    reg [15:0] cyc = 16'd0;

    always @(posedge clk) begin
        done   <= 1'b0;
        int_we <= (state == S_INT);
        cyc    <= (state == S_IDLE) ? 16'd0 : cyc + 16'd1;
        if (rst) begin
            state <= S_CLR; clr <= {SA{1'b0}}; int_we <= 1'b0; hid <= {H{1'b0}};
        end else case (state)
            S_CLR: begin
                clr <= clr + 1'b1;
                if (&clr) state <= S_IDLE;
            end
            S_IDLE: if (start) begin
                layer <= 1'b0; i <= 7'd0; j <= {LOG2_H{1'b0}}; hidden_spikes <= 8'd0; state <= S_SCAN;
            end
            S_SCAN: state <= S_CHECK;                      // count memory latency
            S_CHECK:                                       // no spike: move on, no synapse is touched
                if (spike)       state <= S_INT;
                else if (last_i) state <= S_N0;
                else begin i <= i + 7'd1; state <= S_SCAN; end
            S_INT:                                         // one synapse per clock
                if (last_j) begin
                    j     <= {LOG2_H{1'b0}};
                    i     <= i + 7'd1;
                    state <= last_i ? S_N0 : S_SCAN;
                end else j <= j + 1'b1;
            S_N0: state <= S_N1;                           // read U, V
            S_N1: begin
                v_new <= sat18(v_sum);
                u_new <= u - u_leak;
                state <= S_N2;
            end
            S_N2: begin                                    // threshold, write back
                if (!layer) begin
                    hid[j] <= fire;
                    if (fire) hidden_spikes <= hidden_spikes + 8'd1;
                end
                if (last_j) begin
                    j <= {LOG2_H{1'b0}}; i <= 7'd0;
                    if (layer) begin done <= 1'b1; cycles <= cyc; state <= S_IDLE; end
                    else       begin layer <= 1'b1; state <= S_SCAN; end
                end else begin j <= j + 1'b1; state <= S_N0; end
            end
        endcase
    end
endmodule
`default_nettype wire
