`timescale 1ns/1ps
// Run from the repository root. Pass +waves to capture the two bus protocols.
// This bench observes only pins, so it can also run on a synthesized LC3.
module tb_lc3;
    reg clk = 0;
    reg rst = 1;
    reg runEnable = 0;
    always #5 clk = ~clk;

    reg [15:0] memory [0:65535];
    wire [15:0] instrAddr, dataAddr, dataOut, pc;
    wire instrReq, dataReq, dataWrite, halted;
    integer cycles, fetches, transfers, writes;
    integer instructionWaits, dataWaits, pausedWaits;
    reg slow = 0;
    reg blockData = 0;
    reg [1:0] image = 0;
    // Spurious acknowledgments on idle buses must have no side effects.
    wire ackInstr = !slow || (cycles % 4 == 3);
    wire ackData = !blockData && (!slow || (cycles % 5 == 2));
    wire [15:0] instrIn = ackInstr && instrReq ? memory[instrAddr] : 16'hxxxx;
    wire [15:0] dataIn = ackData && dataReq && !dataWrite ? memory[dataAddr] : 16'hxxxx;

    lc3 dut (.*);

    // Each transaction has a known direction, address and payload. Extra
    // strobes, lost writes and reversed indirections fail at the first error.
    task automatic checkTransfer(input expectedWrite, input [15:0] addr,
                                 input [15:0] value);
        begin
            if ({dataWrite, dataAddr, dataWrite ? dataOut : dataIn} !==
                {expectedWrite, addr, value})
                $fatal(1, "data transaction %0d at pc=%h expected w=%b a=%h d=%h, got w=%b a=%h d=%h",
                       transfers, pc, expectedWrite, addr, value,
                       dataWrite, dataAddr, dataWrite ? dataOut : dataIn);
        end
    endtask

    reg fetchWaiting, dataWaiting, savedWrite;
    reg [15:0] savedInstr, savedAddr, savedPayload;
    always @(posedge clk) begin
        if (rst) begin
            fetchWaiting <= 0;
            dataWaiting <= 0;
            fetches <= 0;
            transfers <= 0;
            writes <= 0;
            cycles <= 0;
            instructionWaits <= 0;
            dataWaits <= 0;
            pausedWaits <= 0;
        end else begin
            if (cycles > 800) $fatal(1, "timeout pc=%h", pc);
            if ((^{instrReq, instrAddr, dataReq, dataWrite, halted}) === 1'bx)
                $fatal(1, "undefined bus control");
            if ((instrReq && dataReq) || (dataWrite && !dataReq))
                $fatal(1, "invalid request combination");
            if (fetchWaiting && (!instrReq || instrAddr !== savedInstr))
                $fatal(1, "instruction request changed before acknowledgment");
            if (dataWaiting && (!dataReq || dataAddr !== savedAddr ||
                                dataWrite !== savedWrite || dataOut !== savedPayload))
                $fatal(1, "data request changed before acknowledgment");
            if (!runEnable && instrReq && !fetchWaiting)
                $fatal(1, "new instruction request during pause");
            if (halted && (instrReq || dataReq))
                $fatal(1, "unexpected activity after halt");
            cycles <= cycles + 1;
            savedInstr <= instrAddr;
            savedAddr <= dataAddr;
            savedWrite <= dataWrite;
            savedPayload <= dataOut;
            fetchWaiting <= instrReq && !ackInstr;
            dataWaiting <= dataReq && !ackData;
            if (instrReq && !ackInstr) instructionWaits <= instructionWaits + 1;
            if (dataReq && !ackData) dataWaits <= dataWaits + 1;
            if ((dataWaiting || fetchWaiting) && !runEnable) pausedWaits <= pausedWaits + 1;
            if (instrReq && ackInstr) begin
                if (^instrIn === 1'bx) $fatal(1, "uninitialized instruction at %h", instrAddr);
                fetches <= fetches + 1;
            end
            if (dataReq && ackData) begin
                if (image == 0) begin
                    case (transfers)
                        0: checkTransfer(1, 16'h0000, 16'h0037);
                        1: checkTransfer(0, 16'h0000, 16'h0037);
                        2: checkTransfer(1, 16'h0001, 16'h0038);
                        default: $fatal(1, "extra data access in sum");
                    endcase
                end else if (image == 1) begin
                    case (transfers)
                        0:  checkTransfer(0, 16'h301c, 16'h7fff);
                        1:  checkTransfer(1, 16'h301f, 16'h7fff);
                        2:  checkTransfer(0, 16'h301f, 16'h7fff);
                        3:  checkTransfer(1, 16'h301e, 16'h7fff);
                        4:  checkTransfer(0, 16'h301d, 16'h301e);
                        5:  checkTransfer(0, 16'h301e, 16'h7fff);
                        6:  checkTransfer(0, 16'h0020, 16'h301a);
                        7:  checkTransfer(0, 16'h301d, 16'h301e);
                        8:  checkTransfer(1, 16'h301e, 16'h7ffd);
                        9:  checkTransfer(0, 16'h301e, 16'h7ffd);
                        10: checkTransfer(1, 16'h3021, 16'h7ffd);
                        default: $fatal(1, "extra data access in paths");
                    endcase
                end else $fatal(1, "illegal opcode issued a data access");
                transfers <= transfers + 1;
                if (dataWrite) begin
                    memory[dataAddr] <= dataOut;
                    writes <= writes + 1;
                end
            end
        end
    end

    task automatic runCase(input [1:0] programId, input throttle);
        begin
            @(negedge clk);
            image = programId;
            rst = 1;
            slow = throttle;
            runEnable = 0;
            memory[0] = 16'hxxxx;
            memory[1] = 16'hxxxx;
            case (image)
                0: $readmemh("firmware/lc3_sum.hex", memory, 16'h3000, 16'h3009);
                1: begin
                    $readmemh("firmware/lc3_paths.hex", memory, 16'h3000, 16'h3021);
                    memory[16'h0020] = 16'h301a;
                end
                2: memory[16'h3000] = 16'h8000;
                3: memory[16'h3000] = 16'hd000;
            endcase
            repeat (2) @(negedge clk);
            if (pc !== 16'h3000 || halted) $fatal(1, "reset failed");
            rst = 0;
            repeat (2) @(negedge clk);
            while (!halted) begin
                runEnable = !throttle || cycles % 7 < 4;
                @(negedge clk);
            end
            runEnable = 1;
            repeat (4) @(negedge clk);
            if (!halted) $fatal(1, "halt did not persist");
            if (slow && image < 2 &&
                (!instructionWaits || !dataWaits || !pausedWaits))
                $fatal(1, "insufficient stall coverage");
            case (image)
                0: if (pc !== 16'h300a || fetches != 37 || transfers != 3 || writes != 2 ||
                       memory[0] !== 55 || memory[1] !== 56) $fatal(1,"sum failed");
                1: if (pc !== 16'h3017 || fetches != 28 || transfers != 11 || writes != 4 ||
                       memory[16'h3021] !== 16'h7ffd) $fatal(1,"addressing paths failed");
                default: if (pc !== 16'h3001 || fetches != 1 || transfers != 0)
                    $fatal(1, "expected stop on reserved instruction");
            endcase
            $display("PASS LC3 image=%0d stalls=%b fetches=%0d data=%0d stores=%0d pc=%h",
                     image, slow, fetches, transfers, writes, pc);
        end
    endtask

    initial begin
        if ($test$plusargs("waves")) begin
            $dumpfile("build/lc3.vcd");
            $dumpvars(1, tb_lc3);
        end
        runCase(0, 0);
        runCase(0, 1);
        runCase(1, 0);
        runCase(1, 1);
        runCase(2, 0);
        runCase(3, 1);

        // Cancel a blocked store. Neither the stale response after reset nor
        // an idle acknowledgment may write the word or move the program counter.
        rst = 1;
        blockData = 1;
        slow = 0;
        runEnable = 1;
        memory[16'h3000] = 16'h7040;
        memory[0] = 16'hcafe;
        @(negedge clk);
        rst = 0;
        while (!(dataReq && dataWrite)) @(negedge clk);
        repeat (3) @(negedge clk);
        rst = 1;
        runEnable = 0;
        @(negedge clk);
        rst = 0;
        blockData = 0;
        repeat (3) @(negedge clk);
        if (memory[0] !== 16'hcafe || pc !== 16'h3000 || instrReq || dataReq || halted)
            $fatal(1, "store cancellation failed");
        $display("PASS LC3 reset during pending store");
        $finish;
    end
endmodule
