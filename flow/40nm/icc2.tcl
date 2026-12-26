# icc2_shell -f flow/40nm/icc2.tcl
source [file join [file dirname [info script]] common.tcl]
foreach f [concat [list $mapped $powerMapped $technology $layerMap $gdsMap] $gdsLibs] {
    requireFile $f
}
freshDir $routeDir
create_lib -technology $technology -ref_libs $ndms [file join $routeDir agni.ndm]
read_verilog -top $top $mapped
link_block
load_upf $powerMapped
commit_upf

# Pair a characterized PVT view with each extraction corner. The corner hook
# binds voltage, process, temperature and derates for the active scenario.
foreach corner $views {
    create_corner $corner
    current_corner $corner
    read_parasitic_tech -tlup [requireFile $rcTable($corner)] -layermap $layerMap -name rc_$corner
    set_parasitic_parameters -early_spec rc_$corner -late_spec rc_$corner
}
set modes {}
dict for {scenario entry} $scenarios {
    lassign $entry mode corner setup hold
    if {$mode ni $modes} {
        create_mode $mode
        lappend modes $mode
    }
    create_scenario -name $scenario -mode $mode -corner $corner
    current_scenario $scenario
    modePeriods $mode
    source $sdcFile
    siteHook iccCorner
    set_scenario_status -active true -setup $setup -hold $hold $scenario
}
redirect -file [file join $routeDir scenarios.rpt] {report_scenarios}

# Die boundary in micrometres, 2.4 x 2.0 mm less a 0.7 x 0.4 mm notch.
initialize_floorplan -boundary {{0 0} {0 2000} {1700 2000} {1700 1600} {2400 1600} {2400 0}} \
    -core_offset $coreOffsetUm
set_ignored_layers -min_routing_layer [lindex $routingLayers 0] \
    -max_routing_layer [lindex $routingLayers end]
siteHook voltageAreas
siteHook macroPlan
set macros [get_cells -physical_context -filter {is_hard_macro == true}]
if {[sizeof_collection $macros] != $expectedMacros || [dict size $macroPlan] != $expectedMacros} {
    error "Review the macro count and placement map before power planning"
}
foreach_in_collection macro $macros {
    set instance [get_attribute $macro full_name]
    lassign [dict get $macroPlan $instance] x y orient
    if {![string is double -strict $x] || ![string is double -strict $y] || $orient eq ""} {
        error "Missing location or orientation for $instance"
    }
    set_attribute $macro orientation $orient
    set_attribute $macro origin [list $x $y]
}
set_fixed_objects $macros
place_pins -self
siteHook powerGrid
redirect -file [file join $routeDir grid.rpt] {check_pg_connectivity}
redirect -file [file join $routeDir grid_drc.rpt] {check_pg_drc}
save_block -as agni_floorplan

place_opt
redirect -file [file join $routeDir placed.rpt] {report_qor}
redirect -file [file join $routeDir congestion.rpt] {report_congestion}
save_block -as agni_placed
siteHook clockRules
clock_opt
redirect -file [file join $routeDir clock.rpt] {report_clock_qor}
save_block -as agni_cts
route_auto
route_opt
if {$ecoFile ne ""} {
    source [requireFile $ecoFile]
    legalize_placement -incremental
    route_eco
}
siteHook finalCells
redirect -file [file join $routeDir routes.rpt] {check_routes}
redirect -file [file join $routeDir final_grid.rpt] {check_pg_connectivity}
redirect -file [file join $routeDir final_grid_drc.rpt] {check_pg_drc}
redirect -file [file join $routeDir routed.rpt] {report_qor}
save_block
save_lib

# This stream is a candidate for verification. Re-extract and rerun all
# timing, rail and physical checks whenever the layout or fill changes.
write_verilog -exclude {physical_only_cells} $routed
write_def [file join $routeDir agni.def]
write_gds -layer_map $gdsMap -merge_files $gdsLibs [file join $routeDir agni.gds]
requireFile $routed
requireFile [file join $routeDir agni.gds]
siteHook extraction
foreach corner $views {requireFile [file join $routeDir agni.$corner.spef]}
siteHook lvsSource
requireFile [file join $routeDir agni.cdl]
siteHook railChecks
exit
