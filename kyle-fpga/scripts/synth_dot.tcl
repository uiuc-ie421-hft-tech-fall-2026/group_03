# Reproducible out-of-context primitive implementation, not a board bitstream.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build synth_dot]
file mkdir $output
cd $output
set_param general.maxThreads 8
create_project -in_memory -part xck26-sfvc784-2LV-c
read_verilog -sv [file join $root rtl ternary_dot.sv]
read_verilog -sv [file join $root tests ternary_dot_timing.sv]
synth_design -top ternary_dot_timing -mode out_of_context -flatten_hierarchy none -part xck26-sfvc784-2LV-c
create_clock -period 5.000 [get_ports clk]
# The fixture has real launch/capture flops around all DUT ports. Only the
# fixture's external paths are excluded; every DUT path including reset/ready
# is timed. This avoids assigning artificial external input clock skew to a
# primitive that will only connect to neighboring synchronous FPGA logic.
set_property HD.CLK_SRC BUFGCE_X0Y0 [get_ports clk]
set_false_path -from [get_ports {resetn in_* out_ready}]
set_false_path -to [all_outputs]
report_utilization -file [file join $output utilization_synth.rpt]
opt_design
place_design
phys_opt_design
route_design
report_utilization -file [file join $output utilization_route.rpt]
report_utilization -hierarchical -file [file join $output utilization_hierarchical.rpt]
report_timing_summary -file [file join $output timing_route.rpt]
write_checkpoint -force [file join $output ternary_dot.dcp]
set worst [get_timing_paths -max_paths 1 -setup]
if {[llength $worst] == 0} { error "No timed register paths" }
set slack [get_property SLACK $worst]
if {$slack < 0} { error "Primitive misses 200 MHz: WNS $slack ns" }
set hold_slack [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
if {$hold_slack < 0} { error "Primitive hold violation: WHS $hold_slack ns" }
puts "PASS: ternary_dot implemented at 200 MHz, WNS $slack ns, WHS $hold_slack ns"
