// Transform a contiguous prefix of the input SRAM into a separate output SRAM.
// One source read and one result write per clock after the initial pipeline fill.
module mem_data_trans_toplevel (
    input clk, input rst, input sel, input we,
    input [7:0] addr, input [15:0] wdata, output reg [15:0] rdata
);
    reg [7:0] index;
    reg [15:0] length, mask;
    reg [1:0] mode;
    reg busy, done, configError;
    reg [8:0] issued;
    reg [7:0] outAddr;
    reg writeValid;
    wire wr = sel && we && !busy && !rst;
    wire windowRead = wr && addr == 1;
    wire windowWrite = wr && addr == 2;
    wire valid = length != 0 && length <= 16'd256;
    wire issue = busy && issued < length[8:0];
    wire [15:0] raw, result;
    reg [15:0] transformed;
    integer i;
    always @* begin
        case (mode)
            0: transformed = raw;
            1: transformed = {raw[7:0], raw[15:8]};
            2: transformed = raw ^ mask;
            3: for (i = 0; i < 16; i = i + 1) transformed[i] = raw[15-i];
            default: transformed = 0;
        endcase
    end
    sram256x16 sourceMem (
        .clk(clk), .en(!rst && (issue || windowRead || windowWrite)),
        .we(windowWrite), .addr(issue ? issued[7:0] : windowRead ? wdata[7:0] : index),
        .din(wdata), .dout(raw)
    );
    sram256x16 destMem (
        .clk(clk), .en(!rst && (writeValid || windowRead)), .we(writeValid),
        .addr(writeValid ? outAddr : wdata[7:0]), .din(transformed), .dout(result)
    );

    always @* begin
        rdata = 0;
        if (sel) begin
            case (addr)
                0: rdata = {13'd0, configError, done, busy};
                1: rdata = {8'd0, index};
                2: rdata = busy ? 16'd0 : raw;
                3: rdata = busy ? 16'd0 : result;
                4: rdata = length;
                5: rdata = mask;
                6: rdata = {14'd0, mode};
                default: rdata = 0;
            endcase
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            index <= 0;
            length <= 0;
            mask <= 0;
            mode <= 0;
            issued <= 0;
            outAddr <= 0;
            writeValid <= 0;
            busy <= 0;
            done <= 0;
            configError <= 0;
        end else if (busy) begin
            writeValid <= issue;
            if (issue) begin
                issued <= issued + 1'b1;
                outAddr <= issued[7:0];
            end else begin
                // Drain the last in-flight result on this edge.
                busy <= 0;
                done <= 1;
            end
        end else if (wr) begin
            case (addr)
                0: begin
                    done <= 0;
                    configError <= wdata[0] && !valid;
                    busy <= wdata[0] && valid;
                    issued <= 0;
                end
                1: index <= wdata[7:0];
                4: length <= wdata;
                5: mask <= wdata;
                6: mode <= wdata[1:0];
                default: ;
            endcase
        end
    end
endmodule
