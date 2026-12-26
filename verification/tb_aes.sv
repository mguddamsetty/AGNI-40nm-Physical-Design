`timescale 1ns/1ps
`default_nettype none

// Exercise the physical memory ports and register interface, not just the core.
// Inputs and independent expected results: NIST FIPS 197 (2001), B and C.1.
module tb_aes;
    reg clk = 0, rst = 1, sel = 0, we = 0;
    reg [7:0] addr = 0;
    reg [15:0] wdata = 0;
    wire [15:0] rdata;
    always #5 clk = ~clk;

    aes_pair dut (.clk(clk), .rst(rst), .sel(sel), .we(we),
                  .addr(addr), .wdata(wdata), .rdata(rdata));

    localparam [127:0] keyA = 128'h000102030405060708090a0b0c0d0e0f;
    localparam [127:0] plainA = 128'h00112233445566778899aabbccddeeff;
    localparam [127:0] cipherA = 128'h69c4e0d86a7b0430d8cdb78070b4c55a;
    localparam [127:0] keyB = 128'h2b7e151628aed2a6abf7158809cf4f3c;
    localparam [127:0] plainB = 128'h3243f6a8885a308d313198a2e0370734;
    localparam [127:0] cipherB = 128'h3925841d02dc09fbdc118597196a0b32;

    task automatic writeWord(input [7:0] a, input [15:0] d);
        @(negedge clk);
        sel = 1;
        we = 1;
        addr = a;
        wdata = d;
        @(posedge clk);
        #1;
        sel = 0;
        we = 0;
    endtask

    task automatic writeBlock(input [7:0] base, input [127:0] blockData);
        integer i;
        for (i = 0; i < 8; i = i + 1)
            writeWord(base + i[7:0], blockData[127-i*16 -: 16]);
    endtask

    task automatic checkWord(input [7:0] a, input [15:0] expected);
        @(negedge clk);
        sel = 1;
        we = 0;
        addr = a;
        #1;
        if (rdata !== expected)
            $fatal(1,"AES offset %h returned %h, expected %h", a, rdata, expected);
        sel = 0;
    endtask

    task automatic runBlock(input [2:0] command, input [127:0] expected,
                            input integer expectedCycles);
        integer cycles, i;
        writeWord(8'h00, {13'h0000,command});
        sel = 1;
        we = 0;
        addr = 0;
        #1;
        if (rdata !== {13'd0,command[1],2'b01})
            $fatal(1,"AES start status %h", rdata);
        cycles = 0;
        while (rdata[0] === 1'b1 && cycles < 400) begin
            @(negedge clk);
            // Attempt to change the selected block while the engine owns it.
            if (cycles == 1) begin
                addr = 1;
                we = 1;
                wdata = 16'h000b;
            end
            @(posedge clk);
            #1;
            addr = 0;
            we = 0;
            #1;
            cycles = cycles + 1;
        end
        if (rdata !== {13'd0,command[1],2'b10})
            $fatal(1,"AES completion status %h", rdata);
        if (cycles != expectedCycles)
            $fatal(1,"AES command %d took %d cycles, expected %d",
                   command, cycles, expectedCycles);
        sel = 0;
        for (i = 0; i < 8; i = i + 1)
            checkWord(8'h20 + i[7:0],expected[127-i*16 -: 16]);
        $display("AES command=%0d cycles=%0d result=%032h",command,cycles,expected);
    endtask

    initial begin
        if ($test$plusargs("trace")) begin
            $dumpfile("aes.vcd");
            $dumpvars(0,tb_aes);
        end
        repeat (3) @(posedge clk);
        @(negedge clk);
        rst = 0;
        checkWord(0,0);
        writeBlock(8'h08,keyA);
        checkWord(8'h08,0);
        writeBlock(8'h10,plainA);
        writeBlock(8'h18,cipherA);
        runBlock(1,cipherA,278);
        checkWord(1,0);
        runBlock(3,plainA,328);

        writeWord(1,31);
        checkWord(8'h20,0);
        writeBlock(8'h08,keyB);
        writeBlock(8'h10,plainB);
        writeBlock(8'h18,cipherB);
        runBlock(3,plainB,328);
        runBlock(1,cipherB,278);
        checkWord(1,31);

        // Read both output banks from the first slot after replacing the key.
        writeWord(1,0);
        runBlock(5,cipherA,9);
        runBlock(7,plainA,9);
        writeWord(1,31);
        runBlock(5,cipherB,9);
        runBlock(7,plainB,9);

        // Reset an in-flight command and verify that busy and done clear.
        writeWord(0,1);
        repeat(40) @(posedge clk);
        @(negedge clk);
        rst = 1;
        @(posedge clk);
        @(negedge clk);
        rst = 0;
        checkWord(0,0);
        checkWord(1,0);
        checkWord(8'h20,0);
        $display("PASS tb_aes");
        $finish;
    end
endmodule

`default_nettype wire
