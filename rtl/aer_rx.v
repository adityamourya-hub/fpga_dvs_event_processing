// aer_rx.v - Address-Event Representation receiver, 4-phase REQ/ACK handshake.
//
// The DVS chip is the sender. Per event:
//   1. sensor drives the address bus, then asserts REQ
//   2. we (receiver) see REQ (after a 2-FF synchronizer), sample the address, assert ACK
//   3. sensor releases REQ
//   4. we release ACK -> ready for the next event
// The address is "bundled data": it is stable from before REQ until after ACK, so sampling
// it a few cycles after the synchronized REQ is safe without synchronizing every bit.
//
// Backpressure: ACK is only raised once the event has been accepted downstream, so a full
// FIFO slows the sensor down instead of losing events (that is what the handshake is for).
//
// DVS128 uses ACTIVE-LOW REQ and ACK; set ACTIVE_LOW=0 for an active-high sensor.
`timescale 1ns / 1ps
`default_nettype none
module aer_rx #(
    parameter integer AW         = 15,
    parameter integer ACTIVE_LOW = 1
) (
    input  wire          clk,
    input  wire          rst,
    input  wire          enable,
    input  wire [AW-1:0] aer_addr,
    input  wire          aer_req,      // from sensor (pin)
    output wire          aer_ack,      // to sensor (pin)
    output reg  [AW-1:0] out_addr,
    output reg           out_valid,
    input  wire          out_ready
);
    reg [1:0] req_sync = 2'b00;
    always @(posedge clk) req_sync <= {req_sync[0], ACTIVE_LOW ? ~aer_req : aer_req};
    wire req = req_sync[1];

    reg ack_int = 1'b0;
    assign aer_ack = ACTIVE_LOW ? ~ack_int : ack_int;

    localparam [1:0] S_WAIT_REQ = 2'd0, S_SETTLE = 2'd1, S_PUSH = 2'd2, S_WAIT_RELEASE = 2'd3;
    reg [1:0] state = S_WAIT_REQ;

    always @(posedge clk) begin
        if (rst) begin
            state     <= S_WAIT_REQ;
            ack_int   <= 1'b0;
            out_valid <= 1'b0;
            out_addr  <= {AW{1'b0}};
        end else begin
            case (state)
                S_WAIT_REQ:
                    if (enable && req) state <= S_SETTLE;
                S_SETTLE: begin                       // one more cycle of margin for bus skew
                    out_addr  <= aer_addr;
                    out_valid <= 1'b1;
                    state     <= S_PUSH;
                end
                S_PUSH:
                    if (out_ready) begin              // downstream took it: acknowledge
                        out_valid <= 1'b0;
                        ack_int   <= 1'b1;
                        state     <= S_WAIT_RELEASE;
                    end
                S_WAIT_RELEASE:
                    if (!req) begin
                        ack_int <= 1'b0;
                        state   <= S_WAIT_REQ;
                    end
            endcase
        end
    end
endmodule
`default_nettype wire
