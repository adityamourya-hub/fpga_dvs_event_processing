// top_soc_basys3.v - dvs_soc on the Basys 3, with the same ports as top.v so basys3.xdc is reused.
// The switches are unused: source, window and thresholds come from the application config.
`timescale 1ns / 1ps
`default_nettype none
`include "config.vh"
module top_soc_basys3 #(
    parameter FIRMWARE = "work/app/firmware.hex",
    parameter WEIGHTS  = "work/app/weights.hex"
) (
    input  wire        clk,          // 100 MHz
    input  wire        btnC,
    input  wire [15:0] sw,
    output wire [15:0] led,
    output wire [6:0]  seg,
    output wire        dp,
    output wire [3:0]  an,
    input  wire        RsRx,
    output wire        RsTx,
    input  wire [14:0] aer_addr,
    input  wire        aer_req,
    output wire        aer_ack
);
    reg [1:0] btn = 2'b11; reg [9:0] por = 10'd0; reg rst = 1'b1;
    always @(posedge clk) begin
        btn <= {btn[0], btnC};
        if (btn[1]) por <= 10'd0; else if (!por[9]) por <= por + 10'd1;
        rst <= !por[9];
    end
    wire [7:0] cls; wire ovf, busy, busy_led;
    dvs_soc #(.CLK_FREQ(100_000_000), .BAUD(2_000_000), .MAP_IMPL("BRAM"),
              .LOG2_H(`APP_LOG2_HIDDEN), .N_OUT(`APP_N_CLASSES), .FIRMWARE(FIRMWARE), .WEIGHTS(WEIGHTS)) u_soc (
        .clk(clk), .rst(rst), .rx(RsRx), .tx(RsTx), .aer_addr(aer_addr), .aer_req(aer_req), .aer_ack(aer_ack),
        .led(cls), .overflow(ovf), .snn_busy(busy));
    pulse_stretch #(.CYCLES(5_000_000)) u_ps (.clk(clk), .pulse(busy), .out(busy_led));
    assign led = {busy_led, ovf, 6'd0, cls};
    assign seg = 7'h7F; assign dp = 1'b1; assign an = 4'hF;     // display off
    wire unused = &{1'b0, sw};
endmodule
`default_nettype wire
