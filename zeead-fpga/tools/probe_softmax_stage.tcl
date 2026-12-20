# Candidate-only standalone 4 ns synthesis; launch after full-build workers exit.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build softmax_stage_probe]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
foreach source {bitnet_float_pkg bitnet_fp32_pkg fp32_fma fp32_exp_negative fp32_divide softmax_row_engine} {
    read_verilog -sv [file join $root rtl ${source}.sv]
}
synth_design -top softmax_row_engine -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name softmax_clock -period 4.000 [get_ports clk]
set_input_delay 0 -clock softmax_clock [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock softmax_clock [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 5 -file [file join $output critical.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ reciprocal_reg* || NAME =~ multiply_a_reg*}] \
    -to [get_cells -hier -filter {NAME =~ multiply_split_reg*}] \
    -max_paths 3 -file [file join $output split-products-target.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ multiply_split_reg*}] \
    -to [get_cells -hier -filter {NAME =~ partial_reg*}] \
    -max_paths 3 -file [file join $output multiply-sum-target.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ sum_a_reg* || NAME =~ sum_b_reg*}] \
    -to [get_cells -hier -filter {NAME =~ ordered_reg*}] \
    -max_paths 3 -file [file join $output order-target.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ ordered_reg*}] \
    -to [get_cells -hier -filter {NAME =~ aligned_reg*}] \
    -max_paths 3 -file [file join $output align-target.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ reciprocal_reg* || NAME =~ multiply_a_reg*}] \
    -to [get_cells -hier -filter {NAME =~ partial_reg*}] \
    -max_paths 1 -file [file join $output old-multiply-target.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ sum_a_reg* || NAME =~ sum_b_reg*}] \
    -to [get_cells -hier -filter {NAME =~ aligned_reg*}] \
    -max_paths 1 -file [file join $output old-align-target.rpt]
