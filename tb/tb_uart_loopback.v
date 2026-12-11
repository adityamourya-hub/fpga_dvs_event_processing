// tb_uart_loopback.v - uart_tx -> uart_rx, 256 random bytes, self-checking.
`timescale 1ns/1ps
`default_nettype none
module tb_uart_loopback;
    localparam integer CLK_FREQ = 100_000_000, BAUD = 921_600, N = 256;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg  [7:0] tx_data = 0; reg tx_valid = 0; wire tx_ready, line;
    wire [7:0] rx_data; wire rx_valid, rx_ferr;
    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) dut_tx (.clk(clk), .rst(rst), .data(tx_data), .valid(tx_valid), .ready(tx_ready), .tx(line));
    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) dut_rx (.clk(clk), .rst(rst), .rx(line), .data(rx_data), .valid(rx_valid), .frame_err(rx_ferr));

    reg [7:0] sent [0:N-1];
    integer i, nrx = 0, errors = 0;

    always @(posedge clk) begin
        if (rx_valid) begin
            if (rx_data !== sent[nrx]) begin
                errors = errors + 1;
                $display("MISMATCH byte %0d: got %02x expected %02x", nrx, rx_data, sent[nrx]);
            end
            nrx = nrx + 1;
        end
        if (rx_ferr) begin errors = errors + 1; $display("FRAMING ERROR"); end
    end

    initial begin
        for (i = 0; i < N; i = i + 1) sent[i] = (i == 0) ? 8'h00 : (i == 1) ? 8'hFF : $random;
        repeat (5) @(posedge clk); rst = 0;
        for (i = 0; i < N; i = i + 1) begin
            @(posedge clk); while (!tx_ready) @(posedge clk);
            tx_data <= sent[i]; tx_valid <= 1; @(posedge clk); tx_valid <= 0;
        end
        repeat (2000) @(posedge clk);
        if (nrx == N && errors == 0) $display("PASS tb_uart_loopback: %0d bytes", nrx);
        else $display("FAIL tb_uart_loopback: received %0d/%0d, %0d errors", nrx, N, errors);
        $finish;
    end
endmodule
