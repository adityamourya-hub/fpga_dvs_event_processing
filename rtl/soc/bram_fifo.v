// bram_fifo.v - single-clock FIFO with a synchronous-read memory, so it maps to block RAM on
// every FPGA (sync_fifo.v reads asynchronously and needs LUT RAM, which iCE40 does not have).
`timescale 1ns / 1ps
`default_nettype none
module bram_fifo #(
    parameter integer WIDTH = 31,
    parameter integer AW    = 8
) (
    input  wire             clk,
    input  wire             rst,
    input  wire [WIDTH-1:0] in_data,
    input  wire             in_valid,
    output wire             in_ready,
    output reg  [WIDTH-1:0] out_data,
    output reg              out_valid,
    input  wire             out_ready
);
    reg [WIDTH-1:0] mem [0:(1<<AW)-1];
    reg [AW:0] wp = 0, rp = 0;
    wire empty = (wp == rp);
    wire pop   = !empty && (!out_valid || out_ready);
    assign in_ready = !((wp[AW] != rp[AW]) && (wp[AW-1:0] == rp[AW-1:0]));

    always @(posedge clk) begin
        if (in_valid && in_ready) mem[wp[AW-1:0]] <= in_data;
        if (pop) out_data <= mem[rp[AW-1:0]];
    end
    always @(posedge clk)
        if (rst) begin
            wp <= 0; rp <= 0; out_valid <= 1'b0;
        end else begin
            if (in_valid && in_ready) wp <= wp + 1'b1;
            if (pop) rp <= rp + 1'b1;
            if (pop) out_valid <= 1'b1;
            else if (out_ready) out_valid <= 1'b0;
        end
endmodule
`default_nettype wire
