# Baseline/candidate standalone FMA OOC; launch only after root resource release.
set root [file normalize [file join [file dirname [info script]] ..]]
set label [lindex $argv 0]
if {$label ni {baseline candidate}} {error "Expected baseline or candidate"}
set output [file join $root build fp32_fma_stage_probe $label]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
read_verilog -sv [file join $root rtl bitnet_fp32_pkg.sv]
if {$label eq "baseline"} {
    read_verilog -sv [file join $root build fp32_fma_stage_sim fp32_fma_baseline.sv]
    set top fp32_fma_baseline
} else {
    read_verilog -sv [file join $root rtl fp32_fma.sv]
    set top fp32_fma
}
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name fma_clock -period 4.000 [get_ports clk]
set_input_delay 0 -clock fma_clock [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock fma_clock [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 5 -file [file join $output critical.rpt]
report_timing -from [get_cells -hier -filter {NAME =~ operand_a_reg* || NAME =~ operand_b_reg*}] \
    -to [get_cells -hier -filter {NAME =~ product_reg*}] \
    -max_paths 3 -file [file join $output original-product-target.rpt]
if {$label eq "candidate"} {
    report_timing -from [get_cells -hier -filter {NAME =~ operand_a_reg* || NAME =~ operand_b_reg*}] \
        -to [get_cells -hier -filter {NAME =~ split_product_reg*}] \
        -max_paths 3 -file [file join $output split-product-target.rpt]
    report_timing -from [get_cells -hier -filter {NAME =~ split_product_reg*}] \
        -to [get_cells -hier -filter {NAME =~ product_reg*}] \
        -max_paths 3 -file [file join $output multiply-sum-target.rpt]
}
