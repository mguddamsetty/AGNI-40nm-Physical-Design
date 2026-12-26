// 16-bit word-addressed microprocessor subsystem.
// The power manager is external. Assert isolation only on quiescent blocks.
// In the functional view isolation clamps all externally visible responses.
// A power transition requires external save/restore and reset sequencing.
module agni(
    input sysClk, input cipherClk, input imageClk, input ioClk,
    input rst, input runEnable, input [3:0] isolate,
    input [15:0] instrIn, input ackInstr,
    output instrReq, output [15:0] instrAddr,
    input [15:0] dataIn, input ackData, output dataReq,
    output dataWrite, output [15:0] dataAddr, output [15:0] dataOut,
    input rx, output tx, output halted, output [15:0] pc
);
    wire ir, dr, dw, stopped;
    wire [15:0] ia, da, wd, rawPc;
    wire [15:0] readBack;
    wire complete;
    lc3 uCpu(sysClk, rst, runEnable && !isolate[0], instrIn,
             ackInstr && !isolate[0], readBack, complete && !isolate[0],
             ir, ia, dr, dw, da, wd, stopped, rawPc);

    wire [7:0] page = da[15:8];
    wire localHit = (page >= 8'hf0 && page <= 8'hf5);
    wire access = dr && !isolate[0] && !rst;
    assign instrReq = ir && !isolate[0];
    assign instrAddr = isolate[0] ? 0 : ia;
    assign halted = stopped && !isolate[0];
    assign pc = isolate[0] ? 0 : rawPc;
    assign dataReq = access && !localHit;
    assign dataWrite = dataReq && dw;
    assign dataAddr = dataReq ? da : 0;
    assign dataOut = dataWrite ? wd : 0;

    wire cDone, mDone, uDone, cSel, mSel, uSel, cWe, mWe, uWe;
    wire [7:0] cAddr, mAddr, uAddr;
    wire [15:0] cOut, mOut, uOut, cRead, mRead, uRead;
    wire [15:0] cResp, mResp, uResp, dRead, tRead, bRead;
    wire [24:0] cmd = {dw, da[7:0], wd};

    mmio_cdc uCipherLink(sysClk, cipherClk, rst,
        access && page==8'hf0 && !isolate[1], cmd, cDone, cResp,
        cSel, cWe, cAddr, cOut, cRead);
    mmio_cdc uImageLink(sysClk, imageClk, rst,
        access && page==8'hf1 && !isolate[2], cmd, mDone, mResp,
        mSel, mWe, mAddr, mOut, mRead);
    mmio_cdc uUartLink(sysClk, ioClk, rst,
        access && page==8'hf4, cmd, uDone, uResp,
        uSel, uWe, uAddr, uOut, uRead);

    aes_pair uCipher(cipherClk, rst, cSel, cWe, cAddr, cOut, cRead);
    megatron uImage(imageClk, rst, mSel, mWe, mAddr, mOut, mRead);
    cont_uart_toplevel uUart(ioClk, rst, uSel, uWe, uAddr, uOut, uRead, rx, tx);
    dmac_mem_toplevel uDma(sysClk, rst, access && page==8'hf2 && !isolate[3],
                            dw, da[7:0], wd, dRead);
    mem_data_trans_toplevel uTransform(sysClk, rst, access && page==8'hf3 && !isolate[3],
                                      dw, da[7:0], wd, tRead);
    mbist_prog uBist(sysClk, rst, access && page==8'hf5, dw, da[7:0], wd, bRead);

    // An access to an isolated peripheral completes with zero. Writes are suppressed.
    assign complete = !localHit ? ackData :
                      page==8'hf0 ? (cDone || isolate[1]) :
                      page==8'hf1 ? (mDone || isolate[2]) :
                      page==8'hf4 ? uDone : 1'b1;
    assign readBack = page==8'hf0 ? (isolate[1] ? 16'd0 : cResp) :
                      page==8'hf1 ? (isolate[2] ? 16'd0 : mResp) :
                      page==8'hf2 ? (isolate[3] ? 16'd0 : dRead) :
                      page==8'hf3 ? (isolate[3] ? 16'd0 : tRead) :
                      page==8'hf4 ? uResp :
                      page==8'hf5 ? bRead : dataIn;
endmodule
