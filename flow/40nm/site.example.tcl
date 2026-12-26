# Copy outside the source tree. All paths below refer to private, licensed
# deliverables. Replace the directory layout and reference names at your site.
# AGNI_SITE points here. AGNI_RUN selects a fresh per-revision working directory.
set kit [file normalize /path/to/qualified/40nm]
set local [file dirname [file normalize [info script]]]

# Implement module sram256x16 with the port contract in rtl/sram256x16.v.
# Instantiate one characterized 40 nm SRAM per wrapper, including test ties.
set sramWrapper [file join $local sram256x16.v]
set cellFamilies {svt lvt hvt}
foreach corner {ss ff} {
    set cellDb($corner) {}
    foreach family $cellFamilies {
        lappend cellDb($corner) [file join $kit db ${family}_${corner}.db]
    }
    set extraDb($corner) [list [file join $kit db sram_${corner}.db] \
                              [file join $kit db power_cells_${corner}.db]]
    set rcTable($corner) [file join $kit rc ${corner}.tluplus]
}
set synthCorner ss
set technology [file join $kit tech routing.tf]
set layerMap [file join $kit rc layers.map]
set gdsMap [file join $kit stream layers.map]
set ndms {}
set gdsLibs {}
foreach family [concat $cellFamilies sram power_cells] {
    lappend ndms [file join $kit ndm ${family}.ndm]
    lappend gdsLibs [file join $kit stream ${family}.gds]
}
set routingLayers {M1 M2 M3 M4 M5 M6 M7}
set coreOffsetUm 30
set expectedMacros 34
# Four periods in ns, per functional operating mode. Add characterized DVFS
# modes here and implement their rail settings in the scenario hooks below.
set periods(func) {1.0 2.0 4.0 8.0}
set nominalRails(func) {1.18 1.10}
# Entries are mode, PVT/RC view identifier, setup enabled, hold enabled.
set scenarios [dict create func_ss {func ss true false} func_ff {func ff false true}]

# Hooks are Tcl sourced at global scope. Use explicit errors for missing
# assumptions. Each hook can reference the settings above and common.tcl.
foreach hookName {
    dcPower iccCorner voltageAreas macroPlan powerGrid clockRules
    finalCells extraction lvsSource railChecks ptCorner
} {
    set hook($hookName) [file join $local hooks ${hookName}.tcl]
}
# dcPower        Map isolation, switches, level shifters and tie cells.
#                Set power-control case values for the functional timing view.
# iccCorner      Bind current scenario libraries, voltage/temperature and OCV.
# voltageAreas   Define areas, switch rows, boundary/tap cells, I/O pin constraints.
# macroPlan      Populate a dict named macroPlan. Keys are exact macro full_name.
#                Values each contain three fields, cell origin x, y and orientation.
# powerGrid      Bind PG pins, define and compile rings/mesh/straps and check vias.
# clockRules     Apply characterized CTS cells, exceptions, NDR and clock trunk rules.
# finalCells     Insert legal fillers and decaps, finalize density and antenna repairs.
# extraction     From final routing, create $routeDir/agni.<corner>.spef per corner.
# lvsSource      Write complete power-aware SPICE/CDL to $routeDir/agni.cdl.
# railChecks     Run qualified IR/EM checks with approved activity and voltage models.
# ptCorner       Load signoff power intent for the routed hierarchy. Apply mode
#                cases, propagated-voltage settings, derates and uncertainty.
# Optional reviewed ECO Tcl changes. Leave empty for the first implementation.
set ecoFile {}
