// ts_map_spram.v - 16384 x 17 timestamp map in two iCE40 UltraPlus SPRAM blocks (16K x 16 each).
// Block 0 holds the timestamp, block 1 holds the valid bit. A behavioural model with the same
// one-cycle read is used unless ICE40_PRIMITIVES is defined, so the same RTL simulates in Icarus.
`timescale 1ns / 1ps
`default_nettype none
module ts_map_spram (
    input  wire        clk,
    input  wire        we,
    input  wire [13:0] addr,
    input  wire [16:0] wdata,
    output wire [16:0] rdata
);
`ifdef ICE40_PRIMITIVES
    wire [15:0] ts, vld;
    SB_SPRAM256KA u_ts (
        .ADDRESS(addr), .DATAIN(wdata[15:0]), .MASKWREN(4'hF), .WREN(we), .CHIPSELECT(1'b1),
        .CLOCK(clk), .STANDBY(1'b0), .SLEEP(1'b0), .POWEROFF(1'b1), .DATAOUT(ts));
    SB_SPRAM256KA u_valid (
        .ADDRESS(addr), .DATAIN({15'd0, wdata[16]}), .MASKWREN(4'hF), .WREN(we), .CHIPSELECT(1'b1),
        .CLOCK(clk), .STANDBY(1'b0), .SLEEP(1'b0), .POWEROFF(1'b1), .DATAOUT(vld));
    assign rdata = {vld[0], ts};
`else
    reg [16:0] mem [0:16383];
    reg [16:0] rd = 17'd0;
    always @(posedge clk) begin
        if (we) begin mem[addr] <= wdata; rd <= 17'bx; end   // read data undefined during a write
        else    rd <= mem[addr];
    end
    assign rdata = rd;
`endif
endmodule
`default_nettype wire
