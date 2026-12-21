// dvs_soc.v - RISC-V-controlled spiking motion classifier for a DVS event stream.
//
//  UART events --> parser --+                                               +--> scores, step info
//                           +--> FIFO --> ba_filter --> binner --> snn_core +         |
//  AER camera ---> aer_rx --+                                                    Wishbone regs
//                                                                                     |
//                                 UART results <-- uart_tx <---- SERV RV32I + firmware+--> LEDs
//
// Hardware does the per-event work; firmware does the per-step work (configuration, argmax,
// decision smoothing, result packets). The next step waits until firmware acknowledges the last
// one, so no result is ever lost. If that backs up into the FIFO, `overflow` latches.
//
// Registers (base 0x4000_0000)
//   0x00 STATUS  R  {overflow, sync_err, tx_ready, map_ready, result_valid}    W  acknowledge result
//   0x04 CTRL    W  {src_aer, filter_en, run}
//   0x08 DT      W  correlation window, us
//   0x0C SNN     W  {kv2[2:0], ku2[2:0], kv1[2:0], ku1[2:0], bin_thr[3:0]}
//   0x10 VTH     W  hidden-layer threshold
//   0x14 TX      W  byte to the UART
//   0x18 LED     W  8 LEDs                              R  clocks the SNN spent on the last step
//   0x1C INFO    R  {step_events[15:0], hidden_spikes[7:0], 8'd0}
//   0x20..0x3C   R  score[0..7], sign-extended
`timescale 1ns / 1ps
`default_nettype none
module dvs_soc #(
    parameter integer CLK_FREQ = 24_000_000,
    parameter integer BAUD     = 2_000_000,
    parameter integer LOG2_H   = 5,
    parameter integer N_OUT    = 6,
    parameter integer RAM_BYTES = 2048,
    parameter         MAP_IMPL = "BRAM",
    parameter         FIRMWARE = "work/app/firmware.hex",
    parameter         WEIGHTS  = "work/app/weights.hex"
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        rx,
    output wire        tx,
    input  wire [14:0] aer_addr,
    input  wire        aer_req,
    output wire        aer_ack,
    output reg  [7:0]  led,
    output wire        overflow,
    output wire        snn_busy
);
    // ---------------- configuration registers ----------------
    reg        run = 1'b0, filter_en = 1'b0, src_aer = 1'b0;
    reg [15:0] dt = 16'd5000, vth = 16'h7FFF;
    reg [15:0] snn_cfg = 16'd0;

    // ---------------- event sources ----------------
    wire [7:0] rx_byte; wire rx_valid, rx_ferr;
    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) u_rx (
        .clk(clk), .rst(rst), .rx(rx), .data(rx_byte), .valid(rx_valid), .frame_err(rx_ferr));
    wire [30:0] uev; wire uev_valid, uev_err;
    uart_event_parser u_parse (
        .clk(clk), .rst(rst), .byte_data(rx_byte), .byte_valid(rx_valid),
        .event_data(uev), .event_valid(uev_valid), .sync_err(uev_err));

    wire [15:0] ts_us; wire tick_us;
    timestamp_gen #(.CLK_FREQ(CLK_FREQ), .TW(16)) u_ts (.clk(clk), .rst(rst), .ts_us(ts_us), .tick_us(tick_us));
    wire [14:0] aer_a; wire aer_valid, fifo_ready;
    aer_rx #(.AW(15), .ACTIVE_LOW(1)) u_aer (
        .clk(clk), .rst(rst), .enable(src_aer), .aer_addr(aer_addr), .aer_req(aer_req), .aer_ack(aer_ack),
        .out_addr(aer_a), .out_valid(aer_valid), .out_ready(fifo_ready && src_aer));

    wire        in_valid = run && (src_aer ? aer_valid : uev_valid);
    wire [30:0] in_data  = src_aer ? {aer_a[0], aer_a[14:8], aer_a[7:1], ts_us} : uev;
    wire [30:0] f_data; wire f_valid, f_ready;
    bram_fifo #(.WIDTH(31), .AW(8)) u_fifo (
        .clk(clk), .rst(rst), .in_data(in_data), .in_valid(in_valid), .in_ready(fifo_ready),
        .out_data(f_data), .out_valid(f_valid), .out_ready(f_ready));

    // ---------------- noise filter ----------------
    wire e_valid, e_ready, e_p, map_ready, dec, dec_pass; wire [6:0] e_x, e_y; wire [15:0] e_t;
    ba_filter #(.MAP_IMPL(MAP_IMPL)) u_filter (
        .clk(clk), .rst(rst), .enable(filter_en), .dt(dt),
        .in_valid(f_valid), .in_ready(f_ready),
        .in_x(f_data[22:16]), .in_y(f_data[29:23]), .in_p(f_data[30]), .in_t(f_data[15:0]),
        .out_valid(e_valid), .out_ready(e_ready), .out_x(e_x), .out_y(e_y), .out_p(e_p), .out_t(e_t),
        .init_done(map_ready), .decision(dec), .decision_pass(dec_pass));

    // ---------------- spiking network ----------------
    reg         result_valid = 1'b0;
    wire        step_start, snn_idle, snn_done, scan_clear;
    wire [6:0]  scan_addr; wire [3:0] scan_count;
    wire [15:0] step_events, snn_cycles, score; wire [7:0] hidden_spikes;
    event_binner u_bin (
        .clk(clk), .rst(rst), .ev_valid(e_valid), .ev_ready(e_ready),
        .ev_x(e_x), .ev_y(e_y), .ev_p(e_p), .ev_t(e_t),
        .step_start(step_start), .step_ready(snn_idle && !result_valid && !snn_done),
        .step_events(step_events),
        .scan_addr(scan_addr), .scan_count(scan_count), .scan_clear(scan_clear));

    wire [31:0] wb_adr, wb_dat; wire wb_we, wb_stb; reg wb_ack = 1'b0; reg [31:0] wb_rdt = 32'd0;
    snn_core #(.LOG2_H(LOG2_H), .N_OUT(N_OUT), .WEIGHTS(WEIGHTS)) u_snn (
        .clk(clk), .rst(rst), .bin_thr(snn_cfg[3:0]), .vth(vth),
        .ku1(snn_cfg[6:4]), .kv1(snn_cfg[9:7]), .ku2(snn_cfg[12:10]), .kv2(snn_cfg[15:13]),
        .start(step_start), .idle(snn_idle), .done(snn_done), .cycles(snn_cycles), .hidden_spikes(hidden_spikes),
        .scan_addr(scan_addr), .scan_count(scan_count), .scan_clear(scan_clear),
        .score_sel(wb_adr[4:2]), .score(score));
    assign snn_busy = !snn_idle;

    // ---------------- result UART ----------------
    wire tx_ready;
    reg  [7:0] tx_byte = 8'd0; reg tx_pend = 1'b0;
    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) u_tx (
        .clk(clk), .rst(rst), .data(tx_byte), .valid(tx_pend), .ready(tx_ready), .tx(tx));

    // ---------------- RISC-V controller (SERV, 'serving' subsystem) ----------------
    serving #(.memfile(FIRMWARE), .memsize(RAM_BYTES), .RESET_STRATEGY("MINI"), .WITH_CSR(0)) u_cpu (
        .i_clk(clk), .i_rst(rst), .i_timer_irq(1'b0),
        .o_wb_adr(wb_adr), .o_wb_dat(wb_dat), .o_wb_sel(), .o_wb_we(wb_we), .o_wb_stb(wb_stb),
        .i_wb_rdt(wb_rdt), .i_wb_ack(wb_ack));

    reg  ovf = 1'b0, serr = 1'b0;
    assign overflow = ovf;
    wire wr = wb_stb && wb_we && !wb_ack;
    always @(posedge clk) begin
        wb_ack <= wb_stb && !wb_ack;
        if (wb_adr[5]) wb_rdt <= {{16{score[15]}}, score};
        else case (wb_adr[4:2])
            3'd7:    wb_rdt <= {step_events, hidden_spikes, 8'd0};
            3'd6:    wb_rdt <= {16'd0, snn_cycles};
            default: wb_rdt <= {27'd0, ovf, serr, !tx_pend, map_ready, result_valid};
        endcase

        if (tx_pend && tx_ready) tx_pend <= 1'b0;
        if (snn_done) result_valid <= 1'b1;
        if (in_valid && !fifo_ready && !src_aer) ovf <= 1'b1;
        if (uev_err || rx_ferr) serr <= 1'b1;
        if (wr && !wb_adr[5]) case (wb_adr[4:2])
            3'd0: result_valid <= 1'b0;
            3'd1: {src_aer, filter_en, run} <= wb_dat[2:0];
            3'd2: dt      <= wb_dat[15:0];
            3'd3: snn_cfg <= wb_dat[15:0];
            3'd4: vth     <= wb_dat[15:0];
            3'd5: begin tx_byte <= wb_dat[7:0]; tx_pend <= 1'b1; end
            3'd6: led     <= wb_dat[7:0];
            default: ;
        endcase
        if (rst) begin
            {src_aer, filter_en, run} <= 3'b000; result_valid <= 1'b0; tx_pend <= 1'b0;
            ovf <= 1'b0; serr <= 1'b0; led <= 8'd0; wb_ack <= 1'b0;
        end
    end
endmodule
`default_nettype wire
