# vivado -mode batch -source scripts/round_prepare_probe.tcl -tclargs TOP PACKAGE OUTPUT_DIR
if {$argc != 3} {error "Expected TOP, PACKAGE, and OUTPUT_DIR"}
set top [lindex $argv 0]
if {$top ni {round_prepare_probe round_prepare_full_probe}} {error "Invalid top"}
set package_file [file normalize [lindex $argv 1]]
set output [file normalize [lindex $argv 2]]
set root [file normalize [file join [file dirname [info script]] ..]]
file mkdir $output
cd $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
create_project -in_memory -part xck26-sfvc784-2LV-c
read_verilog -sv $package_file
read_verilog -sv [file join $root tests round_prepare_probe.sv]
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 4.000 [get_ports clk]
opt_design
place_design
phys_opt_design
route_design
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 20 -nworst 1 -file [file join $output paths.rpt]
write_checkpoint -force [file join $output routed.dcp]
puts "ROUND_PREPARE_PROBE top=$top package=$package_file setup=[get_property SLACK [get_timing_paths -setup -max_paths 1]]"
