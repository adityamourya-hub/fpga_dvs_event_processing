// tb_top.v - end to end on the full top level: UART packets in -> filter -> UART packets out.
// Expected output comes from the Python golden model. UART is sped up (5 Mbaud) to keep the
// simulation short; the logic is identical at 921600.
`timescale 1ns/1ps
`default_nettype none
`include "vectors/counts.vh"
module tb_top;
    localparam integer CLK_FREQ = 100_000_000, BAUD = 5_000_000;
    reg clk = 0;
    always #5 clk = ~clk;

    reg  btnC = 1;
    reg  [15:0] sw = 16'b0000_0000_0000_0110;   // UART source, filter on, dt sel 01 = 5000 us
    wire [15:0] led; wire [6:0] seg; wire dp; wire [3:0] an;
    wire host_to_fpga, fpga_to_host;
    wire aer_ack;

    top #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD), .STRETCH(100), .RATE_WIN_MS(1)) dut (
        .clk(clk), .btnC(btnC), .sw(sw), .led(led), .seg(seg), .dp(dp), .an(an),
        .RsRx(host_to_fpga), .RsTx(fpga_to_host),
        .aer_addr(15'd0), .aer_req(1'b1), .aer_ack(aer_ack));

    // "PC" side: a UART transmitter and receiver
    reg  [7:0] h_tx_data = 0; reg h_tx_valid = 0; wire h_tx_ready;
    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) pc_tx (.clk(clk), .rst(1'b0), .data(h_tx_data), .valid(h_tx_valid), .ready(h_tx_ready), .tx(host_to_fpga));
    wire [7:0] h_rx_data; wire h_rx_valid, h_rx_ferr;
    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) pc_rx (.clk(clk), .rst(1'b0), .rx(fpga_to_host), .data(h_rx_data), .valid(h_rx_valid), .frame_err(h_rx_ferr));

    reg [7:0]  in_bytes [0:`N_TOP_BYTES-1];
    reg [30:0] expected [0:`N_TOP_EXPECTED-1];
    integer i, nbytes = 0, nev = 0, errors = 0;
    reg [7:0] pkt [0:4];
    reg [30:0] got;

    // reassemble 5-byte packets coming back from the FPGA
    always @(posedge clk) if (h_rx_valid) begin
        pkt[nbytes % 5] = h_rx_data;
        nbytes = nbytes + 1;
        if (nbytes % 5 == 0) begin
            got = {pkt[1][7], pkt[2][6:0], pkt[1][6:0], pkt[3], pkt[4]};
            if (pkt[0] !== 8'hAA || got !== expected[nev]) begin
                errors = errors + 1;
                if (errors < 10) $display("MISMATCH out event %0d: got %h expected %h", nev, got, expected[nev]);
            end
            nev = nev + 1;
        end
    end

    initial begin
        $timeformat(-6, 1, " us", 10);
        $readmemh("vectors/top_uart_in.hex", in_bytes);
        $readmemh("vectors/top_expected.hex", expected);
        repeat (10) @(posedge clk); btnC = 0;
        wait (led[0]);                        // filter map cleared
        $display("init_done at %0t", $time);
        for (i = 0; i < `N_TOP_BYTES; i = i + 1) begin
            @(posedge clk); while (!h_tx_ready) @(posedge clk);
            h_tx_data <= in_bytes[i]; h_tx_valid <= 1; @(posedge clk); h_tx_valid <= 0;
        end
        repeat (40000) @(posedge clk);         // drain
        if (nev == `N_TOP_EXPECTED && errors == 0 && !led[6] && !led[7] && !led[8])
            $display("PASS tb_top: %0d events in, %0d out, matches golden model, no overflow/sync errors",
                     `N_TOP_BYTES / 5, nev);
        else
            $display("FAIL tb_top: %0d/%0d events out, %0d mismatches, leds=%b", nev, `N_TOP_EXPECTED, errors, led);
        $finish;
    end
endmodule
