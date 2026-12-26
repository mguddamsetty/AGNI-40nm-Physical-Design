; The testbench initializes data word x0020 to HANDLER. Data addresses
; share the instruction image for this program. FAIL loops until timeout.
        .ORIG x3000
        LD R0, SEED
        ADD R1, R0, #1
        BRn NEG
        BRnzp FAIL
NEG     NOT R2, R1
        AND R3, R0, R2
        ADD R3, R3, #1
        ADD R3, R1, R3
        BRnp FAIL
        LEA R4, BUFFEREND
        STR R0, R4, #-1
        LDR R5, R4, #-1
        JSR INVERT
        BRzp FAIL
        LEA R7, INVERT
        JSRR R7
        ST R5, SAVE
        LDI R6, PTR
        TRAP x20
        STI R6, PTR
        LD R0, SAVE
        ST R0, FINAL
        TRAP x25
FAIL    BRnzp FAIL
INVERT  NOT R5, R5
        JMP R7
HANDLER ADD R6, R6, #-2
        JMP R7
SEED    .FILL x7FFF
PTR     .FILL SAVE
SAVE    .FILL xDEAD
BUFFER  .FILL x0000
BUFFEREND .FILL x0000
FINAL   .FILL x0000
        .END
