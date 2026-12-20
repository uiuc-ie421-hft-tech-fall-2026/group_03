# Resume implementation only after its recorded worker is confirmed stopped.
# Saved synthesis/optimization and the original source receipt remain intact.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build control]
set run_dir [file join $output project bitnet_control.runs impl_1]
if {![file exists [file join $run_dir system_wrapper_opt.dcp]]} {
    error "Missing optimized checkpoint; use the normal full build"
}
set marker [file join $run_dir .vivado.begin.rst]
if {[file exists $marker]} {
    set handle [open $marker r]
    set contents [read $handle]
    close $handle
    if {![regexp {Pid="([0-9]+)"} $contents unused worker_pid]} {
        error "Cannot determine the previous worker PID"
    }
    if {![catch {exec kill -0 $worker_pid}]} {
        error "Previous worker PID $worker_pid still exists; inspect it before resuming"
    }
}
cd $root
exec env -u PYTHONHOME -u LD_LIBRARY_PATH [file join $root .venv bin python] -c {
import json
from pathlib import Path
from tools.control_build import sources
root = Path.cwd()
saved = json.loads((root / 'build/control/build-inputs.json').read_text())
if sources(root) != saved:
    raise SystemExit('Saved build inputs differ from current sources; full rebuild required')
}
open_project [file join $output project bitnet_control.xpr]
reset_runs impl_1 -from_step place_design
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "Implementation failed" }
open_run impl_1
if {[get_property PERIOD [get_clocks clk_pl_0]] != 10.0} { error "PL0 must be timed at 100 MHz" }
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
set setup_slack [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set hold_slack [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
if {$setup_slack < 0 || $hold_slack < 0} { error "Timing failed: WNS=$setup_slack WHS=$hold_slack" }
file copy -force [file join $run_dir system_wrapper.bit] [file join $output bitnet-control.bit]
write_hw_platform -fixed -include_bit -force -file [file join $output bitnet-control.xsa]
exec env -u PYTHONHOME -u LD_LIBRARY_PATH [file join $root .venv bin python] [file join $root tools control_build.py] finish
puts "PASS: resumed control bitstream built; WNS=$setup_slack WHS=$hold_slack"
