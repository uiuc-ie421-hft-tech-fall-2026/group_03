# Standalone two-thread synthesis estimate only; no implementation or board image.
set_param general.maxThreads 2
read_verilog -sv rtl/lm_head_round.sv
read_verilog -sv rtl/lm_head_stream_dot.sv
synth_design -top lm_head_stream_dot -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 5 [get_ports clk]
report_utilization -file build/pingpong_dot_probe/utilization.rpt
report_timing_summary -file build/pingpong_dot_probe/timing.rpt
report_timing -max_paths 20 -file build/pingpong_dot_probe/paths.rpt
puts "COMPLETE: ping-pong dot standalone synthesis"
