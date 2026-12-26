`timescale 1ns/1ps
`default_nettype none

// Four single-port macros each store 32 blocks of eight 16-bit words.
// Independent cipher and inverse-cipher banks share one iterative engine.
// A command holds exclusive use of the macros until the readback completes.
module aes_pair (
    input  wire        clk,
    input  wire        rst,
    input  wire        sel,
    input  wire        we,
    input  wire [7:0]  addr,
    input  wire [15:0] wdata,
    output reg  [15:0] rdata
);
    localparam [2:0] IDLE = 0, FETCH = 1, FETCH_LAST = 2, LAUNCH = 3,
                     COMPUTE = 4, STORE = 5, RECALL = 6, RECALL_LAST = 7;
    reg [2:0] phase, wordIndex;
    reg [4:0] slot;
    reg decrypt, done;
    reg [127:0] keyReg, buffer;
    wire busy = phase != IDLE;
    wire write = !rst && sel && we && !busy;
    wire writeEnc = write && addr[7:3] == 5'h02;
    wire writeDec = write && addr[7:3] == 5'h03;
    wire fetch = !rst && phase == FETCH;
    wire store = !rst && phase == STORE;
    wire recall = !rst && phase == RECALL;
    wire [7:0] ramAddr = {slot, (busy ? wordIndex : addr[2:0])};
    wire [15:0] encIn, decIn, encOut, decOut;
    wire [15:0] inputWord = decrypt ? decIn : encIn;
    wire [15:0] outputWord = decrypt ? decOut : encOut;
    wire [127:0] engineOut;
    wire [15:0] resultWord = engineOut[127-wordIndex*16 -: 16];
    wire ready;

    sram256x16 uEncInput (
        .clk(clk), .en(writeEnc || (fetch && !decrypt)), .we(writeEnc),
        .addr(ramAddr), .din(wdata), .dout(encIn)
    );
    sram256x16 uDecInput (
        .clk(clk), .en(writeDec || (fetch && decrypt)), .we(writeDec),
        .addr(ramAddr), .din(wdata), .dout(decIn)
    );
    sram256x16 uEncOutput (
        .clk(clk), .en((store || recall) && !decrypt), .we(store && !decrypt),
        .addr(ramAddr), .din(resultWord), .dout(encOut)
    );
    sram256x16 uDecOutput (
        .clk(clk), .en((store || recall) && decrypt), .we(store && decrypt),
        .addr(ramAddr), .din(resultWord), .dout(decOut)
    );

    aes128 uEngine (
        .clk(clk), .rst(rst), .start(phase == LAUNCH), .inverse(decrypt),
        .keyIn(keyReg), .blockIn(buffer), .blockOut(engineOut), .ready(ready)
    );

    always @* begin
        rdata = 16'h0000;
        if (sel && !we) begin
            if (addr == 8'h00)
                rdata = {13'd0,decrypt,done,busy};
            else if (addr == 8'h01)
                rdata = {11'd0,slot};
            else if (addr[7:3] == 5'h04 && done)
                rdata = buffer[127-addr[2:0]*16 -: 16];
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            phase <= IDLE;
            done <= 0;
            slot <= 0;
            wordIndex <= 0;
            decrypt <= 0;
            keyReg <= 0;
            buffer <= 0;
        end else begin
            case (phase)
                IDLE: if (write) begin
                    if (addr == 8'h00 && wdata[0]) begin
                        decrypt <= wdata[1];
                        phase <= wdata[2] ? RECALL : FETCH;
                        done <= 0;
                        wordIndex <= 0;
                    end else if (addr == 8'h01) begin
                        slot <= wdata[4:0];
                        done <= 0;
                    end else if (addr[7:3] == 5'h01) begin
                        keyReg[127-addr[2:0]*16 -: 16] <= wdata;
                    end
                end
                FETCH: begin
                    // dout presents the word addressed one clock earlier.
                    if (wordIndex != 0)
                        buffer <= {buffer[111:0], inputWord};
                    wordIndex <= wordIndex + 1'b1;
                    if (wordIndex == 7)
                        phase <= FETCH_LAST;
                end
                FETCH_LAST: begin
                    buffer <= {buffer[111:0], inputWord};
                    phase <= LAUNCH;
                end
                LAUNCH: phase <= COMPUTE;
                COMPUTE: if (ready) begin
                    wordIndex <= 0;
                    phase <= STORE;
                end
                STORE: begin
                    wordIndex <= wordIndex + 1'b1;
                    if (wordIndex == 7)
                        phase <= RECALL;
                end
                RECALL: begin
                    if (wordIndex != 0)
                        buffer <= {buffer[111:0], outputWord};
                    wordIndex <= wordIndex + 1'b1;
                    if (wordIndex == 7)
                        phase <= RECALL_LAST;
                end
                RECALL_LAST: begin
                    buffer <= {buffer[111:0], outputWord};
                    done <= 1;
                    phase <= IDLE;
                end
                default: phase <= IDLE;
            endcase
        end
    end
endmodule

`default_nettype wire
