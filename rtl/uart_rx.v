// uart_rx.v - 8N1 UART receiver with 2-FF input synchronizer and mid-bit sampling.
// One-cycle `valid` pulse per received byte; `frame_err` pulses on a bad stop bit.
`timescale 1ns / 1ps
`default_nettype none
module uart_rx #(
    parameter integer CLK_FREQ = 100_000_000,
    parameter integer BAUD     = 921_600
) (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid,
    output reg        frame_err
);
    localparam integer DIV  = CLK_FREQ / BAUD;   // clocks per bit (108 @ 100 MHz / 921600)
    localparam integer HALF = DIV / 2;

    localparam [1:0] S_IDLE = 2'd0, S_START = 2'd1, S_DATA = 2'd2, S_STOP = 2'd3;

    // rx is asynchronous to clk: two flops before anything looks at it (metastability)
    reg rx_s1 = 1'b1, rx_s2 = 1'b1;
    always @(posedge clk) begin
        rx_s1 <= rx;
        rx_s2 <= rx_s1;
    end

    reg [1:0]  state = S_IDLE;
    reg [15:0] cnt   = 16'd0;
    reg [2:0]  bitn  = 3'd0;
    reg [7:0]  shift = 8'd0;

    always @(posedge clk) begin
        valid     <= 1'b0;
        frame_err <= 1'b0;
        if (rst) begin
            state <= S_IDLE;
            cnt   <= 16'd0;
            bitn  <= 3'd0;
            data  <= 8'd0;
        end else begin
            case (state)
                S_IDLE:
                    if (!rx_s2) begin               // falling edge = start bit
                        state <= S_START;
                        cnt   <= 16'd0;
                    end
                S_START:                            // wait to the middle of the start bit
                    if (cnt == HALF - 1) begin
                        cnt <= 16'd0;
                        if (!rx_s2) begin
                            state <= S_DATA;
                            bitn  <= 3'd0;
                        end else begin
                            state <= S_IDLE;        // glitch, not a real start bit
                        end
                    end else cnt <= cnt + 16'd1;
                S_DATA:                             // sample each bit in its middle, LSB first
                    if (cnt == DIV - 1) begin
                        cnt   <= 16'd0;
                        shift <= {rx_s2, shift[7:1]};
                        if (bitn == 3'd7) state <= S_STOP;
                        else              bitn  <= bitn + 3'd1;
                    end else cnt <= cnt + 16'd1;
                S_STOP:
                    if (cnt == DIV - 1) begin
                        cnt   <= 16'd0;
                        state <= S_IDLE;
                        if (rx_s2) begin
                            data  <= shift;
                            valid <= 1'b1;
                        end else begin
                            frame_err <= 1'b1;
                        end
                    end else cnt <= cnt + 16'd1;
            endcase
        end
    end
endmodule
`default_nettype wire
