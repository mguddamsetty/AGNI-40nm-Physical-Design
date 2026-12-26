// Destructive single-bank SRAM test. March through the programmed prefix:
// up(wP), up(rP,w!P), down(r!P,wP), up(rP). Capture the first failed compare.
module mbist_prog (
    input clk, input rst, input sel, input we,
    input [7:0] addr, input [15:0] wdata, output reg [15:0] rdata
);
    localparam IDLE=3'd0, FILL=3'd1, UP_READ=3'd2, UP_FLIP=3'd3,
               DN_READ=3'd4, DN_RESTORE=3'd5, FINAL_READ=3'd6, FINAL_CHECK=3'd7;
    reg [2:0] state;
    reg [7:0] cursor, badIndex;
    reg [15:0] pattern, length, expected, observed;
    reg done, mismatch, configError;
    wire [15:0] memOut;
    wire busy = state != IDLE;
    wire wr = sel && we && !busy && !rst;
    wire valid = length != 0 && length <= 16'd256;
    wire [7:0] lastIndex = length[7:0] - 8'd1;
    wire writeMem = state == FILL || state == UP_FLIP || state == DN_RESTORE;
    wire compare = state == UP_FLIP || state == DN_RESTORE || state == FINAL_CHECK;
    wire [15:0] reference = state == DN_RESTORE ? ~pattern : pattern;
    sram256x16 testMem (
        .clk(clk), .en(!rst && busy && state != FINAL_CHECK), .we(writeMem),
        .addr(cursor), .din(state == UP_FLIP ? ~pattern : pattern), .dout(memOut)
    );
    always @* begin
        rdata = 0;
        if (sel) begin
            case (addr)
                0: rdata = {12'd0,mismatch,configError,done,busy};
                1: rdata = pattern;
                2: rdata = length;
                3: rdata = {8'd0,badIndex};
                4: rdata = expected;
                5: rdata = observed;
                6: rdata = {8'd0,cursor};
                default: rdata = 0;
            endcase
        end
    end
    always @(posedge clk) begin
        if (rst) begin
            pattern <= 16'ha55a;
            length <= 16'd256;
            state <= IDLE;
            cursor <= 0;
            mismatch <= 0;
            configError <= 0;
            done <= 0;
            badIndex <= 0;
            expected <= 0;
            observed <= 0;
        end else begin
            if (compare && !mismatch && memOut != reference) begin
                mismatch <= 1;
                badIndex <= cursor;
                expected <= reference;
                observed <= memOut;
            end
            case (state)
                IDLE: if (wr) begin
                    case (addr)
                        0: begin
                            done <= 0;
                            mismatch <= 0;
                            badIndex <= 0;
                            expected <= 0;
                            observed <= 0;
                            configError <= wdata[0] && !valid;
                            cursor <= 0;
                            if (wdata[0] && valid) state <= FILL;
                        end
                        1: pattern <= wdata;
                        2: length <= wdata;
                        default: ;
                    endcase
                end
                FILL: if (cursor == lastIndex) begin
                    cursor <= 0;
                    state <= UP_READ;
                end else cursor <= cursor + 1'b1;
                UP_READ: state <= UP_FLIP;
                UP_FLIP: if (cursor == lastIndex) state <= DN_READ;
                         else begin
                             cursor <= cursor + 1'b1;
                             state <= UP_READ;
                         end
                DN_READ: state <= DN_RESTORE;
                DN_RESTORE: if (cursor == 0) state <= FINAL_READ;
                            else begin
                                cursor <= cursor - 1'b1;
                                state <= DN_READ;
                            end
                FINAL_READ: state <= FINAL_CHECK;
                FINAL_CHECK: if (cursor == lastIndex) begin
                    state <= IDLE;
                    done <= 1;
                end else begin
                    cursor <= cursor + 1'b1;
                    state <= FINAL_READ;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
