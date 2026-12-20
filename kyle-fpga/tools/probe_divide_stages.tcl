# Unplaced standalone synthesis at 4 ns; baseline/candidate must run serially.
# Usage: vivado -mode batch -source tools/probe_divide_stages.tcl \
#        -tclargs baseline|candidate /absolute/path/to/fp32_divide.sv
set root [file normalize [file join [file dirname [info script]] ..]]
set label [lindex $argv 0]
set source_file [file normalize [lindex $argv 1]]
if {$label ni {baseline candidate} || ![file exists $source_file]} {
    error "Expected baseline|candidate and an existing divider RTL source file"
}
set_param general.maxThreads 2
set output [file join $root build divide_stages_probe $label]
file mkdir $output
read_verilog -sv [file join $root rtl bitnet_fp32_pkg.sv]
read_verilog -sv $source_file
synth_design -top fp32_divide -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name divider_clock -period 4.000 [get_ports clk]
set_input_delay 0 -clock divider_clock [get_ports {in_valid in_a[*] in_b[*] resetn}]
set_output_delay 0 -clock divider_clock [get_ports {in_ready out_valid out_value[*]}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 10 -file [file join $output critical.rpt]
set normalize_sources [get_ports {in_a[*] in_b[*]}]
if {$label eq "candidate"} {
    set normalize_sources [get_cells -hier -filter {NAME =~ operand_a_reg* || NAME =~ operand_b_reg*}]
}
report_timing -from $normalize_sources \
    -to [get_cells -hier -filter {NAME =~ divisor_reg* || NAME =~ numerator_reg* || NAME =~ exponent_reg*}] \
    -max_paths 5 -file [file join $output normalize-target.rpt]
set quotient_sources [get_cells -hier -filter {NAME =~ quotient_reg* || NAME =~ remainder_reg*}]
set round_targets [get_cells -hier -filter {NAME =~ round_input_reg*}]
if {$label eq "candidate"} {
    report_timing -from $quotient_sources \
        -to [get_cells -hier -filter {NAME =~ round_leading_reg*}] \
        -max_paths 5 -file [file join $output classify-target.rpt]
    set quotient_sources [get_cells -hier -filter {NAME =~ round_leading_reg*}]
}
report_timing -from $quotient_sources -to $round_targets \
    -max_paths 5 -file [file join $output round-target.rpt]
