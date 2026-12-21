// event_binner.v - turns the filtered event stream into input spikes, one SNN time step at a time.
//
//   cell   = {y[6:4], x[6:4], p}      128x128 pixels -> 8x8 cells x 2 polarities = 128 inputs
//   step   = ts[15:13]                one time step = 8.192 ms of EVENT time
//
// Two count memories work as a ping-pong pair: events are counted in one while the SNN scans
// (and clears) the other. Step boundaries come from the event timestamps, so the result does not
// depend on how fast events are replayed. Quiet gaps of up to 7 steps produce empty steps; a gap
// longer than the 65.5 ms timestamp wrap cannot be seen.
`timescale 1ns / 1ps
`default_nettype none
module event_binner (
    input  wire        clk,
    input  wire        rst,
    input  wire        ev_valid,
    output wire        ev_ready,
    input  wire [6:0]  ev_x,
    input  wire [6:0]  ev_y,
    input  wire        ev_p,
    input  wire [15:0] ev_t,
    // SNN side: scans the finished bank
    output reg         step_start,     // 1-cycle pulse: a bank is ready
    input  wire        step_ready,     // SNN idle and previous result consumed
    output reg  [15:0] step_events,    // events counted in the finished step
    input  wire [6:0]  scan_addr,
    output wire [3:0]  scan_count,     // one cycle after scan_addr
    input  wire        scan_clear      // clear scan_addr
);
    localparam [2:0] S_CLEAR = 3'd0, S_IDLE = 3'd1, S_READ = 3'd2, S_ADD = 3'd3, S_STEP = 3'd4, S_WAIT = 3'd5;
    reg [2:0]  state = S_CLEAR;
    reg [6:0]  clr   = 7'd0;
    reg        bank  = 1'b0;            // bank being filled
    reg        started = 1'b0;          // first event seen
    reg [2:0]  cur   = 3'd0;            // step being filled
    reg [15:0] n_ev  = 16'd0;

    wire [6:0] cell_in = {ev_y[6:4], ev_x[6:4], ev_p};
    wire       same    = started && (ev_t[15:13] == cur);
    assign ev_ready = (state == S_ADD);           // event is held by the FIFO until counted

    // ---- two 128 x 4 count memories (1 read + 1 write port each)
    reg [3:0] mem0 [0:127], mem1 [0:127];
    reg [3:0] rd0 = 4'd0, rd1 = 4'd0;
    wire       clearing = (state == S_CLEAR);
    wire [3:0] fill_rd  = bank ? rd1 : rd0;
    wire [3:0] fill_wr  = (fill_rd == 4'hF) ? 4'hF : fill_rd + 4'd1;
    wire       fill_we  = (state == S_ADD);

    wire [6:0] ra0 = bank ? scan_addr : cell_in;
    wire [6:0] ra1 = bank ? cell_in   : scan_addr;
    wire       we0 = clearing | (bank ? scan_clear : fill_we);
    wire       we1 = clearing | (bank ? fill_we    : scan_clear);
    wire [6:0] wa0 = clearing ? clr : ra0;
    wire [6:0] wa1 = clearing ? clr : ra1;
    wire [3:0] wd0 = (clearing |  bank) ? 4'd0 : fill_wr;
    wire [3:0] wd1 = (clearing | !bank) ? 4'd0 : fill_wr;
    always @(posedge clk) begin if (we0) mem0[wa0] <= wd0; rd0 <= mem0[ra0]; end
    always @(posedge clk) begin if (we1) mem1[wa1] <= wd1; rd1 <= mem1[ra1]; end
    assign scan_count = bank ? rd0 : rd1;

    always @(posedge clk) begin
        step_start <= 1'b0;
        if (rst) begin
            state <= S_CLEAR; clr <= 7'd0; started <= 1'b0; bank <= 1'b0; n_ev <= 16'd0;
        end else case (state)
            S_CLEAR: begin
                clr <= clr + 7'd1;
                if (clr == 7'd127) state <= S_IDLE;
            end
            S_IDLE: if (ev_valid) begin
                if (!started) begin started <= 1'b1; cur <= ev_t[15:13]; state <= S_READ; end
                else state <= same ? S_READ : S_STEP;
            end
            S_READ: state <= S_ADD;               // count memory read latency
            S_ADD: begin
                n_ev  <= n_ev + 16'd1;
                state <= S_IDLE;
            end
            S_STEP: if (step_ready) begin         // close the step, swap banks
                step_start  <= 1'b1;
                step_events <= n_ev;
                n_ev  <= 16'd0;
                bank  <= ~bank;
                cur   <= cur + 3'd1;
                state <= S_WAIT;
            end
            S_WAIT: state <= S_IDLE;              // let step_ready fall before looking again
            default: state <= S_IDLE;
        endcase
    end
endmodule
`default_nettype wire
