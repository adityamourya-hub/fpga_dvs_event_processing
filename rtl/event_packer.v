// event_packer.v - serialises one event into the 5-byte packet for uart_tx.
`timescale 1ns / 1ps
`default_nettype none
module event_packer (
    input  wire        clk,
    input  wire        rst,
    input  wire [30:0] event_data,     // {p, y[6:0], x[6:0], ts[15:0]}
    input  wire        event_valid,
    output wire        event_ready,
    output reg  [7:0]  tx_data,
    output reg         tx_valid,
    input  wire        tx_ready
);
    reg [2:0]  idx = 3'd0;        // 0 = idle, 1..5 = byte being sent
    reg [30:0] ev  = 31'd0;
    assign event_ready = (idx == 3'd0) && !tx_valid;

    wire       p  = ev[30];
    wire [6:0] y  = ev[29:23];
    wire [6:0] x  = ev[22:16];
    wire [15:0] t = ev[15:0];

    always @(posedge clk) begin
        if (rst) begin
            idx      <= 3'd0;
            tx_valid <= 1'b0;
        end else begin
            if (tx_valid && tx_ready) tx_valid <= 1'b0;      // byte handed to uart_tx

            if (idx == 3'd0) begin
                if (event_valid && !tx_valid) begin
                    ev  <= event_data;
                    idx <= 3'd1;
                end
            end else if (!tx_valid || tx_ready) begin
                tx_valid <= 1'b1;
                case (idx)
                    3'd1: tx_data <= 8'hAA;
                    3'd2: tx_data <= {p, x};
                    3'd3: tx_data <= {1'b0, y};
                    3'd4: tx_data <= t[15:8];
                    3'd5: tx_data <= t[7:0];
                    default: tx_data <= 8'h00;
                endcase
                idx <= (idx == 3'd5) ? 3'd0 : idx + 3'd1;
            end
        end
    end
endmodule
`default_nettype wire
