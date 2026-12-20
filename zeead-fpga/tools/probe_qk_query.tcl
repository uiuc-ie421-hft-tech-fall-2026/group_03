# Standalone QK query capture path comparison, without placement or routing.
# vivado -mode batch -source tools/probe_qk_query.tcl -tclargs baseline|candidate SOURCE
set root [file normalize [file join [file dirname [info script]] ..]]
set label [lindex $argv 0]
set source_file [file normalize [lindex $argv 1]]
if {$argc != 2 || $label ni {baseline candidate} || ![file exists $source_file]} {
    error "Expected baseline|candidate SOURCE"
}
set output [file join $root build qk_query_probe $label]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
read_verilog -sv [file join $root rtl bitnet_float_pkg.sv]
read_verilog -sv [file join $root rtl bitnet_fp32_pkg.sv]
read_verilog -sv $source_file
synth_design -top attention_qk_engine -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -period 4.000 [get_ports clk]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 30 -file [file join $output critical.rpt]
set query_ce [get_pins -hier -filter {REF_PIN_NAME == CE && NAME =~ *query_reg*}]
puts "QUERY_CE_COUNT label=$label count=[llength $query_ce]"
if {[llength $query_ce]} {
    report_timing -to $query_ce -max_paths 10 -file [file join $output query-ce.rpt]
}
puts "QK_QUERY_OOC label=$label setup=[get_property SLACK [get_timing_paths -setup -max_paths 1]]"
