# Out-of-context synthesis of a single module against a chosen part.
#
# Reads only from rtl/ and tests/, writes only to build/probe/. It creates no
# project, instantiates no block design, and does not touch any build directory
# the board flow uses. Safe to run while other work is in progress.
#
# Usage:
#   vivado -mode batch -source scripts/probe_part.tcl -tclargs <part> <top> <src.sv> [src.sv ...]
#
# Examples:
#   vivado -mode batch -source scripts/probe_part.tcl -tclargs \
#       xck26-sfvc784-2LV-c radix3_decode radix3_decode.sv
#   vivado -mode batch -source scripts/probe_part.tcl -tclargs \
#       xcu55c-fsvh2892-2L-e radix3_decode radix3_decode.sv
#
# Environment overrides:
#   PROBE_PERIOD_NS  target clock period, default 4.082 (245 MHz, the KV260 clock)
#   PROBE_CLK_PORT   name of the clock port, default clk
#   PROBE_THREADS    synthesis threads, default 4
#   PROBE_GENERICS   top-level parameter overrides, e.g. "PORTS=4 SHARED_QUANT=1"
#   PROBE_TAG        suffix for report names, to keep variant runs apart
#   PROBE_DEFINES    Verilog macros to define, e.g. "BITNET_CHANNEL_PORTS"
#   PROBE_IMPL       1 = also run opt/place/phys_opt/route after synthesis (off by default)
#   PROBE_PBLOCK     pblock range for PROBE_IMPL, default SLR0 (all cells constrained)
#   PROBE_WATCH      cell-name patterns; PROBE_IMPL reports the worst path through each
#   PROBE_PRE_IMPL   Tcl file sourced after the pblock is made and before opt_design,
#                    for floorplan or fanout experiments (the pblock is probe_pb)
#   PROBE_STRATEGY   "explore" = Explore directives for place, phys_opt and route, plus a
#                    post-route phys_opt (as Performance_ExplorePostRoutePhysOpt does)

set root [file normalize [file join [file dirname [info script]] ..]]

if {[llength $argv] < 3} {
    puts "ERROR: need <part> <top> <source.sv> \[more sources...\]"
    exit 1
}
set part    [lindex $argv 0]
set top     [lindex $argv 1]
set sources [lrange $argv 2 end]

set period   [expr {[info exists ::env(PROBE_PERIOD_NS)] ? $::env(PROBE_PERIOD_NS) : 4.082}]
set clk_port [expr {[info exists ::env(PROBE_CLK_PORT)]  ? $::env(PROBE_CLK_PORT)  : "clk"}]
set threads  [expr {[info exists ::env(PROBE_THREADS)]   ? $::env(PROBE_THREADS)   : 4}]
set generics [expr {[info exists ::env(PROBE_GENERICS)]  ? $::env(PROBE_GENERICS)  : ""}]
set impl     [expr {[info exists ::env(PROBE_IMPL)] && $::env(PROBE_IMPL) eq "1"}]
set pblock_range [expr {[info exists ::env(PROBE_PBLOCK)] ? $::env(PROBE_PBLOCK) : "SLR0"}]

set outdir [file join $root build probe]
file mkdir $outdir

set_param general.maxThreads $threads
set_param synth.maxThreads   $threads

puts "============================================================"
puts "PROBE part=$part top=$top period=${period}ns ([format %.1f [expr {1000.0/$period}]] MHz)"
if {$generics ne ""} { puts "PROBE generics: $generics" }
puts "============================================================"

if {[catch {create_project -in_memory -part $part} err]} {
    puts "PROBE FAIL: cannot target part $part"
    puts "  $err"
    puts "  If the part is unknown, the device family is not installed."
    puts "  If this is a licensing error, the part needs an Alveo/Enterprise license."
    exit 1
}

# $readmemh paths are resolved against the working directory, so .mem sources
# are copied into build/probe/ and synthesis runs from there (same approach as
# scripts/synth_matvec_parallel.tcl).
cd $outdir
foreach src $sources {
    # An absolute path is used as given (e.g. a patched out-of-tree copy);
    # bare names are looked up in rtl/ then tests/.
    if {[file pathtype $src] eq "absolute"} {
        set path $src
    } else {
        set path [file join $root rtl $src]
        if {![file exists $path]} { set path [file join $root tests $src] }
    }
    if {![file exists $path]} {
        puts "PROBE FAIL: source not found in rtl/ or tests/: $src"
        exit 1
    }
    if {[file extension $src] eq ".mem"} {
        file copy -force $path [file join $outdir [file tail $src]]
    } else {
        read_verilog -sv $path
    }
}

set start [clock seconds]
set generic_args {}
if {$generics ne ""} { set generic_args [list -generic $generics] }
if {[info exists ::env(PROBE_DEFINES)]} {
    foreach define $::env(PROBE_DEFINES) { lappend generic_args -verilog_define $define }
}
if {[catch {synth_design -top $top -mode out_of_context -flatten_hierarchy rebuilt {*}$generic_args} err]} {
    puts "PROBE FAIL: synthesis of $top errored on $part"
    puts "  $err"
    exit 1
}
set elapsed [expr {[clock seconds] - $start}]

set tag "${top}-[string map {: _ / _} $part]"
if {$generics ne ""} { append tag "-[string map {{ } _ = {} \" {}} $generics]" }
if {[info exists ::env(PROBE_TAG)] && $::env(PROBE_TAG) ne ""} { append tag "-$::env(PROBE_TAG)" }
report_utilization -hierarchical -file [file join $outdir "util-$tag.rpt"]

# Top-level resource counts, parsed from Vivado's own utilization summary.
# Counting netlist cells directly is wrong: after synthesis each DSP48E2 is
# expanded into 9 sub-primitives (DSP_ALU, DSP_M_DATA, ...), LUT6_2 halves are
# counted separately, and RAMB36/RAMB18 get lumped together.
# BRAM is reported in RAMB36-equivalent tiles (a RAMB18 counts as 0.5).
set util [report_utilization -return_string]
proc probe_util {util label} {
    if {[regexp -line "^\\|\\s*${label}\\s*\\|\\s*(\[0-9.\]+)" $util -> value]} { return $value }
    return "?"
}
set luts  [probe_util $util {CLB LUTs\*?}]
set regs  [probe_util $util {CLB Registers}]
set brams [probe_util $util {Block RAM Tile}]
set urams [probe_util $util {URAM}]
set dsps  [probe_util $util {DSPs}]

set wns "n/a"
if {[llength [get_ports -quiet $clk_port]] == 1} {
    create_clock -period $period -name probe [get_ports $clk_port]
    # Unconstrained I/O in OOC: cut port paths. Naming only the ports (not
    # all_registers) keeps the object count small on large designs.
    set_false_path -from [get_ports -filter "DIRECTION == IN && NAME != $clk_port"]
    set_false_path -to [all_outputs]
    report_timing_summary -max_paths 1 -file [file join $outdir "timing-$tag.rpt"]
    # Worst 20 endpoints, one path each, so path families can be tracked
    # across parameter sweeps even when they are not the single worst path.
    report_timing -max_paths 20 -nworst 1 -path_type summary -file [file join $outdir "paths-$tag.rpt"]
    set paths [get_timing_paths -quiet -max_paths 1 -setup]
    if {[llength $paths] == 1} { set wns [get_property SLACK $paths] }
} else {
    puts "NOTE: no port named '$clk_port'; skipping timing. Set PROBE_CLK_PORT to override."
}

puts "============================================================"
puts "PROBE RESULT"
if {$impl} { puts "  (synthesis estimate below; post-route results follow)" }
puts "  part     $part"
puts "  top      $top"
puts "  LUT      $luts"
puts "  FF       $regs"
puts "  BRAM     $brams (RAMB36 tiles)"
puts "  URAM     $urams"
puts "  DSP      $dsps"
puts "  WNS      $wns ns at ${period}ns"
puts "  synth    ${elapsed}s"
puts "  reports  [file join $outdir util-$tag.rpt]"
puts "============================================================"

# ---------------------------------------------------------------------------
# Optional OOC implementation (PROBE_IMPL=1): opt, place, phys_opt, route,
# with every cell in a pblock (default SLR0). Off by default, so the
# synthesis-only flow above is unchanged.
# ---------------------------------------------------------------------------
if {!$impl} { return }
if {$wns eq "n/a"} { puts "PROBE FAIL: implementation needs the clock port"; exit 1 }

proc probe_summary {rpt} {
    # Design-level WNS / TNS / failing endpoints from report_timing_summary.
    if {[regexp {WNS\(ns\)\s+TNS\(ns\)\s+TNS Failing Endpoints[^\n]*\n[ -]+\n\s*(-?[0-9.]+)\s+(-?[0-9.]+)\s+([0-9]+)} $rpt -> w t f]} {
        return [list $w $t $f]
    }
    return [list ? ? ?]
}
proc probe_path_line {p} {
    if {$p eq ""} { return "none" }
    set dly [get_property DATAPATH_DELAY $p]
    set lg  [get_property DATAPATH_LOGIC_DELAY $p]
    set nt  [get_property DATAPATH_NET_DELAY $p]
    set pct [expr {$dly > 0 ? round(100.0*$nt/$dly) : 0}]
    return "slack [get_property SLACK $p]  [get_property STARTPOINT_PIN $p] -> [get_property ENDPOINT_PIN $p]  levels [get_property LOGIC_LEVELS $p]  delay ${dly} (logic $lg, route $nt = ${pct}%)"
}

# Drive the OOC clock from a real global buffer site inside the pblock's SLR,
# so the clock tree is routed and skew is modelled.
set clk_site ""
foreach s [get_sites -quiet -filter {SITE_TYPE == BUFGCE}] {
    if {[catch {get_slrs -of_objects $s} slr] == 0 && $slr eq $pblock_range} { lappend clk_sites $s }
}
if {[info exists clk_sites]} {
    set clk_site [lindex $clk_sites [expr {[llength $clk_sites]/2}]]
    set_property HD.CLK_SRC $clk_site [get_ports $clk_port]
}
puts "PROBE impl: pblock $pblock_range, clock source [expr {$clk_site eq "" ? "none" : $clk_site}]"

create_pblock probe_pb
resize_pblock probe_pb -add $pblock_range
# Top-level cells cover the whole hierarchy; adding nested cells too would
# re-add children of cells already in the pblock.
add_cells_to_pblock probe_pb [get_cells] -clear_locs

if {[info exists ::env(PROBE_PRE_IMPL)] && $::env(PROBE_PRE_IMPL) ne ""} {
    puts "PROBE impl: sourcing $::env(PROBE_PRE_IMPL)"
    source $::env(PROBE_PRE_IMPL)
}
set steps {opt {opt_design} place {place_design} physopt {phys_opt_design} route {route_design}}
if {[info exists ::env(PROBE_STRATEGY)] && $::env(PROBE_STRATEGY) eq "explore"} {
    set steps {opt {opt_design -directive Explore} place {place_design -directive Explore}
               physopt {phys_opt_design -directive Explore}
               route {route_design -directive Explore -tns_cleanup}
               postroute {phys_opt_design -directive Explore}}
    puts "PROBE impl: strategy explore"
}

set istart [clock seconds]
foreach {step cmd} $steps {
    set t0 [clock seconds]
    if {[catch {eval $cmd} err]} {
        puts "PROBE FAIL: $step errored"
        puts "  $err"
        write_checkpoint -force [file join $outdir "impl-$tag-$step-failed.dcp"]
        exit 1
    }
    puts "PROBE impl: $step done in [expr {[clock seconds]-$t0}]s"
}
set ielapsed [expr {[clock seconds] - $istart}]

write_checkpoint -force [file join $outdir "impl-$tag.dcp"]
report_utilization -hierarchical -file [file join $outdir "impl-util-$tag.rpt"]
report_utilization -pblocks [get_pblocks probe_pb] -file [file join $outdir "impl-util-pblock-$tag.rpt"]
set irpt [report_timing_summary -max_paths 10 -return_string]
set fh [open [file join $outdir "impl-timing-$tag.rpt"] w]; puts $fh $irpt; close $fh
report_timing -max_paths 100 -nworst 1 -path_type summary -file [file join $outdir "impl-paths-$tag.rpt"]
report_route_status -file [file join $outdir "impl-route-$tag.rpt"]

set iutil [report_utilization -return_string]
lassign [probe_summary $irpt] iwns itns ifail
set worst [get_timing_paths -quiet -max_paths 1 -setup]

puts "============================================================"
puts "PROBE IMPL RESULT (post-route, pblock $pblock_range)"
puts "  LUT      [probe_util $iutil {CLB LUTs\*?}]"
puts "  FF       [probe_util $iutil {CLB Registers}]"
puts "  BRAM     [probe_util $iutil {Block RAM Tile}] (RAMB36 tiles)"
puts "  URAM     [probe_util $iutil {URAM}]"
puts "  DSP      [probe_util $iutil {DSPs}]"
puts "  WNS      $iwns ns"
puts "  TNS      $itns ns"
puts "  failing  $ifail endpoints"
puts "  worst    [probe_path_line $worst]"
# PROBE_WATCH: space-separated cell-name patterns. For each, report the worst
# setup path through any matching cell, to track a known suspect path family.
if {[info exists ::env(PROBE_WATCH)]} {
    foreach pat $::env(PROBE_WATCH) {
        set cells [get_cells -quiet -hier -filter "NAME =~ $pat"]
        if {[llength $cells] == 0} { puts "  watch    $pat: no cells match"; continue }
        set p [get_timing_paths -quiet -max_paths 1 -setup -through $cells]
        puts "  watch    $pat ([llength $cells] cells): [probe_path_line $p]"
    }
}
puts "  impl     ${ielapsed}s"
puts "  reports  [file join $outdir impl-*-$tag.rpt]"
puts "============================================================"
