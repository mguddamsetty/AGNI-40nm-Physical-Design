# For each entry in the site scenarios dict:
# AGNI_SCENARIO=func_ss pt_shell -f flow/40nm/pt.tcl
source [file join [file dirname [info script]] common.tcl]
set scenario [needEnv AGNI_SCENARIO]
lassign [dict get $scenarios $scenario] mode corner setup hold
set spef [requireFile [file join $routeDir agni.$corner.spef]]
requireFile $routed
set timingDir [file join $run pt $scenario]
freshDir $timingDir
set_app_var link_path [concat [list *] $cellDb($corner) $extraDb($corner)]
read_verilog $routed
current_design $top
if {![link_design $top]} {error "Incomplete link for $top"}
modePeriods $mode
source $sdcFile
siteHook ptCorner
read_parasitics -format spef $spef
set_propagated_clock [all_clocks]
update_timing -full
redirect -file [file join $timingDir checks.rpt] {check_timing -verbose}
redirect -file [file join $timingDir coverage.rpt] {report_analysis_coverage}
redirect -file [file join $timingDir annotation.rpt] {report_annotated_parasitics -check}
redirect -file [file join $timingDir violations.rpt] {report_constraint -all_violators}
foreach {kind enabled} [list max $setup min $hold] {
    if {!$enabled} {continue}
    redirect -file [file join $timingDir $kind.rpt] {
        report_timing -delay_type $kind -path_type full_clock_expanded \
            -max_paths 50 -nets -transition_time -capacitance -significant_digits 4
    }
    set worst [get_timing_paths -delay_type $kind -max_paths 1]
    if {![sizeof_collection $worst]} {error "No constrained $kind path in $scenario"}
    set slack [get_attribute $worst slack]
    puts "$scenario $kind worst slack: $slack"
    if {$slack < 0} {error "Timing violation in $scenario. Inspect $timingDir."}
}
exit
