set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root build generation_synth]
file mkdir $out
read_verilog -sv [file join $root rtl generation_controller.sv]
synth_design -top generation_controller -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 10 [get_ports clk]
report_utilization -file [file join $out utilization.rpt]
report_timing_summary -file [file join $out timing.rpt]
write_checkpoint -force [file join $out generation.dcp]
puts "PASS: generation scheduler synthesis; internal timing only"
