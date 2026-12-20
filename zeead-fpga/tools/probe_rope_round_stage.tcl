# One candidate-only standalone synthesis run; no placed/routed closure claim.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build rope_round_stage_probe]
file mkdir $output
foreach name {rope_frequency.mem rope_atan.mem} {
    file copy -force [file join $root rtl $name] [file join $output $name]
}
cd $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
foreach source {bitnet_float_pkg bitnet_fp32_pkg bitnet_rope_pkg rope_coefficients} {
    read_verilog -sv [file join $root rtl ${source}.sv]
}
synth_design -top rope_coefficients -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name rope_clock -period 4.000 [get_ports clk]
set_input_delay 0 -clock rope_clock [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock rope_clock [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 5 -file [file join $output critical.rpt]
report_timing -to [get_cells -hier -filter {NAME =~ product_split_reg*}] \
    -max_paths 5 -file [file join $output split-product-target.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ product_split_reg*}] \
    -to [get_cells -hier -filter {NAME =~ product_reg*}] \
    -max_paths 3 -file [file join $output sum-target.rpt]
foreach channel {product cos sin} {
    report_timing -from [get_cells -hier -filter "NAME =~ ${channel}_reg* || NAME =~ ${channel}_partial_reg*"] \
        -to [get_cells -hier -filter "NAME =~ ${channel}_leading_reg*"] \
        -max_paths 3 -file [file join $output ${channel}-classify-target.rpt]
    report_timing -from [get_cells -hier -filter "NAME =~ ${channel}_leading_reg*"] \
        -to [get_cells -hier -filter "NAME =~ ${channel}_prepared_reg*"] \
        -max_paths 3 -file [file join $output ${channel}-prepare-target.rpt]
}
