// top.v - DVS event-stream noise filter on a Digilent Basys 3 (Artix-7 XC7A35T).
//
//   Event sources (sw[0]):
//     0 = UART replay : PC streams recorded/synthetic events at 921600 baud (5-byte packets)
//     1 = AER bus     : DVS sensor wired to Pmod JA/JB/JC, 4-phase REQ/ACK handshake
//   Processing:
//     input FIFO -> background-activity filter (sw[1] enable, sw[3:2] window) -> output FIFO
//   Output:
//     filtered events back to the PC over UART (same 5-byte packet)
//   Display:
//     7-seg = events/s / 10 (sw[15]: 0 = passed, 1 = input), LEDs = status
//
//   +-----------+   +--------+   +----------+   +-----------+   +----------+   +---------+
//   | uart_rx   |-->| parser |-->|          |   |           |   |          |   |         |
//   +-----------+   +--------+   | mux +    |-->| ba_filter |-->| out FIFO |-->| packer  |--> uart_tx
//   | aer_rx    |--------------->| in FIFO  |   | (BRAM map)|   | (drop on |   |         |
//   +-----------+   timestamp -->|          |   |           |   |  full)   |   |         |
//                                +----------+   +-----------+   +----------+   +---------+
`timescale 1ns / 1ps
`default_nettype none
module top #(
    parameter integer CLK_FREQ   = 100_000_000,
    parameter integer BAUD       = 921_600,
    parameter integer STRETCH    = 5_000_000,      // LED pulse stretch (50 ms)
    parameter integer RATE_WIN_MS = 100
) (
    input  wire        clk,          // 100 MHz
    input  wire        btnC,         // reset
    input  wire [15:0] sw,
    output wire [15:0] led,
    output wire [6:0]  seg,
    output wire        dp,
    output wire [3:0]  an,
    input  wire        RsRx,         // from PC (FTDI)
    output wire        RsTx,         // to PC
    input  wire [14:0] aer_addr,     // {y[6:0], x[6:0], p}  (DVS128 bit order)
    input  wire        aer_req,
    output wire        aer_ack
);
    // ---------------- reset + switch synchronisers ----------------
    reg [1:0]  rst_sync = 2'b11;
    always @(posedge clk) rst_sync <= {rst_sync[0], btnC};
    wire rst = rst_sync[1];

    reg [15:0] sw_s1 = 16'd0, sw_s2 = 16'd0;
    always @(posedge clk) begin sw_s1 <= sw; sw_s2 <= sw_s1; end
    wire src_aer   = sw_s2[0];
    wire filt_en   = sw_s2[1];
    wire show_in   = sw_s2[15];

    reg [15:0] dt_us;
    always @(*) begin
        case (sw_s2[3:2])
            2'b00: dt_us = 16'd1000;
            2'b01: dt_us = 16'd5000;
            2'b10: dt_us = 16'd10000;
            default: dt_us = 16'd20000;
        endcase
    end

    // ---------------- UART receive path ----------------
    wire [7:0] rx_byte; wire rx_valid, rx_ferr;
    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) u_rx (
        .clk(clk), .rst(rst), .rx(RsRx), .data(rx_byte), .valid(rx_valid), .frame_err(rx_ferr));

    wire [30:0] uev_data; wire uev_valid, uev_err;
    uart_event_parser u_parse (
        .clk(clk), .rst(rst), .byte_data(rx_byte), .byte_valid(rx_valid),
        .event_data(uev_data), .event_valid(uev_valid), .sync_err(uev_err));

    // ---------------- AER receive path ----------------
    wire [15:0] ts_us; wire tick_us;
    timestamp_gen #(.CLK_FREQ(CLK_FREQ), .TW(16)) u_ts (
        .clk(clk), .rst(rst), .ts_us(ts_us), .tick_us(tick_us));

    wire [14:0] aer_ev_addr; wire aer_ev_valid; wire in_fifo_ready;
    aer_rx #(.AW(15), .ACTIVE_LOW(1)) u_aer (
        .clk(clk), .rst(rst), .enable(src_aer),
        .aer_addr(aer_addr), .aer_req(aer_req), .aer_ack(aer_ack),
        .out_addr(aer_ev_addr), .out_valid(aer_ev_valid), .out_ready(in_fifo_ready && src_aer));

    // DVS128 address: bit 0 = polarity, bits 7:1 = x, bits 14:8 = y
    wire [30:0] aer_ev = {aer_ev_addr[0], aer_ev_addr[14:8], aer_ev_addr[7:1], ts_us};

    // ---------------- source mux + input FIFO ----------------
    wire        in_valid = src_aer ? aer_ev_valid : uev_valid;
    wire [30:0] in_data  = src_aer ? aer_ev       : uev_data;

    wire [30:0] f_in_data; wire f_in_valid, f_in_ready;
    sync_fifo #(.WIDTH(31), .DEPTH_LOG2(6)) u_in_fifo (
        .clk(clk), .rst(rst),
        .in_data(in_data), .in_valid(in_valid), .in_ready(in_fifo_ready),
        .out_data(f_in_data), .out_valid(f_in_valid), .out_ready(f_in_ready), .level());

    // ---------------- background-activity filter ----------------
    wire        fo_valid; wire [6:0] fo_x, fo_y; wire fo_p; wire [15:0] fo_t;
    wire        init_done, decision, decision_pass;
    ba_filter #(.XW(7), .YW(7), .TW(16), .W(128), .H(128)) u_filter (
        .clk(clk), .rst(rst), .enable(filt_en), .dt(dt_us),
        .in_valid(f_in_valid), .in_ready(f_in_ready),
        .in_x(f_in_data[22:16]), .in_y(f_in_data[29:23]), .in_p(f_in_data[30]), .in_t(f_in_data[15:0]),
        .out_valid(fo_valid), .out_ready(1'b1),
        .out_x(fo_x), .out_y(fo_y), .out_p(fo_p), .out_t(fo_t),
        .init_done(init_done), .decision(decision), .decision_pass(decision_pass));

    // ---------------- output FIFO: drop (and count) rather than stall the sensor ----------------
    wire [30:0] o_data; wire o_valid, o_ready, out_fifo_ready;
    sync_fifo #(.WIDTH(31), .DEPTH_LOG2(8)) u_out_fifo (
        .clk(clk), .rst(rst),
        .in_data({fo_p, fo_y, fo_x, fo_t}), .in_valid(fo_valid), .in_ready(out_fifo_ready),
        .out_data(o_data), .out_valid(o_valid), .out_ready(o_ready), .level());

    // ---------------- UART transmit path ----------------
    wire [7:0] tx_byte; wire tx_valid, tx_ready;
    event_packer u_pack (
        .clk(clk), .rst(rst), .event_data(o_data), .event_valid(o_valid), .event_ready(o_ready),
        .tx_data(tx_byte), .tx_valid(tx_valid), .tx_ready(tx_ready));
    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) u_tx (
        .clk(clk), .rst(rst), .data(tx_byte), .valid(tx_valid), .ready(tx_ready), .tx(RsTx));

    // ---------------- statistics + display ----------------
    wire [23:0] rate_in, rate_pass;
    rate_meter #(.CLK_FREQ(CLK_FREQ), .WINDOW_MS(RATE_WIN_MS)) u_rate_in (
        .clk(clk), .rst(rst), .pulse(decision), .count_latched(rate_in));
    rate_meter #(.CLK_FREQ(CLK_FREQ), .WINDOW_MS(RATE_WIN_MS)) u_rate_pass (
        .clk(clk), .rst(rst), .pulse(decision && decision_pass), .count_latched(rate_pass));

    seven_seg #(.CLK_FREQ(CLK_FREQ)) u_7seg (
        .clk(clk), .value(show_in ? rate_in : rate_pass), .seg(seg), .an(an), .dp(dp));

    reg out_overflow = 1'b0, in_overflow = 1'b0, sync_error = 1'b0;
    always @(posedge clk) begin
        if (rst) begin
            out_overflow <= 1'b0; in_overflow <= 1'b0; sync_error <= 1'b0;
        end else begin
            if (fo_valid && !out_fifo_ready)            out_overflow <= 1'b1;
            if (!src_aer && uev_valid && !in_fifo_ready) in_overflow  <= 1'b1;
            if (uev_err || rx_ferr)                     sync_error   <= 1'b1;
        end
    end

    wire rx_act, aer_act, tx_act;
    pulse_stretch #(.CYCLES(STRETCH)) u_ps0 (.clk(clk), .pulse(rx_valid),                  .out(rx_act));
    pulse_stretch #(.CYCLES(STRETCH)) u_ps1 (.clk(clk), .pulse(aer_ev_valid && in_fifo_ready), .out(aer_act));
    pulse_stretch #(.CYCLES(STRETCH)) u_ps2 (.clk(clk), .pulse(tx_valid && tx_ready),       .out(tx_act));

    reg [26:0] hb = 27'd0;
    always @(posedge clk) hb <= hb + 27'd1;

    assign led[0]     = init_done;       // filter map cleared, ready
    assign led[1]     = src_aer;
    assign led[2]     = filt_en;
    assign led[3]     = rx_act;          // UART bytes arriving
    assign led[4]     = aer_act;         // AER events arriving
    assign led[5]     = tx_act;          // filtered events leaving
    assign led[6]     = out_overflow;    // sticky: UART too slow for the passed event rate
    assign led[7]     = in_overflow;     // sticky
    assign led[8]     = sync_error;      // sticky: framing / packet errors
    assign led[14:9]  = 6'd0;
    assign led[15]    = hb[26];          // ~0.75 Hz heartbeat: bitstream is alive
endmodule
`default_nettype wire
