# Standalone, unplaced 4 ns comparison of the exact LM-head rounder.
# Usage: vivado -mode batch -source tools/probe_round_groups.tcl \
#          -tclargs baseline|candidate /absolute/path/to/lm_head_round.sv
set root [file normalize [file join [file dirname [info script]] ..]]
set label [lindex $argv 0]
set source_file [file normalize [lindex $argv 1]]
if {$label ni {baseline candidate} || ![file exists $source_file]} {
    error "Expected baseline|candidate and an existing RTL source file"
}
set_param general.maxThreads 2
set output [file join $root build round_groups_probe $label]
file mkdir $output
read_verilog -sv $source_file
synth_design -top lm_head_round -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -period 4.000 [get_ports clk]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 10 -file [file join $output critical.rpt]
