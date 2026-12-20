# Compare weighted-V arithmetic at 4 ns using at most two synthesis threads.
# SOURCE_ROOT selects the fixed 20a7eab baseline or this candidate worktree.
set_param general.maxThreads 2
set source_root $::env(SOURCE_ROOT)
set output_root $::env(PROBE_OUT)
file mkdir $output_root
read_verilog -sv [file join $source_root rtl bitnet_float_pkg.sv]
read_verilog -sv [file join $source_root rtl bitnet_fp32_pkg.sv]
read_verilog -sv [file join $source_root rtl attention_weighted_v.sv]
synth_design -top attention_weighted_v -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 4 [get_ports clk]
report_utilization -file [file join $output_root utilization.rpt]
report_timing_summary -file [file join $output_root timing.rpt]
report_timing -max_paths 30 -file [file join $output_root paths.rpt]
puts "COMPLETE: weighted-V standalone synthesis"
