# Compare the fixed 09e5e8a source with captured-command validation only.
set_param general.maxThreads 2
set source_root $::env(SOURCE_ROOT)
set output_root $::env(PROBE_OUT)
set top $::env(PROBE_TOP)
file mkdir $output_root
read_verilog -sv [file join $source_root rtl ${top}.sv]
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context -generic BURST_BEATS=64
create_clock -name clk -period 4 [get_ports clk]
set_input_delay 0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
report_utilization -file [file join $output_root utilization.rpt]
report_timing_summary -file [file join $output_root timing.rpt]
report_timing -max_paths 30 -file [file join $output_root paths.rpt]
report_timing -to [get_cells busy_reg] -max_paths 20 -file [file join $output_root busy_paths.rpt]
report_timing -from [get_ports {cmd_addr* cmd_bytes*}] -to [get_cells busy_reg] -max_paths 20 -file [file join $output_root cmd_to_busy.rpt]
puts "COMPLETE: $top standalone synthesis"
