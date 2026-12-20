# Standalone, unplaced OOC comparison for the RMS reducer and RoPE pair.
# vivado -mode batch -source tools/probe_add_align.tcl -tclargs TOP LABEL SOURCE
set root [file normalize [file join [file dirname [info script]] ..]]
set top [lindex $argv 0]
set label [lindex $argv 1]
set source_file [file normalize [lindex $argv 2]]
if {$argc != 3 || $top ni {fp32_cascade_sum bf16_rope_pair} ||
    $label ni {baseline candidate} || ![file exists $source_file]} {
    error "Expected TOP baseline|candidate SOURCE"
}
set output [file join $root build add_align_probe $top $label]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
read_verilog -sv [file join $root rtl bitnet_float_pkg.sv]
read_verilog -sv [file join $root rtl bitnet_fp32_pkg.sv]
read_verilog -sv $source_file
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -period 4.000 [get_ports clk]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 30 -nworst 1 -file [file join $output critical.rpt]
puts "ADD_ALIGN_OOC top=$top label=$label setup=[get_property SLACK [get_timing_paths -setup -max_paths 1]]"
