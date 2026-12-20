# Standalone synthesized/unplaced layer-controller probe, 4 ns, two threads.
# vivado -mode batch -source tools/probe_layer_validate.tcl -tclargs baseline|candidate SOURCE
set root [file normalize [file join [file dirname [info script]] ..]]
set label [lindex $argv 0]
set source_file [file normalize [lindex $argv 1]]
if {$argc != 2 || $label ni {baseline candidate} || ![file exists $source_file]} {
    error "Expected baseline|candidate SOURCE"
}
set output [file join $root build layer_validate_probe $label]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
foreach source {bitnet_board_pkg bitnet_model_pkg bitnet_layer_pkg kv_cache_controller multihead_attention_controller} {
    read_verilog -sv [file join $root rtl ${source}.sv]
}
read_verilog -sv $source_file
synth_design -top layer_controller -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name layer_clock -period 4.000 [get_ports clk]
set_input_delay 0 -clock layer_clock [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock layer_clock [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 5 -file [file join $output critical.rpt]
set states [get_cells -hier -filter {NAME =~ FSM_sequential_state_reg* || NAME =~ state_reg*}]
report_timing -from [get_ports {cmd_layer[*] cmd_position[*] cmd_x_addr[*] cmd_y_addr[*] cmd_workspace_addr[*]}] \
    -to $states -max_paths 5 -file [file join $output live-descriptor-to-state.rpt]
if {$label eq "candidate"} {
    foreach {target filename} {descriptor_valid_reg* descriptor-target expected_position_reg* lookup-target} {
        report_timing -to [get_cells -hier -filter "NAME =~ $target"] \
            -max_paths 5 -file [file join $output ${filename}.rpt]
    }
    report_timing -from [get_cells -hier -filter {NAME =~ descriptor_valid_reg* || NAME =~ expected_position_reg* || NAME =~ position_reg*}] \
        -to $states -max_paths 5 -file [file join $output check-target.rpt]
}
