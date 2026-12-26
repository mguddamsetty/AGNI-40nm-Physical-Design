// One outstanding word. Hold the payload from launch through acknowledgement.
// Request and response toggle once per transfer. Cross only after both clock
// domains have observed reset. Static timing must also bound the bundled buses.
module mmio_cdc(
    input sysClk, input ioClk, input rst,
    input req, input [24:0] command, output ack, output [15:0] result,
    output sel, output we, output [7:0] addr, output [15:0] wdata,
    input [15:0] rdata
);
    reg issued, pending, completed;
    reg [24:0] payload;
    reg [15:0] response;
    (* async_reg = "true" *) reg reqMeta, reqSync, ackMeta, ackSync;
    assign {we, addr, wdata} = payload;
    assign sel = (reqSync != completed) && !rst;
    assign ack = pending && (ackSync == issued);
    assign result = response;

    always @(posedge sysClk) begin
        if (rst) begin
            issued <= 0; pending <= 0; payload <= 0;
            ackMeta <= 0; ackSync <= 0;
        end else begin
            ackMeta <= completed; ackSync <= ackMeta;
            if (ack) pending <= 0;
            else if (!pending && req) begin
                payload <= command;
                issued <= !issued;
                pending <= 1;
            end
        end
    end
    always @(posedge ioClk) begin
        if (rst) begin
            completed <= 0; reqMeta <= 0; reqSync <= 0; response <= 0;
        end else begin
            reqMeta <= issued; reqSync <= reqMeta;
            if (sel) begin
                response <= rdata;
                completed <= reqSync;
            end
        end
    end
endmodule
