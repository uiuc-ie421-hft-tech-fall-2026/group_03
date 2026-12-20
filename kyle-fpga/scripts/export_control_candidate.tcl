# Explicitly export a board-test candidate after the normal timing gate failed.
# Constraints and reports stay unchanged. Packaging must separately opt in.
if {$argc != 1} {error "Usage: -tclargs allowed_negative_setup_ns"}
set root [file normalize [file join [file dirname [info script]] ..]]
source [file join $root boards kv260 board_config.tcl]
set allowance [lindex $argv 0]
set period [expr {1000000000.0/$BITNET_PL_CLOCK_HZ}]
if {![string is double -strict $allowance] || !($allowance >= 0 && $allowance <= 0.05*$period)} {
    error "Setup allowance must be finite and between zero and 5% of the period"
}
set output [file join $root build control]
set_param general.maxThreads 2
exec env -u PYTHONHOME -u LD_LIBRARY_PATH [file join $root .venv bin python] [file join $root tools control_build.py] inputs
open_project [file join $output project bitnet_control.xpr]
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {error "Implementation is incomplete"}
open_run impl_1
set clock_pin [get_pins -hier -filter {NAME =~ */control/inst/clk}]
if {[llength $clock_pin] != 1} {error "Missing or ambiguous control clock pin"}
set control_clock [get_clocks -of_objects $clock_pin]
if {[llength $control_clock] != 1 || abs([get_property PERIOD $control_clock]-$period)>0.000501} {
    error "Generated control clock differs from board configuration"
}
if {[get_property PERIOD [get_clocks clk_pl_0]] != 10.0} {error "Wrong PS input clock"}
set setup [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set hold [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
if {$setup < -$allowance || $hold < 0} {error "Candidate exceeds allowance: setup=$setup hold=$hold"}
# Preserve the canonical timing report, including every reported violation.
file copy -force [file join $output project bitnet_control.runs impl_1 system_wrapper.bit] [file join $output bitnet-control.bit]
write_hw_platform -fixed -include_bit -force -file [file join $output bitnet-control.xsa]
exec env -u PYTHONHOME -u LD_LIBRARY_PATH [file join $root .venv bin python] [file join $root tools control_build.py] finish
puts "BOARD-TEST CANDIDATE ONLY: setup=$setup hold=$hold allowance=$allowance; no timing-closure claim"
close_project
exit
