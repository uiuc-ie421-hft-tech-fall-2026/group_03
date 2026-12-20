# Standalone unplaced baseline/candidate finalizer probe, 2 threads at 4 ns.
# Run sequentially from this worktree after the shared Vivado slot is released:
# vivado -mode batch -source tools/probe_lm_head_final_read.tcl -tclargs baseline
# vivado -mode batch -source tools/probe_lm_head_final_read.tcl -tclargs candidate
set root [file normalize [file join [file dirname [info script]] ..]]
set label [lindex $argv 0]
if {$label ni {baseline candidate}} {error "Expected baseline or candidate"}
set revision [string trim [exec git -C $root rev-parse HEAD]]
exec git -C $root merge-base --is-ancestor b8bf7c8b215319d3613838b11ff692a58ba819af HEAD
set output [file join $root build lm_head_final_read_probe $label]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
read_verilog -sv [file join $root rtl lm_head_round.sv]
if {$label eq "baseline"} {
    set source_file [file join $output lm_head_stream_dot_baseline.sv]
    set source [exec git -C $root show 0c4b128:rtl/lm_head_stream_dot.sv]
    set f [open $source_file w]
    puts $f $source
    close $f
} else {
    set source_file [file join $root rtl lm_head_stream_dot.sv]
}
set expected_hash [expr {$label eq "baseline" ?
    "43f22553e8eb4d12926df94521b2eb941ac6eb3a34cffda11a23dcc5d3fd8e8e" :
    "7f6a1e23e20284cefacad984abba1da221b723edd6a0be3f2ce9cacb3023b158"}]
set source_hash [lindex [split [exec sha256sum $source_file]] 0]
if {$source_hash ne $expected_hash} {error "Unexpected RTL source hash $source_hash"}
read_verilog -sv $source_file
synth_design -top lm_head_stream_dot -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 4.000 [get_ports clk]
set_input_delay 0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 20 -file [file join $output critical.rpt]

set column [get_cells -quiet -hier -filter {NAME =~ *final_column_reg*}]
set bank [get_cells -quiet -hier -filter {NAME =~ *final_bank_reg*}]
set operand [get_cells -quiet -hier -filter {NAME =~ *final_operand_reg*}]
set pairs [get_cells -quiet -hier -filter {NAME =~ *pairs*}]
set ram [get_cells -quiet -hier -filter {REF_NAME =~ RAM*}]
set bram [get_cells -quiet -hier -filter {REF_NAME =~ RAMB*}]
set ram_outputs [get_pins -quiet -of_objects $ram -filter {DIRECTION == OUT}]

proc report_family {output label sources targets} {
    set filename [file join $output ${label}.rpt]
    if {![llength $sources] || ![llength $targets]} {
        set f [open $filename w]
        puts $f "NO_OBJECTS: sources=[llength $sources] targets=[llength $targets]"
        close $f
        return
    }
    set paths [get_timing_paths -quiet -setup -from $sources -to $targets -max_paths 1]
    if {![llength $paths]} {
        set f [open $filename w]
        puts $f "NO_PATH: sources=[llength $sources] targets=[llength $targets]"
        close $f
        return
    }
    report_timing -from $sources -to $targets -max_paths 10 -file $filename
}
report_family $output column-to-pairs $column $pairs
report_family $output bank-to-pairs $bank $pairs
report_family $output column-to-operands $column $operand
report_family $output operands-to-pairs $operand $pairs
set filename [file join $output ram-output-to-pairs.rpt]
if {![llength $ram_outputs] || ![llength $pairs]} {
    set f [open $filename w]
    puts $f "NO_OBJECTS: ram_outputs=[llength $ram_outputs] pairs=[llength $pairs]"
    close $f
} else {
    set paths [get_timing_paths -quiet -setup -through $ram_outputs -to $pairs -max_paths 1]
    if {![llength $paths]} {
        set f [open $filename w]
        puts $f "NO_PATH: ram_outputs=[llength $ram_outputs] pairs=[llength $pairs]"
        close $f
    } else {
        report_timing -through $ram_outputs -to $pairs -max_paths 10 -file $filename
    }
}
set f [open [file join $output mapping.txt] w]
puts $f "source=$source_file"
puts $f "revision=$revision"
foreach {name collection} [list column $column bank $bank operand $operand pairs $pairs ram $ram bram $bram ram_outputs $ram_outputs] {
    puts $f "$name [llength $collection]"
}
set primitive_counts [dict create]
foreach cell $ram {
    set type [get_property REF_NAME $cell]
    dict incr primitive_counts $type
}
foreach type [lsort [dict keys $primitive_counts]] {
    puts $f "$type [dict get $primitive_counts $type]"
}
close $f
puts "LM_HEAD_FINAL_READ_OOC output=$output"
