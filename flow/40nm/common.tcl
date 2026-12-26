# Shared by dc_shell, icc2_shell, pt_shell and the portable preflight.
set flowDir [file dirname [file normalize [info script]]]
set root [file normalize [file join $flowDir .. ..]]
set top agni
set sdcFile [file join $root constraints agni.sdc]
set upfFile [file join $root power agni.upf]
proc needEnv {name} {
    if {![info exists ::env($name)] || [string trim $::env($name)] eq ""} {
        error "Set $name before starting this stage"
    }
    return $::env($name)
}
proc requireFile {path} {
    if {![file isfile $path] || ![file readable $path] || [file size $path] == 0} {
        error "Missing or empty input: $path"
    }
    return $path
}
set siteFile [file normalize [needEnv AGNI_SITE]]
set run [file normalize [needEnv AGNI_RUN]]
set synthDir [file join $run dc]
set routeDir [file join $run icc2]
set mapped [file join $synthDir agni.v]
set powerMapped [file join $synthDir agni.upf]
set routed [file join $routeDir agni.v]
source [requireFile $siteFile]
proc siteHook {name} {
    set path [requireFile $::hook($name)]
    puts "Loading site hook $name"
    uplevel #0 [list source $path]
}
proc modePeriods {mode} {
    global sysPeriod cipherPeriod imagePeriod ioPeriod periods
    if {[llength $periods($mode)] != 4} {error "Need four periods for $mode"}
    foreach p $periods($mode) {
        if {![string is double -strict $p] || $p <= 0} {error "Invalid period $p"}
    }
    lassign $periods($mode) sysPeriod cipherPeriod imagePeriod ioPeriod
}
proc freshDir {path} {
    if {[file exists $path]} {error "$path already exists. Select a fresh AGNI_RUN or stage directory."}
    file mkdir $path
}
set rtlFiles {}
foreach path [lsort [glob -directory [file join $root rtl] *.v]] {
    if {[file tail $path] ne "sram256x16.v"} {lappend rtlFiles $path}
}
lappend rtlFiles [requireFile $sramWrapper]
if {[file normalize $sramWrapper] eq [file join $root rtl sram256x16.v]} {
    error "The portable SRAM wrapper targets 45 nm. Supply a 40 nm binding."
}
requireFile $sdcFile
requireFile $upfFile
set coveredSetup 0
set coveredHold 0
set views {}
dict for {scenario entry} $scenarios {
    lassign $entry mode corner setup hold
    if {![llength $cellDb($corner)] || ![llength $extraDb($corner)]} {
        error "Specify standard-cell, SRAM and low-power libraries for $corner"
    }
    modePeriods $mode
    if {$setup} {set coveredSetup 1}
    if {$hold}  {set coveredHold 1}
    foreach f [concat $cellDb($corner) $extraDb($corner)] {requireFile $f}
    if {$corner ni $views} {lappend views $corner}
}
if {!$coveredSetup || !$coveredHold} {error "MCMM requires setup and hold coverage"}
if {$synthCorner ni $views} {error "Synthesis corner missing from MCMM scenarios"}
