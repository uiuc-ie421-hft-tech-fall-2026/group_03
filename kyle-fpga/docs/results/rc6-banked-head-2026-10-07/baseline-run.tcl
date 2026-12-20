set_param general.maxThreads 2
read_verilog -sv rtl/lm_head_round.sv
read_verilog -sv rtl/lm_head_stream_dot.sv
synth_design -top lm_head_stream_dot -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 5 [get_ports clk]
report_utilization -file build/stream_dot_probe/utilization.rpt
report_timing_summary -file build/stream_dot_probe/timing.rpt
write_checkpoint -force build/stream_dot_probe/synthesized.dcp
