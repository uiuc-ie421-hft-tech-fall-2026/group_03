# Synthesize the RC7 four-engine softmax and its parent baseline independently.
# Usage: vivado -mode batch -source scripts/probe_softmax_exp4.tcl -tclargs baseline|candidate
# This is synthesis-only: no placement, routing, or timing-acceptance claim.
if {$argc != 1} {error "Expected one variant: baseline or candidate"}
set variant [lindex $argv 0]
if {$variant ni {baseline candidate}} {error "Variant must be baseline or candidate"}

set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build softmax-exp4-probe $variant]
file mkdir $output
cd $output

set_param general.maxThreads 2
set_param synth.maxThreads 2
create_project -in_memory -part xck26-sfvc784-2LV-c

set sources [list \
    [file join $root rtl bitnet_float_pkg.sv] \
    [file join $root rtl bitnet_fp32_pkg.sv] \
    [file join $root rtl fp32_fma.sv] \
    [file join $root rtl fp32_exp_negative.sv] \
    [file join $root rtl fp32_divide.sv]]
if {$variant eq "baseline"} {
    set row_source [file join $root docs results rc7-exp4-checks-2026-10-07 softmax_row_engine_baseline.sv]
    set top softmax_row_engine_baseline
    set baseline_ref 52e7748
} else {
    set row_source [file join $root rtl softmax_row_engine.sv]
    set top softmax_row_engine
    set baseline_ref ""
}
lappend sources $row_source
foreach source $sources {read_verilog -sv $source}

set synthesis_start [clock seconds]
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context -flatten_hierarchy rebuilt
set synthesis_elapsed [expr {[clock seconds] - $synthesis_start}]

# This 4.081632653 ns clock represents 245 MHz. Unplaced synthesis timing is
# diagnostic only; constrained register-to-register paths are reported below.
create_clock -name clk -period 4.081632653 [get_ports clk]
report_utilization -file [file join $output utilization.rpt]
report_utilization -hierarchical -file [file join $output utilization_hierarchical.rpt]
report_timing_summary -delay_type max -max_paths 20 -nworst 1 -report_unconstrained \
    -file [file join $output timing_summary.rpt]
set registers [all_registers]
report_timing -from $registers -to $registers -delay_type max -max_paths 20 -nworst 1 \
    -file [file join $output register_to_register_paths.rpt]
write_checkpoint -force [file join $output ${top}_synth.dcp]

# Return a repository-relative path without relying on newer Tcl file subcommands.
proc relative_to_root {root path} {
    set root [file normalize $root]
    set path [file normalize $path]
    set prefix "$root/"
    if {[string first $prefix $path] != 0} {error "Path is outside the repository root: $path"}
    return [string range $path [string length $prefix] end]
}

# Parse the flat report; the separate hierarchical report is retained for inspection.
proc first_resource {report expression} {
    set channel [open $report r]
    set value ""
    while {[gets $channel line] >= 0} {
        if {[regexp $expression $line -> found]} {set value $found; break}
    }
    close $channel
    if {$value eq ""} {error "Could not parse utilization row from $report: $expression"}
    return $value
}
set utilization_file [file join $output utilization.rpt]
set lut [first_resource $utilization_file {^\|\s*CLB LUTs\*?\s*\|\s*([0-9]+)}]
set registers_used [first_resource $utilization_file {^\|\s*CLB Registers\s*\|\s*([0-9]+)}]
set bram36 [first_resource $utilization_file {^\|\s*RAMB36/FIFO\*?\s*\|\s*([0-9]+)}]
set bram18 [first_resource $utilization_file {^\|\s*RAMB18\s*\|\s*([0-9]+)}]
set dsp [first_resource $utilization_file {^\|\s*DSPs\s*\|\s*([0-9]+)}]
set bram36_equivalent [expr {double($bram36) + double($bram18) / 2.0}]

set paths [get_timing_paths -from $registers -to $registers -max_paths 1 -delay_type max]
set setup_slack "null"
if {[llength $paths] > 0} {set setup_slack [get_property SLACK [lindex $paths 0]]}
set source_hashes [dict create]
foreach source $sources {dict set source_hashes [relative_to_root $root $source] [lindex [exec sha256sum $source] 0]}
set baseline_json null
if {$variant eq "baseline"} {set baseline_json "\"$baseline_ref\""}
set result [open [file join $output result.json] w]
puts $result "{"
puts $result "  \"variant\": \"$variant\","
puts $result "  \"top\": \"$top\","
puts $result "  \"baseline_ref\": $baseline_json,"
puts $result "  \"part\": \"xck26-sfvc784-2LV-c\","
puts $result "  \"clock_period_ns\": 4.081632653,"
puts $result "  \"threads\": 2,"
puts $result "  \"synthesis_elapsed_seconds\": $synthesis_elapsed,"
puts $result "  \"utilization\": {\"lut\": $lut, \"registers\": $registers_used, \"bram36\": $bram36, \"bram18\": $bram18, \"bram36_equivalent\": $bram36_equivalent, \"dsp\": $dsp},"
puts $result "  \"worst_register_to_register_setup_slack_ns\": $setup_slack,"
puts $result "  \"reports\": \[\"utilization.rpt\", \"utilization_hierarchical.rpt\", \"timing_summary.rpt\", \"register_to_register_paths.rpt\"\],"
puts $result "  \"checkpoint\": \"${top}_synth.dcp\","
puts $result "  \"source_sha256\": {"
set source_entries [dict size $source_hashes]
set source_index 0
dict for {name hash} $source_hashes {
    incr source_index
    set comma [expr {$source_index < $source_entries ? "," : ""}]
    puts $result "    \"$name\": \"$hash\"$comma"
}
puts $result "  },"
puts $result "  \"timing_status\": \"unplaced synthesis estimate; not timing acceptance\""
puts $result "}"
close $result
puts "SOFTMAX_EXP4_PROBE variant=$variant top=$top lut=$lut registers=$registers_used bram36_equivalent=$bram36_equivalent dsp=$dsp setup_slack_ns=$setup_slack"
