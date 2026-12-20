# Two-thread standalone resource/timing probe; no implementation or board image.
set_param general.maxThreads 2
read_verilog -sv rtl/lm_head_round.sv
read_verilog -sv rtl/lm_head_stream_dot.sv
synth_design -top lm_head_stream_dot -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 5 [get_ports clk]
report_utilization -file build/merged_dot_probe/utilization.rpt
report_timing_summary -file build/merged_dot_probe/timing.rpt
report_timing -max_paths 20 -file build/merged_dot_probe/paths.rpt
puts "COMPLETE: merged dot standalone synthesis"
