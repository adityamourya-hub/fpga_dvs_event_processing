// uart_tx.v - 8N1 UART transmitter with valid/ready input handshake.
`timescale 1ns / 1ps
`default_nettype none
module uart_tx #(
    parameter integer CLK_FREQ = 100_000_000,
    parameter integer BAUD     = 921_600
) (
    input  wire       clk,
    input  wire       rst,
    input  wire [7:0] data,
    input  wire       valid,
    output wire       ready,
    output reg        tx
);
    localparam integer DIV = CLK_FREQ / BAUD;

    reg [9:0]  shift = 10'h3FF;     // {stop, data[7:0], start}
    reg [3:0]  nbits = 4'd0;        // bits left to send
    reg [15:0] cnt   = 16'd0;

    assign ready = (nbits == 4'd0);

    always @(posedge clk) begin
        if (rst) begin
            tx    <= 1'b1;
            nbits <= 4'd0;
            cnt   <= 16'd0;
            shift <= 10'h3FF;
        end else if (nbits == 4'd0) begin
            tx <= 1'b1;
            if (valid) begin
                shift <= {1'b1, data, 1'b0};
                nbits <= 4'd10;
                cnt   <= 16'd0;
            end
        end else begin
            tx <= shift[0];
            if (cnt == DIV - 1) begin
                cnt   <= 16'd0;
                shift <= {1'b1, shift[9:1]};
                nbits <= nbits - 4'd1;
            end else begin
                cnt <= cnt + 16'd1;
            end
        end
    end
endmodule
`default_nettype wire
