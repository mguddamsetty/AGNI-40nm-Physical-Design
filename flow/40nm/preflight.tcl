# Run with tclsh. Verifies paths and Tcl syntax completeness without an EDA license.
set here [file dirname [file normalize [info script]]]
foreach path [glob -directory $here *.tcl] {
    set channel [open $path r]
    set valid [info complete [read $channel]]
    close $channel
    if {!$valid} {error "Incomplete Tcl file: $path"}
}
source [file join $here common.tcl]
foreach f [concat $gdsLibs [list $technology $layerMap $gdsMap]] {
    requireFile $f
}
foreach corner $views {requireFile $rcTable($corner)}
foreach name {
    dcPower iccCorner voltageAreas macroPlan powerGrid clockRules
    finalCells extraction lvsSource railChecks ptCorner
} {requireFile $hook($name)}
if {![llength $ndms] || ![llength $gdsLibs]} {error "Supply NDM and stream reference libraries"}
foreach ndm $ndms {
    if {![file exists $ndm] || ![file readable $ndm]} {error "Missing NDM: $ndm"}
}
if {[llength $routingLayers] != 7} {error "Select the seven routing layers from your kit"}
if {$ecoFile ne ""} {requireFile $ecoFile}
puts "Preflight passed for $top. [llength $rtlFiles] RTL files, [dict size $scenarios] scenarios."
