`timescale 1ns/1ps
`default_nettype none

// FIPS 197 AES-128 single-block datapath. A single substitution port handles
// both the key schedule and the state. One column passes through MixColumns
// per clock. Byte 0 occupies bits [127:120] and words are column-major.
module aes128 (
    input  wire         clk,
    input  wire         rst,
    input  wire         start,
    input  wire         inverse,
    input  wire [127:0] keyIn,
    input  wire [127:0] blockIn,
    output wire [127:0] blockOut,
    output reg          ready
);
    localparam [2:0] IDLE = 0, KEY_SUB = 1, KEY_STEP = 2,
                     SUB_BYTES = 3, COLUMNS = 4;
    reg [2:0] phase;
    reg [3:0] index;
    reg [3:0] roundIndex;
    reg decrypt;
    reg prepare;
    reg [127:0] stateReg, keyReg, substituted;
    reg [31:0] subWord;

    function [7:0] roundConstant;
        input [3:0] step;
        begin
            case (step)
                4'd1:  roundConstant = 8'h01;
                4'd2:  roundConstant = 8'h02;
                4'd3:  roundConstant = 8'h04;
                4'd4:  roundConstant = 8'h08;
                4'd5:  roundConstant = 8'h10;
                4'd6:  roundConstant = 8'h20;
                4'd7:  roundConstant = 8'h40;
                4'd8:  roundConstant = 8'h80;
                4'd9:  roundConstant = 8'h1b;
                4'd10: roundConstant = 8'h36;
                default: roundConstant = 8'h00;
            endcase
        end
    endfunction

    function [7:0] xtime;
        input [7:0] a;
        begin
            xtime = {a[6:0],1'b0} ^ ({8{a[7]}} & 8'h1b);
        end
    endfunction

    function [31:0] mixColumn;
        input [31:0] inWord;
        input inv;
        reg [7:0] a, b, c, d, ac, bd, parity;
        begin
            {a,b,c,d} = inWord;
            // Reuse the forward matrix with an inverse-mode pretransform.
            ac = inv ? xtime(xtime(a ^ c)) : 8'h00;
            bd = inv ? xtime(xtime(b ^ d)) : 8'h00;
            a = a ^ ac;
            b = b ^ bd;
            c = c ^ ac;
            d = d ^ bd;
            parity = a ^ b ^ c ^ d;
            mixColumn = {a ^ parity ^ xtime(a ^ b),
                         b ^ parity ^ xtime(b ^ c),
                         c ^ parity ^ xtime(c ^ d),
                         d ^ parity ^ xtime(d ^ a)};
        end
    endfunction

    // Expand up to K10 once before decryption. Then advance a single round
    // key at a time in reverse order as InvCipher consumes the round keys.
    wire reverseKey = decrypt && !prepare;
    wire [31:0] w0 = keyReg[127:96];
    wire [31:0] w1 = keyReg[95:64];
    wire [31:0] w2 = keyReg[63:32];
    wire [31:0] w3 = keyReg[31:0];
    wire [31:0] tail = reverseKey ? (w3 ^ w2) : w3;
    wire [31:0] rotated = {tail[23:0], tail[31:24]};
    wire [7:0] keyByte = rotated[31 - index[1:0]*8 -: 8];

    // ShiftRows gathers source bytes by row and column at the lookup port.
    wire [1:0] rowIndex = index[1:0];
    wire [1:0] columnIndex = index[3:2];
    wire [1:0] sourceColumn = decrypt ? columnIndex - rowIndex
                                      : columnIndex + rowIndex;
    wire [3:0] sourceByte = {sourceColumn,rowIndex};
    wire [7:0] stateByte = stateReg[127 - sourceByte*8 -: 8];
    wire [7:0] lookupResult;
    aes_substitution uLookup (
        .byteIn(phase == KEY_SUB ? keyByte : stateByte),
        .inverse(decrypt && phase == SUB_BYTES),
        .value(lookupResult)
    );

    wire [3:0] constantIndex = reverseKey ? roundIndex : roundIndex + 4'd1;
    wire [31:0] transform = subWord ^ {roundConstant(constantIndex),24'd0};
    wire [31:0] n0 = w0 ^ transform;
    wire [31:0] n1 = w1 ^ (reverseKey ? w0 : n0);
    wire [31:0] n2 = w2 ^ (reverseKey ? w1 : n1);
    wire [31:0] n3 = w3 ^ (reverseKey ? w2 : n2);
    wire [127:0] nextKey = {n0,n1,n2,n3};

    wire lastRound = decrypt ? roundIndex == 0 : roundIndex == 10;
    wire [31:0] lane = substituted[127:96];
    wire [31:0] keyColumn = keyReg[127 - index[1:0]*32 -: 32];
    wire [31:0] withKey = lane ^ keyColumn;
    wire [31:0] mixed = mixColumn(decrypt ? withKey : lane, decrypt);
    wire [31:0] nextColumn = lastRound ? withKey
                                     : (decrypt ? mixed : mixed ^ keyColumn);

    assign blockOut = stateReg;

    always @(posedge clk) begin
        if (rst) begin
            phase <= IDLE;
            ready <= 0;
            index <= 0;
            roundIndex <= 0;
            decrypt <= 0;
            prepare <= 0;
            stateReg <= 0;
            keyReg <= 0;
            subWord <= 0;
            substituted <= 0;
        end else begin
            ready <= 0;
            case (phase)
                IDLE: if (start) begin
                    decrypt <= inverse;
                    prepare <= inverse;
                    roundIndex <= 0;
                    index <= 0;
                    stateReg <= inverse ? blockIn : (blockIn ^ keyIn);
                    keyReg <= keyIn;
                    phase <= KEY_SUB;
                end
                KEY_SUB: begin
                    subWord <= {subWord[23:0],lookupResult};
                    index <= index + 1'b1;
                    if (index == 3) begin
                        index <= 0;
                        phase <= KEY_STEP;
                    end
                end
                KEY_STEP: begin
                    keyReg <= nextKey;
                    roundIndex <= reverseKey ? roundIndex - 1'b1 : roundIndex + 1'b1;
                    if (prepare) begin
                        if (roundIndex == 9) begin
                            stateReg <= stateReg ^ nextKey;
                            prepare <= 0;
                        end
                        phase <= KEY_SUB;
                    end else begin
                        phase <= SUB_BYTES;
                    end
                end
                SUB_BYTES: begin
                    substituted <= {substituted[119:0],lookupResult};
                    index <= index + 1'b1;
                    if (index == 15) begin
                        index <= 0;
                        phase <= COLUMNS;
                    end
                end
                COLUMNS: begin
                    stateReg <= {stateReg[95:0],nextColumn};
                    substituted <= {substituted[95:0],32'b0};
                    index <= index + 1'b1;
                    if (index == 3) begin
                        index <= 0;
                        if (lastRound) begin
                            ready <= 1;
                            phase <= IDLE;
                            keyReg <= 0;
                            subWord <= 0;
                        end else begin
                            phase <= KEY_SUB;
                        end
                    end
                end
                default: phase <= IDLE;
            endcase
        end
    end
endmodule

// The address MSB selects the inverse table. Values follow the public
// AES standard, NIST FIPS 197, Tables 4 and 6.
module aes_substitution (
    input  wire [7:0] byteIn,
    input  wire       inverse,
    output reg  [7:0] value
);
    always @* begin
        case ({inverse,byteIn})
            9'h000: value = 8'h63;
            9'h001: value = 8'h7c;
            9'h002: value = 8'h77;
            9'h003: value = 8'h7b;
            9'h004: value = 8'hf2;
            9'h005: value = 8'h6b;
            9'h006: value = 8'h6f;
            9'h007: value = 8'hc5;
            9'h008: value = 8'h30;
            9'h009: value = 8'h01;
            9'h00a: value = 8'h67;
            9'h00b: value = 8'h2b;
            9'h00c: value = 8'hfe;
            9'h00d: value = 8'hd7;
            9'h00e: value = 8'hab;
            9'h00f: value = 8'h76;
            9'h010: value = 8'hca;
            9'h011: value = 8'h82;
            9'h012: value = 8'hc9;
            9'h013: value = 8'h7d;
            9'h014: value = 8'hfa;
            9'h015: value = 8'h59;
            9'h016: value = 8'h47;
            9'h017: value = 8'hf0;
            9'h018: value = 8'had;
            9'h019: value = 8'hd4;
            9'h01a: value = 8'ha2;
            9'h01b: value = 8'haf;
            9'h01c: value = 8'h9c;
            9'h01d: value = 8'ha4;
            9'h01e: value = 8'h72;
            9'h01f: value = 8'hc0;
            9'h020: value = 8'hb7;
            9'h021: value = 8'hfd;
            9'h022: value = 8'h93;
            9'h023: value = 8'h26;
            9'h024: value = 8'h36;
            9'h025: value = 8'h3f;
            9'h026: value = 8'hf7;
            9'h027: value = 8'hcc;
            9'h028: value = 8'h34;
            9'h029: value = 8'ha5;
            9'h02a: value = 8'he5;
            9'h02b: value = 8'hf1;
            9'h02c: value = 8'h71;
            9'h02d: value = 8'hd8;
            9'h02e: value = 8'h31;
            9'h02f: value = 8'h15;
            9'h030: value = 8'h04;
            9'h031: value = 8'hc7;
            9'h032: value = 8'h23;
            9'h033: value = 8'hc3;
            9'h034: value = 8'h18;
            9'h035: value = 8'h96;
            9'h036: value = 8'h05;
            9'h037: value = 8'h9a;
            9'h038: value = 8'h07;
            9'h039: value = 8'h12;
            9'h03a: value = 8'h80;
            9'h03b: value = 8'he2;
            9'h03c: value = 8'heb;
            9'h03d: value = 8'h27;
            9'h03e: value = 8'hb2;
            9'h03f: value = 8'h75;
            9'h040: value = 8'h09;
            9'h041: value = 8'h83;
            9'h042: value = 8'h2c;
            9'h043: value = 8'h1a;
            9'h044: value = 8'h1b;
            9'h045: value = 8'h6e;
            9'h046: value = 8'h5a;
            9'h047: value = 8'ha0;
            9'h048: value = 8'h52;
            9'h049: value = 8'h3b;
            9'h04a: value = 8'hd6;
            9'h04b: value = 8'hb3;
            9'h04c: value = 8'h29;
            9'h04d: value = 8'he3;
            9'h04e: value = 8'h2f;
            9'h04f: value = 8'h84;
            9'h050: value = 8'h53;
            9'h051: value = 8'hd1;
            9'h052: value = 8'h00;
            9'h053: value = 8'hed;
            9'h054: value = 8'h20;
            9'h055: value = 8'hfc;
            9'h056: value = 8'hb1;
            9'h057: value = 8'h5b;
            9'h058: value = 8'h6a;
            9'h059: value = 8'hcb;
            9'h05a: value = 8'hbe;
            9'h05b: value = 8'h39;
            9'h05c: value = 8'h4a;
            9'h05d: value = 8'h4c;
            9'h05e: value = 8'h58;
            9'h05f: value = 8'hcf;
            9'h060: value = 8'hd0;
            9'h061: value = 8'hef;
            9'h062: value = 8'haa;
            9'h063: value = 8'hfb;
            9'h064: value = 8'h43;
            9'h065: value = 8'h4d;
            9'h066: value = 8'h33;
            9'h067: value = 8'h85;
            9'h068: value = 8'h45;
            9'h069: value = 8'hf9;
            9'h06a: value = 8'h02;
            9'h06b: value = 8'h7f;
            9'h06c: value = 8'h50;
            9'h06d: value = 8'h3c;
            9'h06e: value = 8'h9f;
            9'h06f: value = 8'ha8;
            9'h070: value = 8'h51;
            9'h071: value = 8'ha3;
            9'h072: value = 8'h40;
            9'h073: value = 8'h8f;
            9'h074: value = 8'h92;
            9'h075: value = 8'h9d;
            9'h076: value = 8'h38;
            9'h077: value = 8'hf5;
            9'h078: value = 8'hbc;
            9'h079: value = 8'hb6;
            9'h07a: value = 8'hda;
            9'h07b: value = 8'h21;
            9'h07c: value = 8'h10;
            9'h07d: value = 8'hff;
            9'h07e: value = 8'hf3;
            9'h07f: value = 8'hd2;
            9'h080: value = 8'hcd;
            9'h081: value = 8'h0c;
            9'h082: value = 8'h13;
            9'h083: value = 8'hec;
            9'h084: value = 8'h5f;
            9'h085: value = 8'h97;
            9'h086: value = 8'h44;
            9'h087: value = 8'h17;
            9'h088: value = 8'hc4;
            9'h089: value = 8'ha7;
            9'h08a: value = 8'h7e;
            9'h08b: value = 8'h3d;
            9'h08c: value = 8'h64;
            9'h08d: value = 8'h5d;
            9'h08e: value = 8'h19;
            9'h08f: value = 8'h73;
            9'h090: value = 8'h60;
            9'h091: value = 8'h81;
            9'h092: value = 8'h4f;
            9'h093: value = 8'hdc;
            9'h094: value = 8'h22;
            9'h095: value = 8'h2a;
            9'h096: value = 8'h90;
            9'h097: value = 8'h88;
            9'h098: value = 8'h46;
            9'h099: value = 8'hee;
            9'h09a: value = 8'hb8;
            9'h09b: value = 8'h14;
            9'h09c: value = 8'hde;
            9'h09d: value = 8'h5e;
            9'h09e: value = 8'h0b;
            9'h09f: value = 8'hdb;
            9'h0a0: value = 8'he0;
            9'h0a1: value = 8'h32;
            9'h0a2: value = 8'h3a;
            9'h0a3: value = 8'h0a;
            9'h0a4: value = 8'h49;
            9'h0a5: value = 8'h06;
            9'h0a6: value = 8'h24;
            9'h0a7: value = 8'h5c;
            9'h0a8: value = 8'hc2;
            9'h0a9: value = 8'hd3;
            9'h0aa: value = 8'hac;
            9'h0ab: value = 8'h62;
            9'h0ac: value = 8'h91;
            9'h0ad: value = 8'h95;
            9'h0ae: value = 8'he4;
            9'h0af: value = 8'h79;
            9'h0b0: value = 8'he7;
            9'h0b1: value = 8'hc8;
            9'h0b2: value = 8'h37;
            9'h0b3: value = 8'h6d;
            9'h0b4: value = 8'h8d;
            9'h0b5: value = 8'hd5;
            9'h0b6: value = 8'h4e;
            9'h0b7: value = 8'ha9;
            9'h0b8: value = 8'h6c;
            9'h0b9: value = 8'h56;
            9'h0ba: value = 8'hf4;
            9'h0bb: value = 8'hea;
            9'h0bc: value = 8'h65;
            9'h0bd: value = 8'h7a;
            9'h0be: value = 8'hae;
            9'h0bf: value = 8'h08;
            9'h0c0: value = 8'hba;
            9'h0c1: value = 8'h78;
            9'h0c2: value = 8'h25;
            9'h0c3: value = 8'h2e;
            9'h0c4: value = 8'h1c;
            9'h0c5: value = 8'ha6;
            9'h0c6: value = 8'hb4;
            9'h0c7: value = 8'hc6;
            9'h0c8: value = 8'he8;
            9'h0c9: value = 8'hdd;
            9'h0ca: value = 8'h74;
            9'h0cb: value = 8'h1f;
            9'h0cc: value = 8'h4b;
            9'h0cd: value = 8'hbd;
            9'h0ce: value = 8'h8b;
            9'h0cf: value = 8'h8a;
            9'h0d0: value = 8'h70;
            9'h0d1: value = 8'h3e;
            9'h0d2: value = 8'hb5;
            9'h0d3: value = 8'h66;
            9'h0d4: value = 8'h48;
            9'h0d5: value = 8'h03;
            9'h0d6: value = 8'hf6;
            9'h0d7: value = 8'h0e;
            9'h0d8: value = 8'h61;
            9'h0d9: value = 8'h35;
            9'h0da: value = 8'h57;
            9'h0db: value = 8'hb9;
            9'h0dc: value = 8'h86;
            9'h0dd: value = 8'hc1;
            9'h0de: value = 8'h1d;
            9'h0df: value = 8'h9e;
            9'h0e0: value = 8'he1;
            9'h0e1: value = 8'hf8;
            9'h0e2: value = 8'h98;
            9'h0e3: value = 8'h11;
            9'h0e4: value = 8'h69;
            9'h0e5: value = 8'hd9;
            9'h0e6: value = 8'h8e;
            9'h0e7: value = 8'h94;
            9'h0e8: value = 8'h9b;
            9'h0e9: value = 8'h1e;
            9'h0ea: value = 8'h87;
            9'h0eb: value = 8'he9;
            9'h0ec: value = 8'hce;
            9'h0ed: value = 8'h55;
            9'h0ee: value = 8'h28;
            9'h0ef: value = 8'hdf;
            9'h0f0: value = 8'h8c;
            9'h0f1: value = 8'ha1;
            9'h0f2: value = 8'h89;
            9'h0f3: value = 8'h0d;
            9'h0f4: value = 8'hbf;
            9'h0f5: value = 8'he6;
            9'h0f6: value = 8'h42;
            9'h0f7: value = 8'h68;
            9'h0f8: value = 8'h41;
            9'h0f9: value = 8'h99;
            9'h0fa: value = 8'h2d;
            9'h0fb: value = 8'h0f;
            9'h0fc: value = 8'hb0;
            9'h0fd: value = 8'h54;
            9'h0fe: value = 8'hbb;
            9'h0ff: value = 8'h16;
            9'h100: value = 8'h52;
            9'h101: value = 8'h09;
            9'h102: value = 8'h6a;
            9'h103: value = 8'hd5;
            9'h104: value = 8'h30;
            9'h105: value = 8'h36;
            9'h106: value = 8'ha5;
            9'h107: value = 8'h38;
            9'h108: value = 8'hbf;
            9'h109: value = 8'h40;
            9'h10a: value = 8'ha3;
            9'h10b: value = 8'h9e;
            9'h10c: value = 8'h81;
            9'h10d: value = 8'hf3;
            9'h10e: value = 8'hd7;
            9'h10f: value = 8'hfb;
            9'h110: value = 8'h7c;
            9'h111: value = 8'he3;
            9'h112: value = 8'h39;
            9'h113: value = 8'h82;
            9'h114: value = 8'h9b;
            9'h115: value = 8'h2f;
            9'h116: value = 8'hff;
            9'h117: value = 8'h87;
            9'h118: value = 8'h34;
            9'h119: value = 8'h8e;
            9'h11a: value = 8'h43;
            9'h11b: value = 8'h44;
            9'h11c: value = 8'hc4;
            9'h11d: value = 8'hde;
            9'h11e: value = 8'he9;
            9'h11f: value = 8'hcb;
            9'h120: value = 8'h54;
            9'h121: value = 8'h7b;
            9'h122: value = 8'h94;
            9'h123: value = 8'h32;
            9'h124: value = 8'ha6;
            9'h125: value = 8'hc2;
            9'h126: value = 8'h23;
            9'h127: value = 8'h3d;
            9'h128: value = 8'hee;
            9'h129: value = 8'h4c;
            9'h12a: value = 8'h95;
            9'h12b: value = 8'h0b;
            9'h12c: value = 8'h42;
            9'h12d: value = 8'hfa;
            9'h12e: value = 8'hc3;
            9'h12f: value = 8'h4e;
            9'h130: value = 8'h08;
            9'h131: value = 8'h2e;
            9'h132: value = 8'ha1;
            9'h133: value = 8'h66;
            9'h134: value = 8'h28;
            9'h135: value = 8'hd9;
            9'h136: value = 8'h24;
            9'h137: value = 8'hb2;
            9'h138: value = 8'h76;
            9'h139: value = 8'h5b;
            9'h13a: value = 8'ha2;
            9'h13b: value = 8'h49;
            9'h13c: value = 8'h6d;
            9'h13d: value = 8'h8b;
            9'h13e: value = 8'hd1;
            9'h13f: value = 8'h25;
            9'h140: value = 8'h72;
            9'h141: value = 8'hf8;
            9'h142: value = 8'hf6;
            9'h143: value = 8'h64;
            9'h144: value = 8'h86;
            9'h145: value = 8'h68;
            9'h146: value = 8'h98;
            9'h147: value = 8'h16;
            9'h148: value = 8'hd4;
            9'h149: value = 8'ha4;
            9'h14a: value = 8'h5c;
            9'h14b: value = 8'hcc;
            9'h14c: value = 8'h5d;
            9'h14d: value = 8'h65;
            9'h14e: value = 8'hb6;
            9'h14f: value = 8'h92;
            9'h150: value = 8'h6c;
            9'h151: value = 8'h70;
            9'h152: value = 8'h48;
            9'h153: value = 8'h50;
            9'h154: value = 8'hfd;
            9'h155: value = 8'hed;
            9'h156: value = 8'hb9;
            9'h157: value = 8'hda;
            9'h158: value = 8'h5e;
            9'h159: value = 8'h15;
            9'h15a: value = 8'h46;
            9'h15b: value = 8'h57;
            9'h15c: value = 8'ha7;
            9'h15d: value = 8'h8d;
            9'h15e: value = 8'h9d;
            9'h15f: value = 8'h84;
            9'h160: value = 8'h90;
            9'h161: value = 8'hd8;
            9'h162: value = 8'hab;
            9'h163: value = 8'h00;
            9'h164: value = 8'h8c;
            9'h165: value = 8'hbc;
            9'h166: value = 8'hd3;
            9'h167: value = 8'h0a;
            9'h168: value = 8'hf7;
            9'h169: value = 8'he4;
            9'h16a: value = 8'h58;
            9'h16b: value = 8'h05;
            9'h16c: value = 8'hb8;
            9'h16d: value = 8'hb3;
            9'h16e: value = 8'h45;
            9'h16f: value = 8'h06;
            9'h170: value = 8'hd0;
            9'h171: value = 8'h2c;
            9'h172: value = 8'h1e;
            9'h173: value = 8'h8f;
            9'h174: value = 8'hca;
            9'h175: value = 8'h3f;
            9'h176: value = 8'h0f;
            9'h177: value = 8'h02;
            9'h178: value = 8'hc1;
            9'h179: value = 8'haf;
            9'h17a: value = 8'hbd;
            9'h17b: value = 8'h03;
            9'h17c: value = 8'h01;
            9'h17d: value = 8'h13;
            9'h17e: value = 8'h8a;
            9'h17f: value = 8'h6b;
            9'h180: value = 8'h3a;
            9'h181: value = 8'h91;
            9'h182: value = 8'h11;
            9'h183: value = 8'h41;
            9'h184: value = 8'h4f;
            9'h185: value = 8'h67;
            9'h186: value = 8'hdc;
            9'h187: value = 8'hea;
            9'h188: value = 8'h97;
            9'h189: value = 8'hf2;
            9'h18a: value = 8'hcf;
            9'h18b: value = 8'hce;
            9'h18c: value = 8'hf0;
            9'h18d: value = 8'hb4;
            9'h18e: value = 8'he6;
            9'h18f: value = 8'h73;
            9'h190: value = 8'h96;
            9'h191: value = 8'hac;
            9'h192: value = 8'h74;
            9'h193: value = 8'h22;
            9'h194: value = 8'he7;
            9'h195: value = 8'had;
            9'h196: value = 8'h35;
            9'h197: value = 8'h85;
            9'h198: value = 8'he2;
            9'h199: value = 8'hf9;
            9'h19a: value = 8'h37;
            9'h19b: value = 8'he8;
            9'h19c: value = 8'h1c;
            9'h19d: value = 8'h75;
            9'h19e: value = 8'hdf;
            9'h19f: value = 8'h6e;
            9'h1a0: value = 8'h47;
            9'h1a1: value = 8'hf1;
            9'h1a2: value = 8'h1a;
            9'h1a3: value = 8'h71;
            9'h1a4: value = 8'h1d;
            9'h1a5: value = 8'h29;
            9'h1a6: value = 8'hc5;
            9'h1a7: value = 8'h89;
            9'h1a8: value = 8'h6f;
            9'h1a9: value = 8'hb7;
            9'h1aa: value = 8'h62;
            9'h1ab: value = 8'h0e;
            9'h1ac: value = 8'haa;
            9'h1ad: value = 8'h18;
            9'h1ae: value = 8'hbe;
            9'h1af: value = 8'h1b;
            9'h1b0: value = 8'hfc;
            9'h1b1: value = 8'h56;
            9'h1b2: value = 8'h3e;
            9'h1b3: value = 8'h4b;
            9'h1b4: value = 8'hc6;
            9'h1b5: value = 8'hd2;
            9'h1b6: value = 8'h79;
            9'h1b7: value = 8'h20;
            9'h1b8: value = 8'h9a;
            9'h1b9: value = 8'hdb;
            9'h1ba: value = 8'hc0;
            9'h1bb: value = 8'hfe;
            9'h1bc: value = 8'h78;
            9'h1bd: value = 8'hcd;
            9'h1be: value = 8'h5a;
            9'h1bf: value = 8'hf4;
            9'h1c0: value = 8'h1f;
            9'h1c1: value = 8'hdd;
            9'h1c2: value = 8'ha8;
            9'h1c3: value = 8'h33;
            9'h1c4: value = 8'h88;
            9'h1c5: value = 8'h07;
            9'h1c6: value = 8'hc7;
            9'h1c7: value = 8'h31;
            9'h1c8: value = 8'hb1;
            9'h1c9: value = 8'h12;
            9'h1ca: value = 8'h10;
            9'h1cb: value = 8'h59;
            9'h1cc: value = 8'h27;
            9'h1cd: value = 8'h80;
            9'h1ce: value = 8'hec;
            9'h1cf: value = 8'h5f;
            9'h1d0: value = 8'h60;
            9'h1d1: value = 8'h51;
            9'h1d2: value = 8'h7f;
            9'h1d3: value = 8'ha9;
            9'h1d4: value = 8'h19;
            9'h1d5: value = 8'hb5;
            9'h1d6: value = 8'h4a;
            9'h1d7: value = 8'h0d;
            9'h1d8: value = 8'h2d;
            9'h1d9: value = 8'he5;
            9'h1da: value = 8'h7a;
            9'h1db: value = 8'h9f;
            9'h1dc: value = 8'h93;
            9'h1dd: value = 8'hc9;
            9'h1de: value = 8'h9c;
            9'h1df: value = 8'hef;
            9'h1e0: value = 8'ha0;
            9'h1e1: value = 8'he0;
            9'h1e2: value = 8'h3b;
            9'h1e3: value = 8'h4d;
            9'h1e4: value = 8'hae;
            9'h1e5: value = 8'h2a;
            9'h1e6: value = 8'hf5;
            9'h1e7: value = 8'hb0;
            9'h1e8: value = 8'hc8;
            9'h1e9: value = 8'heb;
            9'h1ea: value = 8'hbb;
            9'h1eb: value = 8'h3c;
            9'h1ec: value = 8'h83;
            9'h1ed: value = 8'h53;
            9'h1ee: value = 8'h99;
            9'h1ef: value = 8'h61;
            9'h1f0: value = 8'h17;
            9'h1f1: value = 8'h2b;
            9'h1f2: value = 8'h04;
            9'h1f3: value = 8'h7e;
            9'h1f4: value = 8'hba;
            9'h1f5: value = 8'h77;
            9'h1f6: value = 8'hd6;
            9'h1f7: value = 8'h26;
            9'h1f8: value = 8'he1;
            9'h1f9: value = 8'h69;
            9'h1fa: value = 8'h14;
            9'h1fb: value = 8'h63;
            9'h1fc: value = 8'h55;
            9'h1fd: value = 8'h21;
            9'h1fe: value = 8'h0c;
            9'h1ff: value = 8'h7d;
            default: value = 8'h00;
        endcase
    end
endmodule

`default_nettype wire
