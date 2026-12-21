// ba_filter.v - Background-Activity (BA) noise filter for a DVS event stream.
//
// DVS pixels fire spontaneously ("background activity", shot noise + junction leakage).
// Real edges produce events that are correlated in space AND time; noise events are isolated.
//
// Algorithm (same idea as the classic jAER BackgroundActivityFilter):
//   map[x][y] holds the most recent timestamp WRITTEN BY A NEIGHBOUR of (x, y).
//   For each incoming event e = (x, y, p, t):
//     1. read  map[x][y]                      -> did a neighbour fire recently?
//     2. pass  if valid && (t - map[x][y]) < dt    (modulo 2^TW, so wrap-around is fine)
//     3. write t into the 8 neighbours' cells (not its own)
//   => an event passes only if one of its 8 neighbours fired within the last dt microseconds.
//   One read + up to eight writes per event, no search over neighbours at read time.
//
// Memory: W*H words of (TW+1) bits = 128*128*17 bits -> block RAM (simple dual-port).
// After reset the map is cleared (W*H cycles = 164 us at 100 MHz) so stale data can't pass.
//
// Throughput: 11 clock cycles per event -> ~9 M events/s at 100 MHz.
// Known limitation: timestamps are TW bits (65.5 ms wrap). A cell untouched for a multiple of
// 65.5 ms can alias as "recent". The valid bit removes the start-up case; a wider TW or an
// age-out sweep would remove the rest at a BRAM cost.
`timescale 1ns / 1ps
`default_nettype none
module ba_filter #(
    parameter integer XW = 7,
    parameter integer YW = 7,
    parameter integer TW = 16,
    parameter integer W  = 128,
    parameter integer H  = 128,
    parameter MAP_IMPL   = "BRAM"      // "BRAM" (Artix-7) or "SPRAM" (iCE40 UltraPlus, needs AW=14, TW=16)
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          enable,       // 0 = bypass: every event passes, map untouched
    input  wire [TW-1:0] dt,           // correlation window, microseconds
    // input event
    input  wire          in_valid,
    output wire          in_ready,
    input  wire [XW-1:0] in_x,
    input  wire [YW-1:0] in_y,
    input  wire          in_p,
    input  wire [TW-1:0] in_t,
    // output event (only events that passed)
    output reg           out_valid,
    input  wire          out_ready,
    output reg  [XW-1:0] out_x,
    output reg  [YW-1:0] out_y,
    output reg           out_p,
    output reg  [TW-1:0] out_t,
    // status
    output wire          init_done,
    output reg           decision,     // 1-cycle pulse per processed event...
    output reg           decision_pass //   ...and whether it passed
);
    localparam integer AW = XW + YW;
    localparam integer N  = W * H;

    // ---------------- timestamp map: {valid, timestamp} per pixel, 1-cycle read ----------------
    reg  [AW-1:0] raddr = {AW{1'b0}};
    wire [TW:0]   rdata;
    reg           we    = 1'b0;
    reg  [AW-1:0] waddr = {AW{1'b0}};
    reg  [TW:0]   wdata = {(TW+1){1'b0}};

    generate if (MAP_IMPL == "SPRAM") begin : g_spram
        // Single-port memory is enough: the last neighbour write lands in the S_IDLE cycle and
        // the lookup happens in S_READ, so a read that matters never meets a write.
        ts_map_spram u_map (.clk(clk), .we(we), .addr(we ? waddr : raddr), .wdata(wdata), .rdata(rdata));
    end else begin : g_bram
        reg [TW:0] map [0:N-1];        // block RAM, simple dual port
        reg [TW:0] rd = {(TW+1){1'b0}};
        always @(posedge clk) begin
            if (we) map[waddr] <= wdata;
            rd <= map[raddr];
        end
        assign rdata = rd;
    end endgenerate

    // ---------------- control ----------------
    localparam [2:0] S_INIT = 3'd0, S_IDLE = 3'd1, S_READ = 3'd2, S_CHECK = 3'd3, S_WRITE = 3'd4;
    reg [2:0]    state    = S_INIT;
    reg [AW-1:0] init_cnt = {AW{1'b0}};
    reg [2:0]    k        = 3'd0;      // neighbour index 0..7

    reg [XW-1:0] ex; reg [YW-1:0] ey; reg ep; reg [TW-1:0] et;

    assign init_done = (state != S_INIT);
    assign in_ready  = (state == S_IDLE) && (!out_valid || out_ready);

    // neighbour k -> (dx, dy):  0:(-1,-1) 1:(0,-1) 2:(+1,-1) 3:(-1,0) 4:(+1,0) 5:(-1,+1) 6:(0,+1) 7:(+1,+1)
    reg [1:0] dxs, dys;                // 0 = -1, 1 = 0, 2 = +1
    always @(*) begin
        case (k)
            3'd0: begin dxs = 2'd0; dys = 2'd0; end
            3'd1: begin dxs = 2'd1; dys = 2'd0; end
            3'd2: begin dxs = 2'd2; dys = 2'd0; end
            3'd3: begin dxs = 2'd0; dys = 2'd1; end
            3'd4: begin dxs = 2'd2; dys = 2'd1; end
            3'd5: begin dxs = 2'd0; dys = 2'd2; end
            3'd6: begin dxs = 2'd1; dys = 2'd2; end
            default: begin dxs = 2'd2; dys = 2'd2; end
        endcase
    end
    wire          x_ok = !((dxs == 2'd0 && ex == 0) || (dxs == 2'd2 && ex == W - 1));
    wire          y_ok = !((dys == 2'd0 && ey == 0) || (dys == 2'd2 && ey == H - 1));
    wire [XW-1:0] nx   = (dxs == 2'd0) ? ex - 1'b1 : (dxs == 2'd2) ? ex + 1'b1 : ex;
    wire [YW-1:0] ny   = (dys == 2'd0) ? ey - 1'b1 : (dys == 2'd2) ? ey + 1'b1 : ey;

    wire [TW-1:0] age  = et - rdata[TW-1:0];          // modulo 2^TW
    wire          pass = rdata[TW] && (age < dt);

    always @(posedge clk) begin
        we       <= 1'b0;
        decision <= 1'b0;
        if (out_valid && out_ready) out_valid <= 1'b0;

        if (rst) begin
            state     <= S_INIT;
            init_cnt  <= {AW{1'b0}};
            out_valid <= 1'b0;
        end else begin
            case (state)
                S_INIT: begin                          // clear every cell: valid = 0
                    we       <= 1'b1;
                    waddr    <= init_cnt;
                    wdata    <= {(TW+1){1'b0}};
                    init_cnt <= init_cnt + 1'b1;
                    if (init_cnt == N - 1) state <= S_IDLE;
                end
                S_IDLE:
                    if (in_valid && in_ready) begin
                        ex <= in_x; ey <= in_y; ep <= in_p; et <= in_t;
                        if (enable) begin
                            raddr <= {in_y, in_x};
                            state <= S_READ;
                        end else begin                 // bypass
                            out_valid <= 1'b1;
                            out_x <= in_x; out_y <= in_y; out_p <= in_p; out_t <= in_t;
                            decision <= 1'b1; decision_pass <= 1'b1;
                        end
                    end
                S_READ:  state <= S_CHECK;             // BRAM read latency: rdata valid next cycle
                S_CHECK: begin
                    decision      <= 1'b1;
                    decision_pass <= pass;
                    if (pass) begin
                        out_valid <= 1'b1;
                        out_x <= ex; out_y <= ey; out_p <= ep; out_t <= et;
                    end
                    k     <= 3'd0;
                    state <= S_WRITE;
                end
                S_WRITE: begin                         // stamp the 8 neighbours
                    if (x_ok && y_ok) begin
                        we    <= 1'b1;
                        waddr <= {ny, nx};
                        wdata <= {1'b1, et};
                    end
                    if (k == 3'd7) state <= S_IDLE;
                    k <= k + 3'd1;
                end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
