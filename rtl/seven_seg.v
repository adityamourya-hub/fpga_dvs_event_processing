// seven_seg.v - 4-digit multiplexed 7-segment display (Basys 3: active-low segments and anodes).
// Shows a binary value 0..9999 in decimal (double-dabble conversion), saturating above.
`timescale 1ns / 1ps
`default_nettype none
module seven_seg #(
    parameter integer CLK_FREQ = 100_000_000
) (
    input  wire        clk,
    input  wire [23:0] value,
    output reg  [6:0]  seg,       // {g,f,e,d,c,b,a}, active low
    output reg  [3:0]  an,        // active low
    output wire        dp
);
    assign dp = 1'b1;             // decimal point off

    wire [13:0] v = (value > 24'd9999) ? 14'd9999 : value[13:0];

    // double dabble: binary -> 4 BCD digits (combinational, 14 iterations)
    reg [29:0] dd;
    integer i;
    always @(*) begin
        dd = {16'd0, v};
        for (i = 0; i < 14; i = i + 1) begin
            if (dd[17:14] >= 5) dd[17:14] = dd[17:14] + 4'd3;
            if (dd[21:18] >= 5) dd[21:18] = dd[21:18] + 4'd3;
            if (dd[25:22] >= 5) dd[25:22] = dd[25:22] + 4'd3;
            if (dd[29:26] >= 5) dd[29:26] = dd[29:26] + 4'd3;
            dd = dd << 1;
        end
    end
    wire [15:0] bcd = dd[29:14];

    // ~1 kHz digit refresh: 4 digits * ~250 Hz each, no visible flicker
    localparam integer REFRESH = CLK_FREQ / 4000;
    reg [31:0] rcnt = 32'd0;
    reg [1:0]  digit = 2'd0;
    always @(posedge clk) begin
        if (rcnt == REFRESH - 1) begin rcnt <= 32'd0; digit <= digit + 2'd1; end
        else rcnt <= rcnt + 32'd1;
    end

    reg [3:0] nib;
    always @(*) begin
        case (digit)
            2'd0: begin an = 4'b1110; nib = bcd[3:0];   end
            2'd1: begin an = 4'b1101; nib = bcd[7:4];   end
            2'd2: begin an = 4'b1011; nib = bcd[11:8];  end
            default: begin an = 4'b0111; nib = bcd[15:12]; end
        endcase
        case (nib)              // gfedcba, 0 = segment on
            4'd0: seg = 7'b1000000;
            4'd1: seg = 7'b1111001;
            4'd2: seg = 7'b0100100;
            4'd3: seg = 7'b0110000;
            4'd4: seg = 7'b0011001;
            4'd5: seg = 7'b0010010;
            4'd6: seg = 7'b0000010;
            4'd7: seg = 7'b1111000;
            4'd8: seg = 7'b0000000;
            4'd9: seg = 7'b0010000;
            default: seg = 7'b1111111;
        endcase
    end
endmodule
`default_nettype wire
