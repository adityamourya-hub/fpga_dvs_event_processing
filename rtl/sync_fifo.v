// sync_fifo.v - single-clock FIFO, valid/ready on both sides, first-word fall-through.
// Small depths infer LUT RAM (distributed); that is intended here.
`timescale 1ns / 1ps
`default_nettype none
module sync_fifo #(
    parameter integer WIDTH      = 32,
    parameter integer DEPTH_LOG2 = 6
) (
    input  wire             clk,
    input  wire             rst,
    input  wire [WIDTH-1:0] in_data,
    input  wire             in_valid,
    output wire             in_ready,
    output wire [WIDTH-1:0] out_data,
    output wire             out_valid,
    input  wire             out_ready,
    output wire [DEPTH_LOG2:0] level
);
    localparam integer DEPTH = (1 << DEPTH_LOG2);

    reg [WIDTH-1:0]  mem [0:DEPTH-1];
    reg [DEPTH_LOG2:0] wr_ptr = 0, rd_ptr = 0;     // one extra bit tells full from empty

    wire empty = (wr_ptr == rd_ptr);
    wire full  = (wr_ptr[DEPTH_LOG2] != rd_ptr[DEPTH_LOG2]) &&
                 (wr_ptr[DEPTH_LOG2-1:0] == rd_ptr[DEPTH_LOG2-1:0]);

    assign in_ready  = !full;
    assign out_valid = !empty;
    assign out_data  = mem[rd_ptr[DEPTH_LOG2-1:0]];
    assign level     = wr_ptr - rd_ptr;

    always @(posedge clk) begin
        if (rst) begin
            wr_ptr <= 0;
            rd_ptr <= 0;
        end else begin
            if (in_valid && !full) begin
                mem[wr_ptr[DEPTH_LOG2-1:0]] <= in_data;
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (out_ready && !empty)
                rd_ptr <= rd_ptr + 1'b1;
        end
    end
endmodule
`default_nettype wire
