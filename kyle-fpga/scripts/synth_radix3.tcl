# Standalone decoder feasibility at 200 MHz; does not reconfigure the board.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build radix3-synth]
file mkdir $output
cd $output
set_param general.maxThreads 8
create_project -in_memory -part xck26-sfvc784-2LV-c
read_verilog -sv [file join $root rtl radix3_decode.sv]
read_verilog -sv [file join $root tests radix3_decode_timing.sv]
synth_design -top radix3_decode_timing -mode out_of_context -part xck26-sfvc784-2LV-c
create_clock -period 5.000 [get_ports clk]
set_property HD.CLK_SRC BUFGCE_X0Y0 [get_ports clk]
set_false_path -from [get_ports {resetn in_data* in_valid in_last out_ready}]
set_false_path -to [all_outputs]
report_utilization -hierarchical -file utilization_synth.rpt
opt_design
place_design
phys_opt_design
route_design
report_utilization -hierarchical -file utilization_route.rpt
report_timing_summary -file timing_route.rpt
write_checkpoint -force radix3_decode.dcp
set setup [get_timing_paths -max_paths 1 -setup]
set hold [get_timing_paths -max_paths 1 -hold]
if {[llength $setup]==0 || [llength $hold]==0} {error "Missing decoder timing paths"}
set wns [get_property SLACK $setup]
set whs [get_property SLACK $hold]
if {$wns<0 || $whs<0} {error "Decoder timing failed WNS=$wns WHS=$whs"}
puts "PASS: radix3_decode routed at 200 MHz WNS=$wns WHS=$whs"
