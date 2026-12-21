// top_icebreaker.v - dvs_soc on an iCEBreaker (Lattice iCE40UP5K-SG48), 24 MHz from the 12 MHz crystal.
`timescale 1ns / 1ps
`default_nettype none
`include "config.vh"
module top_icebreaker (
    input  wire CLK,        // 12 MHz
    input  wire BTN_N,      // reset
    input  wire RX,
    output wire TX,
    output wire LEDR_N,     // FIFO overflow (sticky)
    output wire LEDG_N,     // SNN busy
    output wire LED1, output wire LED2, output wire LED3, output wire LED4, output wire LED5
);
    wire clk, locked;
    SB_PLL40_PAD #(.FEEDBACK_PATH("SIMPLE"), .DIVR(4'd0), .DIVF(7'd63), .DIVQ(3'd5), .FILTER_RANGE(3'd1)) u_pll (
        .PACKAGEPIN(CLK), .PLLOUTGLOBAL(clk), .LOCK(locked), .RESETB(1'b1), .BYPASS(1'b0));

    // Hold reset for 1024 clocks after lock: iCE40 block RAM is not readable right after configuration.
    reg [10:0] por = 11'd0; reg [1:0] btn = 2'b00;
    always @(posedge clk) begin
        btn <= {btn[0], BTN_N && locked};
        if (!btn[1]) por <= 11'd0; else if (!por[10]) por <= por + 11'd1;
    end
    reg rst = 1'b1;
    always @(posedge clk) rst <= !por[10];

    wire [7:0] led; wire ovf, busy, ack;
    dvs_soc #(.CLK_FREQ(24_000_000), .BAUD(2_000_000), .MAP_IMPL("SPRAM"),
              .LOG2_H(`APP_LOG2_HIDDEN), .N_OUT(`APP_N_CLASSES)) u_soc (
        .clk(clk), .rst(rst), .rx(RX), .tx(TX), .aer_addr(15'd0), .aer_req(1'b1), .aer_ack(ack),
        .led(led), .overflow(ovf), .snn_busy(busy));
    assign {LED5, LED4, LED3, LED2, LED1} = led[4:0];
    assign LEDR_N = !ovf;
    assign LEDG_N = !busy;
endmodule
`default_nettype wire
