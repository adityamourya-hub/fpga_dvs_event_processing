// pulse_stretch.v - makes 1-cycle activity pulses visible on an LED (~50 ms).
`timescale 1ns / 1ps
`default_nettype none
module pulse_stretch #(
    parameter integer CYCLES = 5_000_000
) (
    input  wire clk,
    input  wire pulse,
    output wire out
);
    reg [31:0] cnt = 32'd0;
    always @(posedge clk) begin
        if (pulse)        cnt <= CYCLES;
        else if (cnt != 0) cnt <= cnt - 32'd1;
    end
    assign out = (cnt != 0);
endmodule
`default_nettype wire
