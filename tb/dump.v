// dump.v - add to the compile to get a VCD waveform of tb_top (make wave).
`timescale 1ns/1ps
module dump;
    initial begin
        $dumpfile("../sim_out/tb_top.vcd");
        $dumpvars(0, tb_top.dut);
        #3_000_000 $dumpoff;      // first 3 ms is plenty to see init + a few packets
    end
endmodule
