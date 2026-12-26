# Run with openroad -exit flow/load_def.tcl from the project root.
# This imports a placement snapshot. IO shapes and routes remain absent.
set root [file normalize [file join [file dirname [info script]] ..]]
set lefDir [file join $root pdk nangate45 lef]
read_lef -tech [file join $lefDir NangateOpenCellLibrary.tech.lef]
read_lef -library [file join $lefDir NangateOpenCellLibrary.macro.lef]
read_lef -library [file join $lefDir fakeram45_256x16.lef]
set designFile [file join $root physical agni.def]
read_def $designFile
set block [ord::get_db_block]
set f [open $designFile r]
set contents [read $f]
close $f
foreach section {COMPONENTS PINS NETS SPECIALNETS} {
    if {![regexp -line [format {^%s ([0-9]+) ;} $section] $contents match count($section)]} {
        error "Missing DEF section $section"
    }
}
if {[llength [$block getInsts]] != $count(COMPONENTS) ||
    [llength [$block getBTerms]] != $count(PINS) ||
    [llength [$block getNets]] != $count(NETS)+$count(SPECIALNETS)} {
    error "OpenDB import counts differ from the DEF"
}
file mkdir [file join $root build]
write_db [file join $root build agni.odb]
