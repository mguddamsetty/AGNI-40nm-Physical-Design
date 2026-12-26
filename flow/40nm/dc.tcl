# dc_shell -f flow/40nm/dc.tcl
source [file join [file dirname [info script]] common.tcl]
freshDir $synthDir
define_design_lib WORK -path [file join $synthDir WORK]
set_app_var target_library $cellDb($synthCorner)
set_app_var link_library [concat [list *] $cellDb($synthCorner) $extraDb($synthCorner)]
if {![analyze -format verilog -define SYNTHESIS $rtlFiles]} {error "RTL analysis failed"}
elaborate $top
current_design $top
if {![link]} {error "Unresolved references in $top"}
load_upf $upfFile
siteHook dcPower
modePeriods func
source $sdcFile
redirect -file [file join $synthDir design.rpt] {check_design}
if {![compile_ultra -no_autoungroup]} {error "Synthesis failed"}
change_names -rules verilog -hierarchy
redirect -file [file join $synthDir area.rpt] {report_area -hierarchy}
redirect -file [file join $synthDir timing.rpt] {report_timing -max_paths 20}
redirect -file [file join $synthDir qor.rpt] {report_qor}
write -format ddc -hierarchy -output [file join $synthDir agni.ddc]
write -format verilog -hierarchy -output $mapped
save_upf $powerMapped
write_sdc [file join $synthDir agni.sdc]
requireFile $mapped
requireFile $powerMapped
exit
