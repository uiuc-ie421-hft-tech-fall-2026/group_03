# Two-thread 4 ns OOC comparison. SOURCE_ROOT is the immutable 77f3145
# issue-round worktree or this isolated validation candidate.
set_param general.maxThreads 2
set source_root $::env(SOURCE_ROOT)
set output_root $::env(PROBE_OUT)
set top $::env(PROBE_TOP)
file mkdir $output_root
foreach name {bitnet_board_pkg bitnet_model_pkg bitnet_layer_pkg kv_cache_controller multihead_attention_controller layer_controller} {
    read_verilog -sv [file join $source_root rtl ${name}.sv]
}
synth_design -top $top -part xck26-sfvc784-2LV-c -mode out_of_context -generic GROUP_HEADS=4
create_clock -name clk -period 4 [get_ports clk]
report_utilization -file [file join $output_root utilization.rpt]
report_timing_summary -file [file join $output_root timing.rpt]
report_timing -max_paths 30 -file [file join $output_root paths.rpt]
puts "COMPLETE: $top standalone synthesis"
