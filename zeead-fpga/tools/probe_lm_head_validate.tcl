# Unplaced candidate-only LM-head DMA timing probe. Do not run alongside a full build.
# From this worktree: vivado -mode batch -source tools/probe_lm_head_validate.tcl
# Two threads, 4 ns. Reports are under build/lm_head_validate_probe/candidate.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build lm_head_validate_probe candidate]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
foreach name {
    bitnet_board_pkg.sv bitnet_model_pkg.sv bitnet_layer_pkg.sv
    axi_read_stream.sv axi_write_stream.sv lm_head_round.sv
    lm_head_dot.sv lm_head_stream_dot.sv lm_head_engine.sv lm_head_dma.sv
} {
    read_verilog -sv [file join $root rtl $name]
}
synth_design -top lm_head_dma -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 4.000 [get_ports clk]
set_input_delay 0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 20 -file [file join $output critical.rpt]

# Only top-level DMA registers: do not mix in engine, reader, or writer state.
set first_rows [get_cells -quiet -filter {NAME =~ first_row_reg*}]
set rows [get_cells -quiet -filter {NAME =~ rows_reg*}]
set captured [get_cells -quiet -filter {
    NAME =~ first_row_reg* || NAME =~ rows_reg* ||
    NAME =~ hidden_addr_reg* || NAME =~ logits_addr_reg* || NAME =~ capture_reg*
}]
set row_end [get_cells -quiet -filter {NAME =~ row_end_reg* || NAME =~ weight_addr_reg*}]
set rows_end [get_cells -quiet -filter {NAME =~ logits_end_reg* || NAME =~ weight_bytes_reg* || NAME =~ logits_bytes_reg*}]
set endpoints [get_cells -quiet -filter {
    NAME =~ row_end_reg* || NAME =~ hidden_end_reg* || NAME =~ logits_end_reg* ||
    NAME =~ weight_addr_reg* || NAME =~ weight_bytes_reg* || NAME =~ logits_bytes_reg*
}]
set states [get_cells -quiet -filter {NAME =~ state_reg* || NAME =~ FSM_sequential_state_reg*}]
set live_rows [get_ports -quiet {cmd_rows[*]}]

# A missing collection or unconstrained family gets an explicit marker, so an
# empty path report is not mistaken for a verified timing cut.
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
report_family $output first-row-to-endpoints $first_rows $row_end
report_family $output rows-to-endpoints $rows $rows_end
report_family $output captured-to-state $captured $states
report_family $output endpoints-to-state $endpoints $states
report_family $output live-cmd-rows-to-state $live_rows $states
set f [open [file join $output collections.txt] w]
foreach {name collection} [list first_row $first_rows rows $rows captured $captured \
                              row_end $row_end rows_end $rows_end endpoints $endpoints \
                              state $states live_cmd_rows $live_rows] {
    puts $f "$name [llength $collection]"
}
close $f
puts "LM_HEAD_VALIDATE_OOC output=$output"
