; AGNI integration exercise. The test harness maps x3FFF to the external
; isolation mask and checks each successive result stored at x4000 onwards.
; All six MMIO pages are accessed by ordinary LC3 load/store instructions.
        .ORIG x3000
        LD  R6, RESULTS
        LD  R1, CIPHER
        LD  R2, IMAGE
        LD  R3, DMA
        LD  R4, XFORM
        AND R7, R7, #0
        ADD R5, R7, #1

; Seed four registers. Switch only idle domains. A suppressed write must
; leave the old value intact when the register becomes accessible again.
        ADD R0, R7, #12
        STR R0, R1, #1
        STR R0, R2, #8
        STR R0, R3, #1
        STR R0, R4, #5

        ADD R0, R7, #2
        STR R0, R6, #-1
        STR R5, R1, #1
        LDR R0, R1, #1
        STR R0, R6, #0          ; isolated cipher slot
        LDR R0, R2, #8
        STR R0, R6, #1          ; image still reachable

        ADD R0, R7, #4
        STR R0, R6, #-1
        STR R5, R2, #8
        LDR R0, R2, #8
        STR R0, R6, #2          ; isolated image threshold
        LDR R0, R1, #1
        STR R0, R6, #3          ; cipher slot preserved

        ADD R0, R7, #8
        STR R0, R6, #-1
        STR R5, R3, #1
        STR R5, R4, #5
        LDR R0, R3, #1
        STR R0, R6, #4          ; isolated DMA source
        LDR R0, R4, #5
        STR R0, R6, #5          ; isolated transform mask
        LDR R0, R2, #8
        STR R0, R6, #6          ; image threshold preserved

        STR R7, R6, #-1
        LDR R0, R3, #1
        STR R0, R6, #7          ; DMA source preserved
        LDR R0, R4, #5
        STR R0, R6, #8          ; transform mask preserved

; Begin two identical samples and a negative image transform. Histogram
; clearing is long enough to overlap the UART, MBIST and local transfers.
        STR R7, R2, #1
        LD  R0, SAMPLE
        STR R0, R2, #2
        STR R0, R2, #2
        ADD R0, R7, #2
        STR R0, R2, #4
        STR R5, R2, #7
        STR R5, R2, #0

        LD  R1, UART
        ADD R0, R7, #8
        STR R0, R1, #2
        LD  R0, SAMPLE
        STR R0, R1, #1
        LD  R1, BIST
        ADD R0, R7, #8
        STR R0, R1, #2
        STR R5, R1, #0

; Move one word between distinct SRAM banks, then route it through
; the word transform via the CPU. Select the result SRAM after completion.
        LD  R0, SRC
        STR R0, R3, #1
        STR R0, R3, #5
        LD  R0, PAYLOAD
        STR R0, R3, #6
        LD  R0, DST
        STR R0, R3, #2
        STR R5, R3, #3
        STR R5, R3, #0
        STR R0, R3, #5
        LDR R0, R3, #6
        STR R0, R6, #9
        STR R7, R4, #1
        STR R0, R4, #2
        STR R5, R4, #4
        STR R5, R4, #6
        STR R5, R4, #0
        STR R7, R4, #1
        LDR R0, R4, #3
        STR R0, R6, #10

; Poll for completion, then store the entire status including error bits.
BWAIT   LDR R0, R1, #0
        AND R3, R0, #2
        BRz BWAIT
        STR R0, R6, #11
        LD  R1, UART
UWAIT   LDR R0, R1, #0
        AND R3, R0, #2
        BRz UWAIT
        STR R0, R6, #12
        LDR R0, R1, #1
        STR R0, R6, #13
        ADD R0, R7, #2
        STR R0, R1, #0
        LDR R0, R1, #0
        STR R0, R6, #14
IWAIT   LDR R0, R2, #0
        AND R3, R0, #2
        BRz IWAIT
        STR R0, R6, #15
        STR R5, R2, #1
        LDR R0, R2, #3
        STR R0, R6, #16
        LD  R0, SAMPLE
        STR R0, R2, #5
        LDR R0, R2, #6
        STR R0, R6, #17
        TRAP x25

RESULTS .FILL x4000
CIPHER  .FILL xF000
IMAGE   .FILL xF100
DMA     .FILL xF200
XFORM   .FILL xF300
UART    .FILL xF400
BIST    .FILL xF500
SAMPLE  .FILL x00A6
SRC     .FILL x00FF
DST     .FILL x0100
PAYLOAD .FILL x5EC3
        .END
