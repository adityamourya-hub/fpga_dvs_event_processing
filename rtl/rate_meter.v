// rate_meter.v - counts pulses in a fixed window and latches the result.
// With a 100 ms window the latched count is "events per second / 10", which fits the
// 4-digit display (up to 99,990 ev/s) without a hardware divider.
`timescale 1ns / 1ps
`default_nettype none
module rate_meter #(
    parameter integer CLK_FREQ  = 100_000_000,
    parameter integer WINDOW_MS = 100,
    parameter integer CW        = 24
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          pulse,
    output reg  [CW-1:0] count_latched
);
    localparam integer WIN = (CLK_FREQ / 1000) * WINDOW_MS;
    reg [31:0]   tcnt = 32'd0;
    reg [CW-1:0] acc  = {CW{1'b0}};
    always @(posedge clk) begin
        if (rst) begin
            tcnt <= 32'd0; acc <= {CW{1'b0}}; count_latched <= {CW{1'b0}};
        end else if (tcnt == WIN - 1) begin
            tcnt          <= 32'd0;
            count_latched <= acc + pulse;
            acc           <= {CW{1'b0}};
        end else begin
            tcnt <= tcnt + 32'd1;
            if (pulse) acc <= acc + 1'b1;
        end
    end
endmodule
`default_nettype wire
