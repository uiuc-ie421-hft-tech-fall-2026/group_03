# Resource/logic feasibility only; this does not establish integrated routed timing.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build parallel_head_synth]
file mkdir $output
foreach source {bitnet_board_pkg.sv bitnet_model_pkg.sv bitnet_layer_pkg.sv axi_read_stream.sv axi_write_stream.sv lm_head_round.sv lm_head_dot.sv lm_head_stream_dot.sv lm_head_engine.sv lm_head_dma.sv lm_head_partition_controller.sv lm_head_parallel_dma.sv} {
    read_verilog -sv [file join $root rtl $source]
}
synth_design -top lm_head_parallel_dma -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 10 [get_ports clk]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
write_checkpoint -force [file join $output synthesized.dcp]
