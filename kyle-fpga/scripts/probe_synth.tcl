# Synthesize one module out of context to isolate elaboration or optimization
# blow-ups without paying for a full block-design build.
set root [file normalize [file join [file dirname [info script]] ..]]
set top [lindex $argv 0]
set sources [lrange $argv 1 end]
set_param general.maxThreads [expr {[info exists ::env(PROBE_THREADS)] ? $::env(PROBE_THREADS) : 4}]
puts "PROBE THREADS: [get_param general.maxThreads]"
create_project -in_memory -part xck26-sfvc784-2LV-c
foreach source $sources { read_verilog -sv [file join $root rtl $source] }
set start [clock seconds]
synth_design -top $top -mode out_of_context -flatten_hierarchy rebuilt
puts "ELAPSED: [expr {[clock seconds]-$start}] s"
report_utilization -hierarchical
create_clock -period 10.0 -name probe [get_ports clk]
report_timing_summary -max_paths 1 -file [file join $root build probe-$top-timing.rpt]
set slack [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
puts "PROBE PASS: $top WNS=$slack"
