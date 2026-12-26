`timescale 1ns/1ps
`default_nettype none

// External-bus integration test, usable with RTL or a functional gate netlist.
// A small LC3 program crosses into cipherClk, polls completion and stores
// all eight result words to external memory. No internal DUT probes.
module tb_aes_system;
    reg sysClk = 0, cipherClk = 0, imageClk = 0, ioClk = 0;
    reg rst = 1, decrypt = 0;
    always #5 sysClk = ~sysClk;
    initial begin
        #1;
        forever #7 cipherClk = ~cipherClk;
    end
    always #11 imageClk = ~imageClk;
    always #13 ioClk = ~ioClk;

    wire instrReq, dataReq, dataWrite, halted, tx;
    wire [15:0] instrAddr, dataAddr, dataOut, pc;
    reg [15:0] rom [0:27];
    initial begin
        // .ORIG x3000. Constants BASE, SOURCE, CMD, RESULT follow the program.
        rom[ 0] = 16'h221b;   // LD R1, BASE
        rom[ 1] = 16'h241b;   // LD R2, SOURCE
        rom[ 2] = 16'h56e0;   // AND R3, R3, #0
        rom[ 3] = 16'h16e8;   // ADD R3, R3, #8
        rom[ 4] = 16'h6080;   // LOAD    LDR R0, R2, #0
        rom[ 5] = 16'h7048;   // STR R0, R1, #8
        rom[ 6] = 16'h6088;   // LDR R0, R2, #8
        rom[ 7] = 16'h7050;   // STR R0, R1, #16
        rom[ 8] = 16'h7058;   // STR R0, R1, #24
        rom[ 9] = 16'h1261;   // ADD R1, R1, #1
        rom[10] = 16'h14a1;   // ADD R2, R2, #1
        rom[11] = 16'h16ff;   // ADD R3, R3, #-1
        rom[12] = 16'h03f7;   // BRp LOAD
        rom[13] = 16'h1278;   // ADD R1, R1, #-8
        rom[14] = 16'h280f;   // LD R4, CMD
        rom[15] = 16'h7840;   // STR R4, R1, #0
        rom[16] = 16'h6040;   // POLL    LDR R0, R1, #0
        rom[17] = 16'h5022;   // AND R0, R0, #2
        rom[18] = 16'h05fd;   // BRz POLL
        rom[19] = 16'h220b;   // LD R1, RESULT
        rom[20] = 16'h16e8;   // ADD R3, R3, #8
        rom[21] = 16'h6040;   // SAVE    LDR R0, R1, #0
        rom[22] = 16'h7088;   // STR R0, R2, #8
        rom[23] = 16'h1261;   // ADD R1, R1, #1
        rom[24] = 16'h14a1;   // ADD R2, R2, #1
        rom[25] = 16'h16ff;   // ADD R3, R3, #-1
        rom[26] = 16'h03fa;   // BRp SAVE
        rom[27] = 16'hf025;   // TRAP x25
    end

    // NIST FIPS 197 (2001) Appendix C.1. The two operations have independent
    // test inputs. Decryption does not reuse the observed encryption result.
    localparam [127:0] key = 128'h000102030405060708090a0b0c0d0e0f;
    localparam [127:0] plain = 128'h00112233445566778899aabbccddeeff;
    localparam [127:0] cipher = 128'h69c4e0d86a7b0430d8cdb78070b4c55a;
    wire [127:0] sourceBlock = decrypt ? cipher : plain;
    wire [127:0] expected = decrypt ? plain : cipher;
    reg [15:0] dataIn;
    integer cycles, stores, polls;
    wire [15:0] instrIn = rom[instrAddr[4:0]];
    wire ackInstr = instrReq && (cycles % 5 != 0);
    wire ackData = dataReq && (cycles % 3 != 0);

    agni dut (
        .sysClk(sysClk), .cipherClk(cipherClk), .imageClk(imageClk), .ioClk(ioClk),
        .rst(rst), .runEnable(1'b1), .isolate(4'b0000),
        .instrIn(instrIn), .ackInstr(ackInstr), .instrReq(instrReq), .instrAddr(instrAddr),
        .dataIn(dataIn), .ackData(ackData), .dataReq(dataReq), .dataWrite(dataWrite),
        .dataAddr(dataAddr), .dataOut(dataOut), .rx(1'b1), .tx(tx), .halted(halted), .pc(pc)
    );

    always @* begin
        case (dataAddr)
            16'h301c: dataIn = 16'hf000;  // BASE
            16'h301d: dataIn = 16'h4000;  // SOURCE
            16'h301e: dataIn = decrypt ? 16'd3 : 16'd1;  // CMD
            16'h301f: dataIn = 16'hf020;  // RESULT
            default: begin
                if (dataAddr[15:4] == 12'h400)
                    dataIn = dataAddr[3] ? sourceBlock[127-dataAddr[2:0]*16 -: 16]
                                         : key[127-dataAddr[2:0]*16 -: 16];
                else
                    dataIn = 16'hxxxx;
            end
        endcase
    end

    always @(posedge sysClk) begin
        if (rst) begin
            cycles <= 0;
            stores <= 0;
            polls <= 0;
        end else begin
            cycles <= cycles + 1;
            if (cycles >= 3000)
                $fatal(1,"AES system timeout pc=%h",pc);
            if (instrReq && ackInstr) begin
                if (instrAddr < 16'h3000 || instrAddr > 16'h301b)
                    $fatal(1,"Unexpected fetch %h",instrAddr);
                if (instrAddr == 16'h3010)
                    polls <= polls + 1;
            end
            if (dataReq && ackData) begin
                if (dataWrite) begin
                    if (stores >= 8 || dataAddr !== (16'h4010 + stores[15:0]))
                        $fatal(1,"Unexpected store address %h",dataAddr);
                    if (dataOut !== expected[127-stores*16 -: 16])
                        $fatal(1,"AES system wrong word %d got %h expected %h",
                               stores,dataOut,expected[127-stores*16 -: 16]);
                    stores <= stores + 1;
                end else if (^dataIn === 1'bx) begin
                    $fatal(1,"Unexpected external read %h",dataAddr);
                end
            end
        end
    end

    task automatic runCase(input inverse);
        rst = 1;
        decrypt = inverse;
        repeat (7) @(negedge sysClk);
        rst = 0;
        while (halted !== 1'b1) @(negedge sysClk);
        if (stores != 8 || polls < 2 || pc !== 16'h301c)
            $fatal(1,"Incomplete LC3 test stores=%d polls=%d pc=%h",stores,polls,pc);
        $display("AES system decrypt=%0d sysCycles=%0d stores=%0d polls=%0d",
                 decrypt,cycles,stores,polls);
    endtask

    initial begin
        if ($test$plusargs("trace")) begin
            $dumpfile("aes_system.vcd");
            $dumpvars(1,tb_aes_system);
        end
        runCase(0);
        runCase(1);
        $display("PASS tb_aes_system");
        $finish;
    end
endmodule

`default_nettype wire
