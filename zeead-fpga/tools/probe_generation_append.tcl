# Standalone full-context synthesis of generation token RAM inference.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build generation_append_probe]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
read_verilog -sv [file join $root rtl generation_controller.sv]
synth_design -top generation_controller -part xck26-sfvc784-2LV-c -mode out_of_context -generic CONTEXT=4096
create_clock -period 4.000 [get_ports clk]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 10 -file [file join $output critical.rpt]
puts "TOKEN_RAM_BRAM36_COUNT [llength [get_cells -hier -filter {REF_NAME =~ RAMB36*}]]"
