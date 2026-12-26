; Sum 1 through 10. R1 reaches zero as the loop terminates, then doubles
; as the base address for two observable data-memory stores.
        .ORIG x3000
        AND R0, R0, #0
        ADD R1, R0, #10
LOOP    ADD R0, R0, R1
        ADD R1, R1, #-1
        BRp LOOP
        STR R0, R1, #0
        LDR R2, R1, #0
        ADD R2, R2, #1
        STR R2, R1, #1
        TRAP x25
        .END
