// timestamp_gen.v - free-running microsecond timestamp for events that arrive without one (AER).
`timescale 1ns / 1ps
`default_nettype none
module timestamp_gen #(
    parameter integer CLK_FREQ = 100_000_000,
    parameter integer TW       = 16
) (
    input  wire          clk,
    input  wire          rst,
    output reg  [TW-1:0] ts_us,
    output reg           tick_us
);
    localparam integer DIV = CLK_FREQ / 1_000_000;
    reg [15:0] cnt = 16'd0;
    always @(posedge clk) begin
        tick_us <= 1'b0;
        if (rst) begin
            cnt   <= 16'd0;
            ts_us <= {TW{1'b0}};
        end else if (cnt == DIV - 1) begin
            cnt     <= 16'd0;
            ts_us   <= ts_us + 1'b1;
            tick_us <= 1'b1;
        end else begin
            cnt <= cnt + 16'd1;
        end
    end
endmodule
`default_nettype wire
