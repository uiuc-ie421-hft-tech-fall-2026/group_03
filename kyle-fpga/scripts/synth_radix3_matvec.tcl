set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build radix3-matvec-synth]
file mkdir $output
cd $output
set_param general.maxThreads 8
create_project -in_memory -part xck26-sfvc784-2LV-c
foreach source {rtl/ternary_dot.sv rtl/radix3_decode.sv rtl/radix3_matvec.sv tests/radix3_matvec_timing.sv} {
    read_verilog -sv [file join $root $source]
}
synth_design -top radix3_matvec_timing -mode out_of_context -part xck26-sfvc784-2LV-c
create_clock -period 10.000 [get_ports clk]
set_property HD.CLK_SRC BUFGCE_X0Y0 [get_ports clk]
set_false_path -from [get_ports {resetn cmd_* activation_* weight_* result_ready}]
set_false_path -to [all_outputs]
report_utilization -hierarchical -file utilization_synth.rpt
opt_design
place_design
phys_opt_design
route_design
report_utilization -hierarchical -file utilization_route.rpt
report_timing_summary -file timing_route.rpt
write_checkpoint -force radix3_matvec.dcp
set setup [get_timing_paths -max_paths 1 -setup]
set hold [get_timing_paths -max_paths 1 -hold]
if {[llength $setup]==0 || [llength $hold]==0} {error "Missing matvec timing paths"}
set wns [get_property SLACK $setup]
set whs [get_property SLACK $hold]
if {$wns<0 || $whs<0} {error "Radix3 matvec timing failed WNS=$wns WHS=$whs"}
puts "PASS: radix3_matvec routed at 100 MHz WNS=$wns WHS=$whs"
