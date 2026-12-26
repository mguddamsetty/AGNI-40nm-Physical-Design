// Eight-bit grayscale stream, one pixel per MMIO data write.
// Five capture banks, five result banks, and a full 256-bin histogram.
module megatron (
    input clk, input rst, input sel, input we,
    input [7:0] addr, input [15:0] wdata, output reg [15:0] rdata
);
    localparam IDLE=3'd0, CLEAR=3'd1, FETCH=3'd2, SAMPLE=3'd3, COUNT=3'd4;
    reg [2:0] state;
    reg [10:0] index, cursor;
    reg [15:0] length;
    reg [7:0] threshold, bin, clearPtr;
    reg [1:0] mode;
    reg done, configError;
    wire busy = state != IDLE;
    wire wr = sel && we && !busy && !rst;
    wire valid = length != 0 && length <= 16'd1280;
    wire windowRead = wr && addr == 1 && wdata < 16'd1280;
    wire push = wr && addr == 2;
    wire query = wr && addr == 5;
    wire [10:0] position = busy ? cursor : windowRead ? wdata[10:0] : index;
    wire [15:0] raw [0:4];
    wire [15:0] processed [0:4];
    wire [7:0] pixel = raw[cursor[10:8]][7:0];
    wire [7:0] result = mode == 1 ? ~pixel :
                        mode == 2 ? (pixel >= threshold ? 8'hff : 8'h00) :
                        mode == 3 ? {1'b0, pixel[7:1]} : pixel;
    genvar plane;
    generate
        for (plane = 0; plane < 5; plane = plane + 1) begin : tile
            wire selected = !rst && position[10:8] == plane;
            sram256x16 captureMem (
                .clk(clk), .en(selected && (windowRead || push || state == FETCH)),
                .we(push), .addr(position[7:0]), .din({8'd0,wdata[7:0]}), .dout(raw[plane])
            );
            sram256x16 resultMem (
                .clk(clk), .en(selected && (windowRead || state == SAMPLE)),
                .we(state == SAMPLE), .addr(position[7:0]),
                .din({8'd0,result}), .dout(processed[plane])
            );
        end
    endgenerate

    // A read-modify-write pair per pixel correctly counts repeated intensities.
    wire [15:0] frequency;
    wire histEnable = state == CLEAR || state == SAMPLE || state == COUNT || query;
    sram256x16 histogram (
        .clk(clk), .en(!rst && histEnable), .we(state == CLEAR || state == COUNT),
        .addr(state == CLEAR ? clearPtr : query ? wdata[7:0] : pixel),
        .din(state == CLEAR ? 16'd0 : frequency + 16'd1), .dout(frequency)
    );

    always @* begin
        rdata = 0;
        if (sel) begin
            case (addr)
                0: rdata = {13'd0, configError, done, busy};
                1: rdata = {5'd0,index};
                2: rdata = busy ? 16'd0 : raw[index[10:8]];
                3: rdata = busy ? 16'd0 : processed[index[10:8]];
                4: rdata = length;
                5: rdata = {8'd0,bin};
                6: rdata = busy ? 16'd0 : frequency;
                7: rdata = {14'd0,mode};
                8: rdata = {8'd0,threshold};
                default: rdata = 0;
            endcase
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            cursor <= 0;
            index <= 0;
            length <= 0;
            threshold <= 128;
            mode <= 0;
            bin <= 0;
            clearPtr <= 0;
            done <= 0;
            configError <= 0;
        end else begin
            case (state)
                IDLE: if (wr) begin
                    case (addr)
                        0: begin
                            done <= 0;
                            configError <= wdata[0] && !valid;
                            if (valid && wdata[0]) begin
                                state <= CLEAR;
                                clearPtr <= 0;
                                cursor <= 0;
                            end
                        end
                        1: if (windowRead) index <= wdata[10:0];
                        2: index <= index == 11'd1279 ? 11'd0 : index + 1'b1;
                        4: length <= wdata;
                        5: bin <= wdata[7:0];
                        7: mode <= wdata[1:0];
                        8: threshold <= wdata[7:0];
                        default: ;
                    endcase
                end
                CLEAR: begin
                    clearPtr <= clearPtr + 1'b1;
                    if (clearPtr == 8'hff) state <= FETCH;
                end
                FETCH: state <= SAMPLE;
                SAMPLE: state <= COUNT;
                COUNT: begin
                    if (cursor == length[10:0] - 1'b1) begin
                        state <= IDLE;
                        done <= 1;
                    end else begin
                        cursor <= cursor + 1'b1;
                        state <= FETCH;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
