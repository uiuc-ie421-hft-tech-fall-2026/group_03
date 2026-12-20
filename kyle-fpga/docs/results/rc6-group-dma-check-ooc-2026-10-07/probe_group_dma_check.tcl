# Candidate-only, unplaced grouped attention DMA descriptor timing probe.
# Production wrapper instantiates GROUP_HEADS=2; probe HEADS=2 at 4 ns.
# From this worktree: vivado -mode batch -source tools/probe_group_dma_check.tcl
# Two threads; do not run beside a full build.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build group_dma_check_probe candidate]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
foreach name {
    bitnet_float_pkg.sv bitnet_board_pkg.sv bitnet_fp32_pkg.sv
    fp32_fma.sv fp32_exp_negative.sv fp32_divide.sv softmax_row_engine.sv
    attention_qk_engine.sv attention_group_qk.sv attention_weighted_v.sv
    attention_group_v.sv attention_group_head.sv
    axi_read_stream.sv axi_write_stream.sv attention_group_dma.sv
} {
    read_verilog -sv [file join $root rtl $name]
}
synth_design -top attention_group_dma -generic {HEADS=2} \
    -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 4.000 [get_ports clk]
set_input_delay 0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 20 -file [file join $output critical.rpt]

# Use top-level descriptor/decision registers, excluding the reader, writer,
# and grouped attention core. Empty collections are distinguished from a cut.
set addresses [get_cells -quiet -filter {
    NAME =~ q_addr_reg* || NAME =~ k_addr_reg* || NAME =~ v_addr_reg* || NAME =~ y_addr_reg*
}]
set endpoints [get_cells -quiet -filter {
    NAME =~ q_end_reg* || NAME =~ k_end_reg* || NAME =~ v_end_reg* || NAME =~ y_end_reg*
}]
set predicates [get_cells -quiet -filter {NAME =~ *_ok_reg*}]
set decision [get_cells -quiet -filter {
    NAME =~ state_reg* || NAME =~ FSM_sequential_state_reg* || NAME =~ errors_reg* || NAME =~ busy_reg*
}]
set live_address [get_ports -quiet {
    cmd_q_addr[*] cmd_k_addr[*] cmd_v_addr[*] cmd_y_addr[*]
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
report_family $output captured-address-to-endpoints $addresses $endpoints
report_family $output endpoints-to-predicates $endpoints $predicates
report_family $output captured-address-to-predicates $addresses $predicates
report_family $output predicates-to-decision $predicates $decision
report_family $output direct-address-to-decision $addresses $decision
report_family $output live-address-to-decision $live_address $decision
set f [open [file join $output collections.txt] w]
foreach {name collection} [list addresses $addresses endpoints $endpoints \
                              predicates $predicates decision $decision live_address $live_address] {
    puts $f "$name [llength $collection]"
}
close $f
puts "GROUP_DMA_CHECK_OOC output=$output"
