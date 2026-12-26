// Local DMA. The sixteen SRAM banks occupy one 4096-word address space.
// The controller walks backwards when dst > src so copies may overlap.
module dmac_mem_toplevel (
    input clk, input rst, input sel, input we,
    input [7:0] addr, input [15:0] wdata, output reg [15:0] rdata
);
    localparam IDLE = 2'd0, FETCH = 2'd1, STORE = 2'd2;
    reg [1:0] state;
    reg [15:0] src, dst, length;
    reg [11:0] index, readPtr, writePtr;
    reg [12:0] remaining;
    reg done, configError;
    wire busy = (state != IDLE);
    wire wr = sel && we && !busy && !rst;
    wire windowRead = wr && addr == 8'd5;
    wire windowWrite = wr && addr == 8'd6;
    wire [16:0] srcEnd = {1'b0,src} + {1'b0,length};
    wire [16:0] dstEnd = {1'b0,dst} + {1'b0,length};
    wire valid = length != 0 && srcEnd <= 17'd4096 && dstEnd <= 17'd4096;
    wire backwards = dst > src;

    // During STORE the source bank still holds the previous synchronous read.
    wire [15:0] bankData [0:15];
    wire [11:0] ramAddr = state == FETCH ? readPtr :
                          state == STORE ? writePtr :
                          windowRead ? wdata[11:0] : index;
    wire ramWe = state == STORE || windowWrite;
    wire ramEn = !rst && (busy || windowRead || windowWrite);
    wire [15:0] ramDin = busy ? bankData[readPtr[11:8]] : wdata;
    genvar b;
    generate
        for (b = 0; b < 16; b = b + 1) begin : bank
            sram256x16 mem (
                .clk(clk), .en(ramEn && ramAddr[11:8] == b),
                .we(ramWe), .addr(ramAddr[7:0]), .din(ramDin), .dout(bankData[b])
            );
        end
    endgenerate

    always @* begin
        rdata = 0;
        if (sel) begin
            case (addr)
                0: rdata = {13'd0, configError, done, busy};
                1: rdata = src;
                2: rdata = dst;
                3: rdata = length;
                4: rdata = {3'd0, remaining};
                5: rdata = {4'd0, index};
                6: rdata = busy ? 16'd0 : bankData[index[11:8]];
                default: rdata = 0;
            endcase
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            src <= 0;
            dst <= 0;
            length <= 0;
            index <= 0;
            readPtr <= 0;
            writePtr <= 0;
            remaining <= 0;
            done <= 0;
            configError <= 0;
        end else begin
            case (state)
                IDLE: if (wr) begin
                    case (addr)
                        0: begin
                            done <= 0;
                            configError <= wdata[0] && !valid;
                            if (wdata[0] && valid) begin
                                readPtr <= backwards ? srcEnd[11:0] - 12'd1 : src[11:0];
                                writePtr <= backwards ? dstEnd[11:0] - 12'd1 : dst[11:0];
                                remaining <= length[12:0];
                                state <= FETCH;
                            end
                        end
                        1: src <= wdata;
                        2: dst <= wdata;
                        3: length <= wdata;
                        5: index <= wdata[11:0];
                        default: ;
                    endcase
                end
                FETCH: state <= STORE;
                STORE: begin
                    remaining <= remaining - 1'b1;
                    if (remaining == 1) begin
                        state <= IDLE;
                        done <= 1;
                    end else begin
                        readPtr <= backwards ? readPtr - 1'b1 : readPtr + 1'b1;
                        writePtr <= backwards ? writePtr - 1'b1 : writePtr + 1'b1;
                        state <= FETCH;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
