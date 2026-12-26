// LC3 user-mode core. Addresses count 16-bit words on both interfaces.
// A rising edge with req && ack transfers one word. Pause prevents starting
// a new fetch. An in-flight fetch and all accesses it triggers still finish.
// Synchronous reset aborts either bus transaction and restarts at x3000.
module lc3 (
    input  wire        clk,
    input  wire        rst,
    input  wire        runEnable,
    input  wire [15:0] instrIn,
    input  wire        ackInstr,
    input  wire [15:0] dataIn,
    input  wire        ackData,
    output wire        instrReq,
    output wire [15:0] instrAddr,
    output wire        dataReq,
    output wire        dataWrite,
    output wire [15:0] dataAddr,
    output wire [15:0] dataOut,
    output wire        halted,
    output reg  [15:0] pc
);
    localparam [2:0] FETCH = 3'd0, EXECUTE = 3'd1, POINTER = 3'd2,
                     LOAD = 3'd3, STORE = 3'd4, VECTOR = 3'd5, STOP = 3'd6;
    localparam [3:0] BR = 4'h0, ADD = 4'h1, LD = 4'h2, ST = 4'h3,
                     JSR = 4'h4, AND_OP = 4'h5, LDR = 4'h6, STR = 4'h7,
                     NOT_OP = 4'h9, LDI = 4'ha, STI = 4'hb, JMP = 4'hc,
                     LEA = 4'he, TRAP = 4'hf;

    reg [2:0] state;
    reg       fetchPending;
    reg [15:0] ir;
    reg [2:0] nzp;
    reg [15:0] regs [0:7];
    reg [15:0] address;
    reg [15:0] writePayload;
    integer i;

    assign instrReq  = !rst && state == FETCH && (runEnable || fetchPending);
    assign instrAddr = pc;
    assign dataReq   = !rst && (state == POINTER || state == LOAD ||
                                state == STORE   || state == VECTOR);
    assign dataWrite = !rst && state == STORE;
    assign dataAddr  = address;
    assign dataOut   = writePayload;
    assign halted    = state == STOP;

    wire [3:0] op = ir[15:12];
    wire [2:0] dr = ir[11:9];
    wire isStore = op == ST || op == STR || op == STI;
    wire [15:0] srcA = regs[ir[8:6]];
    wire [15:0] srcB = regs[isStore ? dr : ir[2:0]];
    wire [15:0] operand = ir[5] ? {{11{ir[4]}}, ir[4:0]} : srcB;

    // The fetch already incremented PC. Use that same PC for relative
    // addressing and link writes. JSRR R7 must see the *old* value of R7.
    wire baseMode = op == LDR || op == STR;
    wire [15:0] base = baseMode ? srcA : pc;
    wire [15:0] offset = baseMode ? {{10{ir[5]}}, ir[5:0]} :
                         op == JSR ? {{5{ir[10]}}, ir[10:0]} :
                                    {{7{ir[8]}}, ir[8:0]};
    wire [15:0] target = base + offset;
    wire takeBranch = |(dr & nzp);

    // One register-file write port. LEA sets NZP here. Transfers to R7
    // by JSR, JSRR or TRAP preserve the previous condition flags.
    wire link = op == JSR || op == TRAP;
    wire writeAlu = op == ADD || op == AND_OP || op == NOT_OP || op == LEA;
    wire commit = (state == EXECUTE && (link || writeAlu)) ||
                  (state == LOAD && ackData);
    wire [2:0] destination = link ? 3'd7 : dr;
    wire [15:0] result = state == LOAD ? dataIn :
                         link          ? pc :
                         op == LEA     ? target :
                         op == NOT_OP  ? ~srcA :
                         op == AND_OP  ? srcA & operand :
                                         srcA + operand;

    always @(posedge clk) begin
        if (rst) begin
            for (i = 0; i < 8; i = i + 1)
                regs[i] <= 16'd0;
            nzp <= 3'b010;
        end else if (commit) begin
            regs[destination] <= result;
            if (!link)
                nzp <= result[15] ? 3'b100 : (result == 0 ? 3'b010 : 3'b001);
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state        <= FETCH;
            fetchPending <= 1'b0;
            pc           <= 16'h3000;
            ir           <= 16'd0;
            address      <= 16'd0;
            writePayload <= 16'd0;
        end else begin
            case (state)
                FETCH: begin
                    fetchPending <= instrReq && !ackInstr;
                    if (instrReq && ackInstr) begin
                        ir    <= instrIn;
                        pc    <= pc + 16'd1;
                        state <= EXECUTE;
                    end
                end
                EXECUTE: begin
                    state <= FETCH;
                    case (op)
                        BR: if (takeBranch) pc <= target;
                        ADD, AND_OP, NOT_OP, LEA: begin end
                        JSR: pc <= ir[11] ? target : srcA;
                        JMP: pc <= srcA;
                        LD, LDR, LDI, ST, STR, STI: begin
                            address <= target;
                            if (isStore)
                                writePayload <= srcB;
                            if (op == LDI || op == STI)
                                state <= POINTER;
                            else
                                state <= isStore ? STORE : LOAD;
                        end
                        TRAP: begin
                            // HALT is local. Other vectors contain an absolute
                            // handler address in the first 256 data words.
                            address <= {8'd0, ir[7:0]};
                            state <= ir[7:0] == 8'h25 ? STOP : VECTOR;
                        end
                        // No supervisor state or exception stack. Stop for
                        // privileged RTI (8) and the reserved opcode (D).
                        default: state <= STOP;
                    endcase
                end
                POINTER: if (ackData) begin
                    address <= dataIn;
                    state   <= op == STI ? STORE : LOAD;
                end
                LOAD, STORE: if (ackData) state <= FETCH;
                VECTOR: if (ackData) begin
                    pc <= dataIn;
                    state <= FETCH;
                end
                STOP: state <= STOP;
                default: state <= STOP;
            endcase
        end
    end
endmodule
