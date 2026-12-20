# Standalone, unplaced 4 ns OOC comparison of the two targeted datapaths.
# vivado -mode batch -source tools/probe_address_bf16.tcl -tclargs TOP baseline|candidate SOURCE
set root [file normalize [file join [file dirname [info script]] ..]]
set top [lindex $argv 0]
set label [lindex $argv 1]
set source_file [file normalize [lindex $argv 2]]
if {$argc != 3 || $top ni {kv_cache_controller bf16_vector_core bf16_rope_pair} ||
    $label ni {baseline candidate} || ![file exists $source_file]} {
    error "Expected TOP baseline|candidate SOURCE"
}
set output [file join $root build address_bf16_probe $top $label]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
foreach source {bitnet_board_pkg bitnet_model_pkg bitnet_float_pkg bitnet_fp32_pkg} {
    read_verilog -sv [file join $root rtl ${source}.sv]
}
if {$top eq "bf16_vector_core"} {
    foreach source {fp32_divide fp32_sqrt fp32_cascade_sum} {
        read_verilog -sv [file join $root rtl ${source}.sv]
    }
}
read_verilog -sv $source_file
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -period 4.000 [get_ports clk]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 20 -file [file join $output critical.rpt]
switch $top {
    kv_cache_controller {set target *copy_dst_addr_reg*}
    bf16_vector_core {set target *second_partial_q_reg*}
    bf16_rope_pair {set target *products_reg*}
}
set pins [get_pins -hier -filter "REF_PIN_NAME == D && NAME =~ $target"]
puts "TARGET_PIN_COUNT top=$top label=$label count=[llength $pins]"
if {[llength $pins]} {
    report_timing -to $pins -max_paths 10 -file [file join $output target.rpt]
}
puts "ADDRESS_BF16_OOC top=$top label=$label setup=[get_property SLACK [get_timing_paths -setup -max_paths 1]]"
