# Two-thread, 4 ns out-of-context comparison for each AXI stream module.
set_param general.maxThreads 2
set source_root $::env(SOURCE_ROOT)
set output_root $::env(PROBE_OUT)
set top $::env(PROBE_TOP)
file mkdir $output_root
read_verilog -sv [file join $source_root rtl ${top}.sv]
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context -generic BURST_BEATS=64
create_clock -name clk -period 4 [get_ports clk]
report_utilization -file [file join $output_root utilization.rpt]
report_timing_summary -file [file join $output_root timing.rpt]
report_timing -max_paths 30 -file [file join $output_root paths.rpt]
report_timing -to [get_pins -hier -filter {NAME =~ *issue_addr_reg*/D}] -max_paths 10 -file [file join $output_root issue_addr_paths.rpt]
puts "COMPLETE: $top standalone synthesis"
