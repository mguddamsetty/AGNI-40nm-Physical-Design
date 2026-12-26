`timescale 1ns/1ps
module tb_peripherals;
    localparam DMA=0, TRANS=1, IMG=2, BIST=3, UART=4;
    reg clk = 0;
    reg rst = 1;
    reg [4:0] sel = 0;
    reg we = 0;
    reg [7:0] addr = 0;
    reg [15:0] wdata = 0;
    wire [15:0] data [0:4];
    wire serialOut;
    reg breakLine = 0;
    wire serialIn = serialOut && !breakLine;
    integer i, checks = 0;
    always #5 clk = !clk;
    dmac_mem_toplevel dma(clk,rst,sel[DMA],we,addr,wdata,data[DMA]);
    mem_data_trans_toplevel xform(clk,rst,sel[TRANS],we,addr,wdata,data[TRANS]);
    megatron img(clk,rst,sel[IMG],we,addr,wdata,data[IMG]);
    mbist_prog bist(clk,rst,sel[BIST],we,addr,wdata,data[BIST]);
    cont_uart_toplevel uart(clk,rst,sel[UART],we,addr,wdata,data[UART],serialIn,serialOut);

    task automatic wr(input integer page, input [7:0] offset, input [15:0] value);
        begin
            @(negedge clk);
            addr = offset;
            wdata = value;
            we = 1;
            sel = 5'b1 << page;
            @(posedge clk); #1;
            sel = 0;
            we = 0;
        end
    endtask

    task automatic check(input integer page, input [7:0] offset, input [15:0] expected);
        begin
            @(negedge clk);
            addr = offset;
            sel = 5'b1 << page;
            #1;
            if (data[page] !== expected)
                $fatal(1,"page %0d offset %h expected %h got %h", page,offset,expected,data[page]);
            checks = checks + 1;
            @(posedge clk); #1;
            sel = 0;
        end
    endtask

    task automatic waitDone(input integer page, input integer timeoutCycles);
        integer left;
        begin
            @(negedge clk);
            addr = 0;
            sel = 5'b1 << page;
            left = timeoutCycles;
            #1;
            while (data[page][0] === 1'b1 && left > 0) begin
                @(negedge clk); #1;
                left = left - 1;
            end
            if (data[page][2:0] !== 3'b010)
                $fatal(1,"engine %0d timeout or error, status %h", page,data[page]);
            checks = checks + 1;
            sel = 0;
        end
    endtask

    initial begin
        // Icarus: vvp build/peripherals.vvp -fst +fst
        if ($test$plusargs("fst")) begin
            $dumpfile("build/peripherals.fst");
            $dumpvars(2,tb_peripherals);
        end
        #500000;
        $fatal(1,"watchdog");
    end

    initial begin
        repeat (3) @(negedge clk);
        rst = 0;
        for (i=0; i<5; i=i+1) check(i,0,0);

        // Crossing a bank boundary, both overlap directions, invalid ranges.
        for (i=0; i<8; i=i+1) begin
            wr(DMA,5,254+i); wr(DMA,6,16'h7100+i);
        end
        wr(DMA,1,254); wr(DMA,2,256); wr(DMA,3,8); wr(DMA,0,1);
        check(DMA,0,1);
        wr(DMA,1,123); // A command in flight must keep its programmed range.
        waitDone(DMA,18);
        check(DMA,1,254); check(DMA,4,0);
        for (i=0; i<8; i=i+1) begin
            wr(DMA,5,256+i); check(DMA,6,16'h7100+i);
        end
        wr(DMA,1,256); wr(DMA,2,253); wr(DMA,0,1); waitDone(DMA,18);
        for (i=0; i<8; i=i+1) begin
            wr(DMA,5,253+i); check(DMA,6,16'h7100+i);
        end
        // One distinct word in every bank, then a full-space in-place copy.
        for (i=0; i<16; i=i+1) begin
            wr(DMA,5,256*i+255); wr(DMA,6,16'hbe00+i);
        end
        wr(DMA,1,0); wr(DMA,2,0); wr(DMA,3,4096); wr(DMA,0,1);
        waitDone(DMA,8200);
        for (i=0; i<16; i=i+1) begin
            wr(DMA,5,256*i+255); check(DMA,6,16'hbe00+i);
        end
        wr(DMA,1,4095); wr(DMA,3,2); wr(DMA,0,1); check(DMA,0,4);
        wr(DMA,1,0); wr(DMA,2,4095); wr(DMA,0,1); check(DMA,0,4);
        wr(DMA,3,0); wr(DMA,0,1); check(DMA,0,4);
        wr(DMA,1,253); wr(DMA,3,1); wr(DMA,0,1); waitDone(DMA,4);
        wr(DMA,5,4095); check(DMA,6,16'h7100);
        $display("DMA   PASS  sixteen banks, overlap, bounds, busy protection");

        // Exercise a full pipeline, including its first and final words.
        for (i=0; i<256; i=i+1) begin
            wr(TRANS,1,i); wr(TRANS,2,16'h1200+i);
        end
        wr(TRANS,4,256); wr(TRANS,6,1); wr(TRANS,0,1);
        waitDone(TRANS,260);
        for (i=0; i<256; i=i+1) begin
            wr(TRANS,1,i); check(TRANS,2,16'h1200+i); check(TRANS,3,(i<<8)+16'h12);
        end
        wr(TRANS,4,1); wr(TRANS,5,16'h5a5a); wr(TRANS,6,2); wr(TRANS,0,1);
        waitDone(TRANS,3); wr(TRANS,1,0); check(TRANS,3,16'h485a);
        wr(TRANS,6,3); wr(TRANS,0,1); waitDone(TRANS,3);
        wr(TRANS,1,0); check(TRANS,3,16'h0048);
        wr(TRANS,6,0); wr(TRANS,0,1); waitDone(TRANS,3);
        wr(TRANS,1,0); check(TRANS,3,16'h1200);
        wr(TRANS,4,257); wr(TRANS,0,1); check(TRANS,0,4);
        $display("XFORM PASS  pipeline fill/drain, all transforms, bounds");

        // Pairs of adjacent identical samples stress the histogram read/modify/write.
        wr(IMG,1,0);
        for (i=0; i<1280; i=i+1) wr(IMG,2,(i>>1)&7);
        check(IMG,1,0);
        wr(IMG,4,1280); wr(IMG,7,2); wr(IMG,8,4); wr(IMG,0,1);
        waitDone(IMG,4100);
        for (i=0; i<1280; i=i+1) begin
            wr(IMG,1,i);
            check(IMG,2,(i>>1)&7);
            check(IMG,3,(i & 8) ? 255 : 0);
        end
        for (i=0; i<8; i=i+1) begin
            wr(IMG,5,i); check(IMG,6,160);
        end
        wr(IMG,5,255); check(IMG,6,0);
        wr(IMG,4,2); wr(IMG,7,1); wr(IMG,0,1); waitDone(IMG,270);
        wr(IMG,1,0); check(IMG,3,255);
        wr(IMG,5,0); check(IMG,6,2);
        wr(IMG,5,1); check(IMG,6,0);
        wr(IMG,2,255); wr(IMG,7,3); wr(IMG,0,1); waitDone(IMG,270);
        wr(IMG,1,0); check(IMG,3,127);
        wr(IMG,5,255); check(IMG,6,1);
        wr(IMG,7,0); wr(IMG,0,1); waitDone(IMG,270);
        wr(IMG,1,0); check(IMG,3,255);
        wr(IMG,4,1281); wr(IMG,0,1); check(IMG,0,4);
        $display("IMAGE PASS  1280 pixels, histogram clear/repeat, four modes");

        wr(BIST,1,16'h55aa); wr(BIST,0,1); waitDone(BIST,1800);
        check(BIST,0,2);
        // Corrupt a single read at the SRAM boundary in simulation only.
        wr(BIST,2,4); wr(BIST,0,1);
        wait (bist.state == bist.UP_FLIP && bist.cursor == 2);
        @(negedge clk);
        force bist.memOut = 16'h55ab;
        @(posedge clk); #1;
        release bist.memOut;
        waitDone(BIST,32);
        check(BIST,0,10); check(BIST,3,2); check(BIST,4,16'h55aa); check(BIST,5,16'h55ab);
        wr(BIST,2,1); wr(BIST,0,1); waitDone(BIST,10); check(BIST,0,2);
        wr(BIST,2,0); wr(BIST,0,1); check(BIST,0,4);
        $display("MBIST PASS  full march, fault injection, first-failure registers");

        wr(UART,2,1); check(UART,2,4);
        wr(UART,2,8); wr(UART,1,8'ha6);
        check(UART,0,1);
        wr(UART,1,8'hff); wr(UART,2,16); // Both ignored while TX busy.
        repeat (86) @(posedge clk);
        check(UART,0,2); check(UART,1,8'ha6); check(UART,2,8);
        wr(UART,1,8'h4d); repeat (90) @(posedge clk);
        check(UART,0,10); check(UART,1,8'h4d);
        wr(UART,0,14); check(UART,0,0);
        @(negedge clk); breakLine = 1;
        repeat (83) @(negedge clk);
        breakLine = 0;
        repeat (24) @(negedge clk);
        check(UART,0,4); wr(UART,0,4); check(UART,0,0);
        $display("UART  PASS  8N1 loopback, overrun, framing error, W1C");
        $display("PASS tb_peripherals: %0d checks",checks);
        $finish;
    end
endmodule
