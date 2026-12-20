set_param general.maxThreads 2
set output build/head-signed-columns-synth
file mkdir $output
read_verilog -sv rtl/lm_head_round.sv
read_verilog -sv rtl/lm_head_dot.sv
synth_design -top lm_head_dot -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 10 [get_ports clk]
report_utilization -file $output/utilization.rpt
report_timing_summary -file $output/timing.rpt
write_checkpoint -force $output/synthesized.dcp
exit
