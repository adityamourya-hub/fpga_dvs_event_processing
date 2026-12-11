// uart_event_parser.v - turns the UART byte stream from the PC into events.
//
// Packet (5 bytes), same format in both directions:
//   [0] 0xAA                 header
//   [1] {p, x[6:0]}          polarity + x
//   [2] {1'b0, y[6:0]}       MSB must be 0 (cheap framing check)
//   [3] ts[15:8]             timestamp, microseconds, wraps every 65.536 ms
//   [4] ts[7:0]
// Recorded timestamps are kept (not re-stamped on arrival), so the filter result does not
// depend on UART speed and is bit-exact with the Python golden model.
`timescale 1ns / 1ps
`default_nettype none
module uart_event_parser (
    input  wire        clk,
    input  wire        rst,
    input  wire [7:0]  byte_data,
    input  wire        byte_valid,
    output reg  [30:0] event_data,     // {p, y[6:0], x[6:0], ts[15:0]}
    output reg         event_valid,    // 1-cycle pulse
    output reg         sync_err        // 1-cycle pulse on a framing error
);
    localparam [7:0] HEADER = 8'hAA;
    reg [2:0] idx = 3'd0;
    reg [7:0] b1 = 8'd0, b2 = 8'd0, b3 = 8'd0;

    always @(posedge clk) begin
        event_valid <= 1'b0;
        sync_err    <= 1'b0;
        if (rst) begin
            idx <= 3'd0;
        end else if (byte_valid) begin
            case (idx)
                3'd0: if (byte_data == HEADER) idx <= 3'd1;           // hunt for header
                3'd1: begin b1 <= byte_data; idx <= 3'd2; end
                3'd2: if (byte_data[7]) begin                         // bad frame: resync
                          sync_err <= 1'b1;
                          idx <= (byte_data == HEADER) ? 3'd1 : 3'd0;
                      end else begin
                          b2 <= byte_data; idx <= 3'd3;
                      end
                3'd3: begin b3 <= byte_data; idx <= 3'd4; end
                3'd4: begin
                          event_data  <= {b1[7], b2[6:0], b1[6:0], b3, byte_data};
                          event_valid <= 1'b1;
                          idx <= 3'd0;
                      end
                default: idx <= 3'd0;
            endcase
        end
    end
endmodule
`default_nettype wire
