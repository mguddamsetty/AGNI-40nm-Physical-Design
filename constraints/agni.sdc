# Source as Tcl after linking the hierarchical agni design in DC, ICC2 or PT.
# Units assumed here are ns and pF. Override the periods before sourcing for
# each scenario. Interface budgets must match the parent block and pad library.
if {![info exists sysPeriod]}    { set sysPeriod    1.0 }
if {![info exists cipherPeriod]} { set cipherPeriod 2.0 }
if {![info exists imagePeriod]}  { set imagePeriod  4.0 }
if {![info exists ioPeriod]}     { set ioPeriod     8.0 }

set agniPeriods [list sysClk $sysPeriod cipherClk $cipherPeriod \
                      imageClk $imagePeriod ioClk $ioPeriod]
foreach {agniClock agniPeriod} $agniPeriods {
    if {$agniPeriod <= 0.0} { error "Invalid period for $agniClock" }
    create_clock -name $agniClock -period $agniPeriod [get_ports $agniClock]
    set_clock_uncertainty -setup 0.060 [get_clocks $agniClock]
    set_clock_uncertainty -hold  0.025 [get_clocks $agniClock]
    set_clock_transition 0.045 [get_clocks $agniClock]

    # External reset must meet setup and hold in ALL four domains. Keep all
    # clocks running and reset asserted for at least two edges of each clock.
    # Independently phased integrations need external reset conditioning.
    set_input_delay -clock [get_clocks $agniClock] -add_delay -max 0.18 [get_ports rst]
    set_input_delay -clock [get_clocks $agniClock] -add_delay -min 0.04 [get_ports rst]
}

set agniInputs [get_ports {runEnable isolate[*] instrIn[*] ackInstr dataIn[*] ackData}]
set agniOutputs [get_ports {instrReq instrAddr[*] dataReq dataWrite dataAddr[*] dataOut[*] halted pc[*]}]
set_input_delay -clock [get_clocks sysClk] -max [expr {0.25*$sysPeriod}] $agniInputs
set_input_delay -clock [get_clocks sysClk] -min [expr {0.04*$sysPeriod}] $agniInputs
set_output_delay -clock [get_clocks sysClk] -max [expr {0.25*$sysPeriod}] $agniOutputs
set_output_delay -clock [get_clocks sysClk] -min -0.04 $agniOutputs
set_output_delay -clock [get_clocks ioClk] -max [expr {0.25*$ioPeriod}] [get_ports tx]
set_output_delay -clock [get_clocks ioClk] -min -0.04 [get_ports tx]
set_input_transition 0.050 $agniInputs
set_input_transition 0.050 [get_ports {rst rx}]
set_load 0.020 $agniOutputs
set_load 0.020 [get_ports tx]

# Protect these hierarchical names through elaboration. A changed naming
# convention must stop the run before it can silently drop a CDC constraint.
proc agniRegs {instance signal} {
    set pattern [format {%s/%s_reg*} $instance $signal]
    set regs [get_cells -quiet $pattern]
    if {[sizeof_collection $regs] == 0} {
        error "No registers match $pattern. Check agni hierarchy and naming."
    }
    return $regs
}

# Only the first flop of a two-flop synchronizer sees the asynchronous edge.
# The synchronizer's second stage and all synchronous resets remain timed.
set_false_path -from [get_ports rx] -to [agniRegs uUart rxMeta]
foreach {agniLink agniDst agniT} [list uCipherLink cipherClk $cipherPeriod \
                                      uImageLink imageClk $imagePeriod \
                                      uUartLink ioClk $ioPeriod] {
    set_false_path -from [agniRegs $agniLink issued] -to [agniRegs $agniLink reqMeta]
    set_false_path -from [agniRegs $agniLink completed] -to [agniRegs $agniLink ackMeta]

    # mmio_cdc holds each word during the toggle handshake. Budget 80% of
    # one receiver cycle for each direction, including downstream logic.
    # A clock-group cut here would override the bundled data constraints.
    set agniPayload [agniRegs $agniLink payload]
    set agniResponse [agniRegs $agniLink response]
    set_max_delay [expr {0.80*$agniT}] -from $agniPayload -to [get_clocks $agniDst]
    set_min_delay 0.0 -from $agniPayload -to [get_clocks $agniDst]
    set_max_delay [expr {0.80*$sysPeriod}] -from $agniResponse -to [get_clocks sysClk]
    set_min_delay 0.0 -from $agniResponse -to [get_clocks sysClk]
}
