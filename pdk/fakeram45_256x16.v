// Logic model for zero-delay gate simulation. Mask bit 1 enables the write.
module fakeram45_256x16(input clk, ce_in, we_in, input [7:0] addr_in,
    input [15:0] wd_in, w_mask_in, output reg [15:0] rd_out);
    reg [15:0] words [0:255];
    integer i;
    always @(posedge clk) if (ce_in) begin
        if (we_in) begin
            for (i=0;i<16;i=i+1)
                if (w_mask_in[i]) words[addr_in][i] <= wd_in[i];
        end else rd_out <= words[addr_in];
    end
endmodule
