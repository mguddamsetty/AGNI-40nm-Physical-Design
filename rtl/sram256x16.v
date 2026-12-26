// Single-port, word-wide write enable. The physical view uses active-high control.
module sram256x16(
    input clk, input en, input we, input [7:0] addr,
    input [15:0] din, output [15:0] dout
);
`ifdef SYNTHESIS
    fakeram45_256x16 mem(.clk(clk), .ce_in(en), .we_in(we),
        .addr_in(addr), .wd_in(din), .w_mask_in(16'hffff), .rd_out(dout));
`else
    reg [15:0] words [0:255];
    reg [15:0] data;
    always @(posedge clk)
        if (en) begin
            if (we) words[addr] <= din;
            else data <= words[addr];
        end
    assign dout = data;
`endif
endmodule
