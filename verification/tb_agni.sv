`timescale 1ns/1ps
`default_nettype none

// Run from the repository root. Both programs use only external pins,
// including the emulated power manager mapped at data word x3FFF.
module tb_agni;
    reg sysClk = 0, cipherClk = 0, imageClk = 0, ioClk = 0;
    reg rst = 1, runEnable = 0, cpuClamp = 0, mmio = 0;
    reg [2:0] periphClamp;
    wire [3:0] isolate = {periphClamp, cpuClamp};
    always #5 sysClk = ~sysClk;
    initial begin #1; forever #7  cipherClk = ~cipherClk; end
    initial begin #1; forever #11 imageClk  = ~imageClk;  end
    initial begin #1; forever #13 ioClk     = ~ioClk;     end

    reg [15:0] sum [0:9], app [0:115], golden [0:17];
    reg [15:0] sumResult;
    wire instrReq, dataReq, dataWrite, halted, tx;
    wire rx = tx;
    wire [15:0] instrAddr, dataAddr, dataOut, pc;
    wire [15:0] instrIn = mmio ? app[instrAddr[6:0]] : sum[instrAddr[3:0]];
    wire [15:0] dataIn = mmio ? app[dataAddr[6:0]] : sumResult;
    integer cycles, iStalls, dStalls, stores, reads, masks, fetches;
    // Deliberate instruction stalls and a minimum two-cycle wait on each
    // external data transfer. MMIO must complete without an external ack.
    reg [1:0] waitCount;
    wire ackInstr = instrReq && (cycles % 7 >= 2);
    wire ackData = dataReq && (waitCount == 2);
    agni dut (
        .sysClk(sysClk), .cipherClk(cipherClk), .imageClk(imageClk), .ioClk(ioClk),
        .rst(rst), .runEnable(runEnable), .isolate(isolate),
        .instrIn(instrIn), .ackInstr(ackInstr), .instrReq(instrReq), .instrAddr(instrAddr),
        .dataIn(dataIn), .ackData(ackData), .dataReq(dataReq), .dataWrite(dataWrite),
        .dataAddr(dataAddr), .dataOut(dataOut), .rx(rx), .tx(tx), .halted(halted), .pc(pc)
    );

    initial begin
        if ($test$plusargs("waves")) begin
            if ($test$plusargs("mapped")) $dumpfile("reports/agni_gate.vcd");
            else $dumpfile("reports/agni.vcd");
            $dumpvars(0, sysClk, cipherClk, imageClk, ioClk, rst, runEnable,
                      isolate, instrIn, ackInstr, instrReq, instrAddr, dataIn,
                      ackData, dataReq, dataWrite, dataAddr, dataOut, rx, tx, halted, pc);
        end
        #50000;
        $fatal(1,"AGNI timeout pc=%h stores=%0d",pc,stores);
    end

    // Sample the actual serial frame near bit centers, independently of
    // the loopback receiver. The firmware selects eight ioClk ticks per bit.
    localparam [9:0] frame = {1'b1,8'ha6,1'b0};
    integer bitNo, frames = 0;
    initial forever begin
        @(negedge tx);
        if (!rst) begin
            if (!mmio || frames != 0) $fatal(1,"Unexpected UART start");
            repeat (4) @(negedge ioClk);
            for (bitNo = 0; bitNo < 10; bitNo = bitNo + 1) begin
                if (tx !== frame[bitNo]) $fatal(1,"UART bit %0d mismatch",bitNo);
                if (bitNo < 9) repeat (8) @(negedge ioClk);
            end
            frames = frames + 1;
        end
    end

    reg iHeld, dHeld;
    reg [15:0] heldPC;
    reg [32:0] heldData;
    always @(posedge sysClk) begin
        if (rst) begin
            cycles <= 0;
            fetches <= 0;
            stores <= 0;
            reads <= 0;
            masks <= 0;
            iStalls <= 0;
            dStalls <= 0;
            waitCount <= 0;
            iHeld <= 0;
            dHeld <= 0;
            periphClamp <= 0;
            sumResult <= 0;
        end else begin
            cycles <= cycles + 1;
            if (iHeld && {instrReq,instrAddr} !== {1'b1,heldPC})
                $fatal(1,"Unstable instruction request");
            if (dHeld && {dataReq,dataWrite,dataAddr,dataOut} !== {1'b1,heldData})
                $fatal(1,"Unstable data request");
            if (instrReq && dataReq) $fatal(1,"Overlapping CPU requests");
            if (!dataReq && {dataWrite,dataAddr,dataOut} !== 33'd0)
                $fatal(1,"Idle data bus not clamped");
            if (cpuClamp && {instrReq,instrAddr,dataReq,halted,pc} !== 35'd0)
                $fatal(1,"CPU isolation failure");
            iHeld <= instrReq && !ackInstr;
            dHeld <= dataReq && !ackData;
            heldPC <= instrAddr;
            heldData <= {dataWrite,dataAddr,dataOut};
            if (instrReq && !ackInstr) iStalls <= iStalls + 1;
            if (instrReq && ackInstr) begin
                if (instrAddr < 16'h3000 || instrAddr >= (mmio ? 16'h3069 : 16'h300a)
                    || ^instrIn === 1'bx) $fatal(1,"Unexpected fetch %h",instrAddr);
                fetches <= fetches + 1;
            end
            if (dataReq && !ackData) begin
                dStalls <= dStalls + 1;
                waitCount <= waitCount + 1'b1;
            end else waitCount <= 0;
            if (dataReq && ackData) begin
                if (!dataWrite) begin
                    if (mmio) begin
                        if (dataAddr < 16'h3069 || dataAddr > 16'h3073 || ^dataIn === 1'bx)
                            $fatal(1,"Unexpected external read %h",dataAddr);
                    end else if (dataAddr !== 0 || stores != 1 || reads != 0)
                        $fatal(1,"Bad sum read %h",dataAddr);
                    reads <= reads + 1;
                end else if (!mmio) begin
                    if (stores > 1 || dataAddr !== stores[15:0] ||
                        dataOut !== 16'd55 + stores[15:0])
                        $fatal(1,"Bad sum store %h=%h",dataAddr,dataOut);
                    if (!stores) sumResult <= dataOut;
                    stores <= stores + 1;
                end else if (dataAddr == 16'h3fff) begin
                    // Switch an idle domain only after this external store.
                    if (masks > 3 || dataOut !== (masks == 3 ? 16'd0 : 16'd2 << masks))
                        $fatal(1,"Wrong isolation mask %h",dataOut);
                    periphClamp <= dataOut[3:1];
                    masks <= masks + 1;
                end else begin
                    if (stores >= 18 || dataAddr !== 16'h4000 + stores[15:0] ||
                        dataOut !== golden[stores])
                        $fatal(1,"Store %0d addr=%h expected=%h got=%h",
                               stores,dataAddr,golden[stores],dataOut);
                    stores <= stores + 1;
                end
            end
        end
    end

    task automatic boot(input useMmio);
        rst = 1;
        mmio = useMmio;
        runEnable = 0;
        repeat (7) @(negedge sysClk);
        rst = 0;
        repeat (3) @(negedge sysClk);
        if (pc !== 16'h3000 || instrReq !== 0 || dataReq !== 0)
            $fatal(1,"CPU started while paused");
        runEnable = 1;
        while (halted !== 1'b1) @(negedge sysClk);
        if (iStalls == 0 || dStalls != 2*(stores+reads+masks))
            $fatal(1,"Missing stall coverage");
        $display("AGNI mmio=%0d sysCycles=%0d fetches=%0d iStalls=%0d dStalls=%0d reads=%0d results=%0d",
                 mmio,cycles,fetches,iStalls,dStalls,reads,stores);
    endtask

    initial begin
        $readmemh("firmware/lc3_sum.hex",sum);
        $readmemh("firmware/agni_mmio.hex",app);
        golden[0] = 0;  golden[1] = 12; // Cipher isolated
        golden[2] = 0;  golden[3] = 12; // Image isolated
        golden[4] = 0;  golden[5] = 0;  // DMA and transform isolated
        golden[6] = 12; golden[7] = 12; golden[8] = 12;
        golden[9] = 16'h5ec3; golden[10] = 16'hc35e;
        golden[11] = 2; // MBIST done, no mismatch
        golden[12] = 2; golden[13] = 16'ha6; golden[14] = 0; // UART valid/data/clear
        golden[15] = 2; golden[16] = 16'h59; golden[17] = 2; // Image done/negative/count
        boot(0);
        if (fetches != 37 || stores != 2 || reads != 1 || pc !== 16'h300a)
            $fatal(1,"Incomplete sum");
        // A halted CPU is quiescent. Clamp and release without resetting.
        cpuClamp = 1;
        repeat (3) @(negedge sysClk);
        cpuClamp = 0;
        @(negedge sysClk);
        if (halted !== 1 || pc !== 16'h300a) $fatal(1,"CPU did not resume halted");
        $display("PASS sum=55 reload+1=56 CPU isolation and stalled buses");
        boot(1);
        if (stores != 18 || masks != 4 || frames != 1 || pc !== 16'h3069 || isolate !== 0)
            $fatal(1,"Incomplete MMIO test stores=%0d masks=%0d frames=%0d",stores,masks,frames);
        $display("PASS selective isolation, DMA, transform, MBIST, UART 8N1, image and histogram");
        $display("PASS tb_agni");
        $finish;
    end
endmodule

`default_nettype wire
