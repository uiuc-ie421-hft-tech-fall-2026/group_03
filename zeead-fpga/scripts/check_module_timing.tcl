# Short, isolated timing diagnostic; full-design routing remains the release gate.
# vivado -mode batch -source scripts/check_module_timing.tcl -tclargs TOP [PERIOD_NS]
if {$argc < 1 || $argc > 2} {error "Expected TOP and optional PERIOD_NS"}
set top [lindex $argv 0]
if {![regexp {^[a-zA-Z0-9_]+$} $top]} {error "Invalid module name"}
set period [expr {$argc == 2 ? [lindex $argv 1] : 4.0}]
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build timing-$top]
file mkdir $output
cd $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
create_project -in_memory -part xck26-sfvc784-2LV-c
foreach source [glob [file join $root rtl *_pkg.sv]] {read_verilog -sv $source}
foreach source [glob [file join $root rtl *.sv]] {
    if {![string match *_pkg.sv $source]} {read_verilog -sv $source}
}
foreach source [glob [file join $root rtl *.mem]] {add_files $source}
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period $period [get_ports clk]
opt_design
place_design
phys_opt_design
route_design
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 30 -nworst 1 -file [file join $output paths.rpt]
write_checkpoint -force [file join $output routed.dcp]
puts "ISOLATED_TIMING top=$top period=$period setup=[get_property SLACK [get_timing_paths -setup -max_paths 1]] hold=[get_property SLACK [get_timing_paths -hold -max_paths 1]]"
