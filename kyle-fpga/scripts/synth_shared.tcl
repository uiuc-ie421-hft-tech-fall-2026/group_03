# Out-of-context conversion feasibility with registered launch/capture paths.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build synth_shared]
file mkdir $output
cd $output
set_param general.maxThreads 8
create_project -in_memory -part xck26-sfvc784-2LV-c
read_verilog -sv [file join $root rtl bf16_to_shared.sv]
read_verilog -sv [file join $root tests bf16_shared_timing.sv]
synth_design -top bf16_shared_timing -mode out_of_context -flatten_hierarchy none -part xck26-sfvc784-2LV-c
create_clock -period 5.000 [get_ports clk]
set_property HD.CLK_SRC BUFGCE_X0Y0 [get_ports clk]
set_false_path -from [get_ports {resetn in_* out_ready}]
set_false_path -to [all_outputs]
opt_design
place_design
phys_opt_design
route_design
report_utilization -file [file join $output utilization.rpt]
report_utilization -hierarchical -file [file join $output utilization_hierarchical.rpt]
report_timing_summary -file [file join $output timing.rpt]
write_checkpoint -force [file join $output bf16_to_shared.dcp]
set paths [get_timing_paths -max_paths 1 -setup]
if {[llength $paths] == 0} { error "No timed register paths" }
set setup_slack [get_property SLACK $paths]
set hold_slack [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
if {$setup_slack < 0 || $hold_slack < 0} { error "Converter misses 200 MHz: WNS=$setup_slack WHS=$hold_slack" }
puts "PASS: BF16 coefficient converter at 200 MHz, WNS=$setup_slack WHS=$hold_slack"
