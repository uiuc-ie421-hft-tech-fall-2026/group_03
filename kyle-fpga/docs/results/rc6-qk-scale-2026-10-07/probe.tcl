# Short, two-thread, standalone QK synthesis probe. No implementation/bitstream.
set root [file normalize [file join [file dirname [info script]] ../../..]]
set out [file join $root build qk-scale-probe]
file mkdir $out
set_param general.maxThreads 2
foreach name {bitnet_float_pkg.sv bitnet_fp32_pkg.sv attention_qk_engine.sv} {
    read_verilog -sv [file join $root rtl $name]
}
synth_design -top attention_qk_engine -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 5 [get_ports clk]
report_utilization -file [file join $out utilization.rpt]
report_timing_summary -file [file join $out timing.rpt]
report_timing -max_paths 20 -file [file join $out paths.rpt]
set f [open [file join $out dsp-cells.txt] w]
foreach c [get_cells -hier -filter {REF_NAME == DSP48E2}] {puts $f $c}
close $f
puts "COMPLETE: standalone QK scale synthesis probe"
