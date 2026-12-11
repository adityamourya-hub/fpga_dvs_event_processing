// tb_aer_rx.v - AER 4-phase handshake with an active-low sensor model, random timing and
// random downstream backpressure. Checks every address arrives once, in order, and that ACK
// never rises before REQ (protocol check).
`timescale 1ns/1ps
`default_nettype none
module tb_aer_rx;
    localparam integer N = 500;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;

    reg  [14:0] addr = 0;
    reg         req_n = 1;           // active low, idle high
    wire        ack_n;
    wire [14:0] out_addr; wire out_valid; reg out_ready = 0;

    aer_rx #(.AW(15), .ACTIVE_LOW(1)) dut (
        .clk(clk), .rst(rst), .enable(1'b1), .aer_addr(addr), .aer_req(req_n), .aer_ack(ack_n),
        .out_addr(out_addr), .out_valid(out_valid), .out_ready(out_ready));

    reg [14:0] sent [0:N-1];
    integer i, nrx = 0, errors = 0, protocol_errors = 0;

    // downstream: random backpressure
    always @(posedge clk) out_ready <= ($random & 3) != 0;

    always @(posedge clk) if (out_valid && out_ready) begin
        if (out_addr !== sent[nrx]) begin
            errors = errors + 1;
            $display("MISMATCH event %0d: got %h expected %h", nrx, out_addr, sent[nrx]);
        end
        nrx = nrx + 1;
    end

    // protocol checker: ACK (low) only while REQ is (or was just) asserted
    always @(negedge ack_n) if (req_n) begin protocol_errors = protocol_errors + 1; $display("ACK without REQ"); end

    // sensor model (asynchronous to clk: delays in ns, not cycles)
    task send(input [14:0] a);
        begin
            addr = a;
            #(3 + ($random & 15));           // setup time before REQ
            req_n = 0;
            wait (ack_n == 0);
            #(2 + ($random & 7));
            req_n = 1;
            wait (ack_n == 1);
            #(1 + ($random & 31));
        end
    endtask

    initial begin
        for (i = 0; i < N; i = i + 1) sent[i] = $random;
        #100 rst = 0;
        #100;
        for (i = 0; i < N; i = i + 1) send(sent[i]);
        #500;
        if (nrx == N && errors == 0 && protocol_errors == 0)
            $display("PASS tb_aer_rx: %0d events, handshake clean", nrx);
        else
            $display("FAIL tb_aer_rx: %0d/%0d events, %0d data errors, %0d protocol errors", nrx, N, errors, protocol_errors);
        $finish;
    end
endmodule
