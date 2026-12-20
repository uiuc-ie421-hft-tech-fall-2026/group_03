set_param general.maxThreads 2
foreach f {bitnet_board_pkg.sv bitnet_model_pkg.sv lm_head_partition_controller.sv} {read_verilog -sv rtl/$f}
synth_design -top lm_head_partition_controller -part xck26-sfvc784-2LV-c -mode out_of_context -generic PORTS=4
create_clock -name clk -period 5 [get_ports clk]
report_utilization -file build/head_select_probe/utilization.rpt
report_timing -max_paths 5 -file build/head_select_probe/timing.rpt
