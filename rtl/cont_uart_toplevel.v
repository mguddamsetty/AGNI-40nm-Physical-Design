// Full-duplex UART (8N1, LSB first) with single-byte receive holding register.
// One baud tick spans divisor clocks. Synchronized RX is sampled mid-bit.
module cont_uart_toplevel (
    input clk, input rst, input sel, input we,
    input [7:0] addr, input [15:0] wdata, output reg [15:0] rdata,
    input rx, output tx
);
    localparam WAIT_START = 2'd0, START_BIT = 2'd1, DATA_BITS = 2'd2, STOP_BIT = 2'd3;
    reg [15:0] divisor;
    reg [15:0] txTicks, rxTicks;
    reg [9:0] txShift;
    reg [3:0] txCount;
    reg [1:0] rxState;
    reg [2:0] rxBit;
    reg [7:0] rxShift, rxData;
    reg rxValid, frameError, overrun, waitForHigh;
    (* async_reg = "true" *) reg rxMeta, rxSync;
    wire txBusy = txCount != 0;
    wire rxBusy = rxState != WAIT_START;
    wire wr = sel && we;
    wire ack = wr && addr == 0;
    wire [15:0] reload = divisor - 16'd1;
    assign tx = txShift[0];

    always @* begin
        rdata = 0;
        if (sel) begin
            case (addr)
                0: rdata = {11'd0, rxBusy, overrun, frameError, rxValid, txBusy};
                1: rdata = {8'd0, rxData};
                2: rdata = divisor;
                default: rdata = 0;
            endcase
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            divisor <= 16'd16;
            txTicks <= 0;
            txShift <= 10'h3ff;
            txCount <= 0;
        end else begin
            if (wr && addr == 2 && !rxBusy && !txBusy && rxSync)
                divisor <= wdata < 4 ? 16'd4 : wdata;
            if (!txBusy) begin
                if (wr && addr == 1) begin
                    txShift <= {1'b1, wdata[7:0], 1'b0};
                    txCount <= 10;
                    txTicks <= reload;
                end
            end else if (txTicks == 0) begin
                txShift <= {1'b1, txShift[9:1]};
                txCount <= txCount - 1'b1;
                txTicks <= reload;
            end else txTicks <= txTicks - 1'b1;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            rxMeta <= 1;
            rxSync <= 1;
            rxTicks <= 0;
            rxState <= WAIT_START;
            rxBit <= 0;
            rxShift <= 0;
            rxData <= 0;
            rxValid <= 0;
            overrun <= 0;
            frameError <= 0;
            waitForHigh <= 0;
        end else begin
            rxMeta <= rx;
            rxSync <= rxMeta;
            if (ack) begin
                if (wdata[1]) rxValid <= 0;
                if (wdata[2]) frameError <= 0;
                if (wdata[3]) overrun <= 0;
            end
            if (rxState == WAIT_START) begin
                // A continuous break is one framing error, not repeated frames.
                if (rxSync) waitForHigh <= 0;
                else if (!waitForHigh) begin
                    rxState <= START_BIT;
                    rxTicks <= (divisor >> 1) - 16'd1;
                end
            end else if (rxTicks != 0) rxTicks <= rxTicks - 1'b1;
            else begin
                rxTicks <= reload;
                case (rxState)
                    START_BIT: begin
                        rxState <= rxSync ? WAIT_START : DATA_BITS;
                        rxBit <= 0;
                    end
                    DATA_BITS: begin
                        rxShift <= {rxSync, rxShift[7:1]};
                        if (rxBit == 7) rxState <= STOP_BIT;
                        else rxBit <= rxBit + 1'b1;
                    end
                    STOP_BIT: begin
                        rxState <= WAIT_START;
                        if (!rxSync) begin
                            frameError <= 1;
                            waitForHigh <= 1;
                        end
                        else begin
                            if (rxValid && !(ack && wdata[1])) overrun <= 1;
                            rxData <= rxShift;
                            rxValid <= 1;
                        end
                    end
                    default: rxState <= WAIT_START;
                endcase
            end
        end
    end
endmodule
