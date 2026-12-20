# Unplaced, single-lane 4 ns comparison of the radix-3 matvec DMA.
# Usage: vivado -mode batch -source tools/probe_matvec_result.tcl \
#          -tclargs baseline|candidate /absolute/path/to/matvec_dma.sv
set root [file normalize [file join [file dirname [info script]] ..]]
set label [lindex $argv 0]
set dma_source [file normalize [lindex $argv 1]]
if {$label ni {baseline candidate} || ![file exists $dma_source]} {
    error "Expected baseline|candidate and an existing matvec_dma.sv source"
}
set_param general.maxThreads 2
set output [file join $root build matvec_result_probe $label]
file mkdir $output
foreach name {
    bitnet_float_pkg.sv bitnet_board_pkg.sv bitnet_model_pkg.sv
    ternary_dot.sv ternary_matvec.sv radix3_decode.sv radix3_matvec.sv
    bf16_quant_params.sv bf16_quant_element.sv bf16_quantizer.sv
    bf16_mul.sv bf16_projection_scale.sv
    axi_read_stream.sv axi_write_stream.sv
} {
    read_verilog -sv [file join $root rtl $name]
}
read_verilog -sv $dma_source
synth_design -top matvec_dma -part xck26-sfvc784-2LV-c -mode out_of_context \
    -generic {RADIX3=1 EXTERNAL_QUANT=1}
create_clock -period 4.000 [get_ports clk]
set_output_delay -clock [get_clocks clk] -max 0.000 [get_ports m_axi_rready]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 10 -file [file join $output critical.rpt]
report_timing -to [get_ports m_axi_rready] -max_paths 10 -file [file join $output rready.rpt]
