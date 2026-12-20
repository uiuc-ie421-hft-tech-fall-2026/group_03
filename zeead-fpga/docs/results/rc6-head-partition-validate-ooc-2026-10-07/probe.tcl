# Candidate-only, unplaced four-port LM-head partition controller OOC probe.
# From this worktree: vivado -mode batch -source tools/probe_head_partition_validate.tcl
# Two threads, 4 ns; do not run beside a full build.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build head_partition_validate_probe candidate]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
foreach name {bitnet_board_pkg.sv bitnet_model_pkg.sv lm_head_partition_controller.sv} {
    read_verilog -sv [file join $root rtl $name]
}
synth_design -top lm_head_partition_controller -generic {PORTS=4} \
    -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 4.000 [get_ports clk]
set_input_delay 0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 20 -file [file join $output critical.rpt]

# Top-level registers only. Counts below flag name changes or optimization,
# so an empty family report cannot silently be called a timing cut.
set full_rows [get_cells -quiet -filter {NAME =~ saved_rows_full_reg* || NAME =~ saved_first_row_full_reg*}]
set saved_addresses [get_cells -quiet -filter {NAME =~ saved_logits_addr_reg* || NAME =~ child_hidden_addr_reg*}]
set endpoints [get_cells -quiet -filter {NAME =~ row_end_reg* || NAME =~ hidden_end_reg* || NAME =~ logits_end_reg*}]
set decision [get_cells -quiet -filter {
    NAME =~ busy_reg* || NAME =~ state_reg* || NAME =~ FSM_sequential_state_reg* || NAME =~ saved_split_reg*
}]
set saved_split [get_cells -quiet -filter {NAME =~ saved_split_reg*}]
set live_command [get_ports -quiet {
    cmd_rows[*] cmd_first_row[*] cmd_hidden_addr[*] cmd_logits_addr[*] cmd_capture
}]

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
report_family $output full-rows-to-endpoints $full_rows $endpoints
report_family $output endpoints-to-decision $endpoints $decision
report_family $output captured-rows-to-decision $full_rows $decision
report_family $output captured-address-to-overlap-split $saved_addresses $saved_split
report_family $output endpoints-to-overlap-split $endpoints $saved_split
report_family $output live-command-to-decision $live_command $decision
set f [open [file join $output collections.txt] w]
foreach {name collection} [list full_rows $full_rows saved_addresses $saved_addresses \
                              endpoints $endpoints decision $decision saved_split $saved_split \
                              live_command $live_command] {
    puts $f "$name [llength $collection]"
}
close $f
puts "HEAD_PARTITION_VALIDATE_OOC output=$output"
