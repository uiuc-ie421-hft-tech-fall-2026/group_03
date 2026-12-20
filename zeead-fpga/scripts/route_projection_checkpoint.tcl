# Reuse the accepted standalone shared/DSP synthesis checkpoint at 100 MHz.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build projection-hybrid3-route]
if {[file exists $output]} {error "Inspect existing projection-hybrid3-route before rerunning"}
file mkdir $output
set_param general.maxThreads 2
open_checkpoint [file join $root build matvec-parallel-synth-4-shared matvec_parallel_synth.dcp]
if {[get_property PERIOD [get_clocks]]!=10.0} {error "Expected one 100 MHz clock"}
opt_design
place_design
phys_opt_design
route_design
report_utilization -hierarchical -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
write_checkpoint -force [file join $output routed.dcp]
set setup [get_timing_paths -max_paths 1 -setup]
set hold [get_timing_paths -max_paths 1 -hold]
if {[llength $setup]!=1 || [llength $hold]!=1} {error "Missing timing paths"}
set wns [get_property SLACK $setup]
set whs [get_property SLACK $hold]
set record [open [file join $output result.json] w]
puts $record [format {{"clock_mhz":100,"setup_slack_ns":%s,"hold_slack_ns":%s,"passed":%s,"scope":"Isolated registered shared DSP projection wrapper; not full accelerator timing"}} $wns $whs [expr {$wns>=0 && $whs>=0 ? "true" : "false"}]]
close $record
if {$wns<0 || $whs<0} {error "Projection timing failed WNS=$wns WHS=$whs"}
puts "PASS: isolated shared DSP projection timing WNS=$wns WHS=$whs"
