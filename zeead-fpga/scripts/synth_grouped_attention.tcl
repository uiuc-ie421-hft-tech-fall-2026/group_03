# Standalone resource/timing estimate only; not a board image.
if {$argc!=1 || [lindex $argv 0] ni {2 4}} {error "Usage: -tclargs HEADS (2 or 4)"}
set heads [lindex $argv 0]
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build grouped-attention-synth-$heads]
file mkdir $output
set_param general.maxThreads 2
foreach name {bitnet_float_pkg.sv bitnet_fp32_pkg.sv fp32_fma.sv fp32_exp_negative.sv fp32_divide.sv softmax_row_engine.sv attention_qk_engine.sv attention_group_qk.sv attention_weighted_v.sv attention_group_v.sv attention_group_head.sv} {
    read_verilog -sv [file join $root rtl $name]
}
synth_design -top attention_group_head -part xck26-sfvc784-2LV-c -mode out_of_context -generic HEADS=$heads
create_clock -name clk -period 10 [get_ports clk]
report_utilization -hierarchical -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set result [open [file join $output result.json] w]
puts $result [format {{"heads":%d,"estimated_setup_slack_ns":%.6f,"clock_period_ns":10,"scope":"Standalone synthesis only; no routed or full-design acceptance"}} $heads $wns]
close $result
write_checkpoint -force [file join $output attention.dcp]
puts "COMPLETE: $heads-query complete-attention synthesis, estimated setup slack $wns ns"
