# Batch path from sources to a deployable bitstream. Project construction lives
# in create_control_project.tcl so the GUI and this script build the identical
# design; only the run steps below are specific to the unattended build.
# Optional stages allow one synthesis worker while another project routes.
if {$argc>1} {error "Usage: -tclargs all|synth|implement"}
set phase [expr {$argc==0 ? "all" : [lindex $argv 0]}]
if {$phase ni {all synth implement}} {error "Unknown control build phase $phase"}
set build_root [file normalize [file join [file dirname [info script]] ..]]
source [file join $build_root boards kv260 board_config.tcl]
if {$phase eq "implement"} {
    set root $build_root
    set output [file join $root build control]
    exec env -u PYTHONHOME -u LD_LIBRARY_PATH [file join $root .venv bin python] [file join $root tools control_build.py] inputs
    open_project [file join $output project bitnet_control.xpr]
    if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {error "Synthesis is incomplete"}
    if {[get_property STATUS [get_runs impl_1]] ne "Not started"} {
        error "Implementation was already started; inspect its recorded worker before resuming"
    }
} else {
exec env -u PYTHONHOME -u LD_LIBRARY_PATH [file join $build_root .venv bin python] [file join $build_root tools control_build.py] begin
source [file join [file dirname [info script]] create_control_project.tcl]
# Materialize all BD child runs before assigning hooks. Each child executes
# in a separate Vivado process and must receive its own internal thread cap.
create_ip_run [get_files system.bd]
foreach run [get_runs -filter {IS_SYNTHESIS == 1}] {
    set_property STEPS.SYNTH_DESIGN.TCL.PRE [file join $root scripts synth_limits.tcl] $run
}
# Each out-of-context module synthesis peaks near 4 GB, and the design now has
# five SmartConnects. Running more than two at once exhausts memory on a 16 GB
# host, which wedges a worker thread pool instead of failing.
launch_runs synth_1 -jobs [expr {$phase eq "synth" ? 1 : 2}]
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { error "Synthesis failed" }
# A behavioral memory can simulate correctly while consuming thousands of
# registers if its read/write pattern prevents block-RAM inference.
foreach log [glob -nocomplain [file join $output project bitnet_control.runs *_synth_1 runme.log]] {
    set channel [open $log r]
    set synthesis_log [read $channel]
    close $channel
    if {[regexp -line {Applying attribute ram_style.*not inferred as ram|Infeasible attribute ram_style.*block} $synthesis_log]} {
        error "Requested RAM was not inferred; inspect $log before implementation"
    }
}
}
if {$phase eq "synth"} {
    puts "PASS: synthesis complete; implementation and firmware acceptance remain pending"
    close_project
    exit
}
# Recover routing-sensitive arithmetic paths before the unchanged setup/hold
# acceptance gate. Supported by the pinned Vivado 2025.2 implementation flow.
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
set_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore [get_runs impl_1]
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "Implementation failed" }
open_run impl_1
if {[get_property PERIOD [get_clocks clk_pl_0]] != 10.0} { error "PL0 must be timed at the physical 100 MHz" }
set control_clock_pin [get_pins -hier -filter {NAME =~ */control/inst/clk}]
if {[llength $control_clock_pin]!=1} { error "Missing or ambiguous control clock sink" }
set control_clock [get_clocks -of_objects $control_clock_pin]
if {[llength $control_clock]!=1} { error "Missing or ambiguous generated control clock" }
set control_period [get_property PERIOD $control_clock]
if {abs($control_period-1000000000.0/$BITNET_PL_CLOCK_HZ)>0.000501} { error "Wrong generated control clock period" }
set clock_channel [open [file join $output clock.json] w]
puts $clock_channel [format {{"nominal_hz":%d,"input_period_ns":10.0,"output_period_ns":%.6f,"output_clock":"%s"}} \
    $BITNET_PL_CLOCK_HZ $control_period [get_property NAME $control_clock]]
close $clock_channel
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
set setup_slack [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set hold_slack [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
if {$setup_slack < 0 || $hold_slack < 0} { error "Timing failed: WNS=$setup_slack WHS=$hold_slack" }
file copy -force [file join $output project bitnet_control.runs impl_1 system_wrapper.bit] [file join $output bitnet-control.bit]
write_hw_platform -fixed -include_bit -force -file [file join $output bitnet-control.xsa]
exec env -u PYTHONHOME -u LD_LIBRARY_PATH [file join $root .venv bin python] [file join $root tools control_build.py] finish
puts "PASS: board control bitstream built; WNS=$setup_slack WHS=$hold_slack"
