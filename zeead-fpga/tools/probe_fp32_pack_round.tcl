# Serialized baseline/candidate registered-function OOC, 4 ns and 2 threads.
set root [file normalize [file join [file dirname [info script]] ..]]
set label [lindex $argv 0]
if {$label ni {baseline candidate}} {error "Expected baseline or candidate"}
set output [file join $root build fp32_pack_round_probe $label]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
if {$label eq "baseline"} {
    read_verilog -sv [file join $root build fp32_pack_round_sim bitnet_fp32_original_pkg.sv]
} else {
    read_verilog -sv [file join $root rtl bitnet_fp32_pkg.sv]
}
read_verilog -sv [file join $root tests fp32_pack_round_probe.sv]
synth_design -top fp32_pack_round_probe -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name pack_clock -period 4.000 [get_ports clk]
set_input_delay 0 -clock pack_clock [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock pack_clock [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 5 -file [file join $output critical.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ shifted_q_reg*retained*}] \
    -to [get_cells -hier -filter {NAME =~ result_reg*}] \
    -max_paths 5 -file [file join $output retained-target.rpt]
