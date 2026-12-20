set root [file normalize [file join [file dirname [info script]] ..]]
if {$argc>3} {error "Usage: -tclargs 2|4 synth|route ?shared_quant:0|1?"}
set ports [expr {$argc>0 ? [lindex $argv 0] : 2}]
set phase [expr {$argc>1 ? [lindex $argv 1] : "route"}]
if {$ports ni {2 4} || $phase ni {synth route}} {error "Invalid ports or phase"}
set shared [expr {$argc>2 ? [lindex $argv 2] : 0}]
if {$shared ni {0 1}} {error "shared_quant must be 0 or 1"}
set output [file join $root build matvec-parallel-synth-$ports]
if {$shared} {append output "-shared"}
file mkdir $output
cd $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
create_project -in_memory -part xck26-sfvc784-2LV-c
foreach source {bitnet_float_pkg bitnet_board_pkg bitnet_model_pkg ternary_dot ternary_matvec radix3_decode radix3_matvec bf16_quant_params bf16_quant_element bf16_quantizer quantized_activation_fanout bf16_shared_quantizer bf16_mul bf16_projection_scale axi_read_stream axi_write_stream matvec_dma matvec_partition_controller matvec_parallel_dma} {
    read_verilog -sv [file join $root rtl $source.sv]
}
foreach rom {quant_scale.mem quant_coeff.mem} {
    file copy -force [file join $root rtl $rom] $rom
}
read_verilog -sv [file join $root tests matvec_parallel_dma_timing.sv]
synth_design -generic [list PORTS=$ports SHARED_QUANT=$shared] -top matvec_parallel_dma_timing -mode out_of_context -part xck26-sfvc784-2LV-c
create_clock -period 10.000 [get_ports clk]
set_property HD.CLK_SRC BUFGCE_X0Y0 [get_ports clk]
set_false_path -from [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_false_path -to [all_outputs]
report_utilization -hierarchical -file utilization_synth.rpt
write_checkpoint -force matvec_parallel_synth.dcp
if {$phase eq "synth"} {
    puts "PASS: $ports-port matvec synthesis; physical timing remains unverified"
    exit
}
opt_design
place_design
phys_opt_design
route_design
report_utilization -hierarchical -file utilization_route.rpt
report_timing_summary -file timing_route.rpt
write_checkpoint -force matvec_parallel.dcp
set setup [get_timing_paths -max_paths 1 -setup]
set hold [get_timing_paths -max_paths 1 -hold]
if {[llength $setup]==0 || [llength $hold]==0} {error "Missing $ports-port matvec timing paths"}
set wns [get_property SLACK $setup]
set whs [get_property SLACK $hold]
if {$wns<0 || $whs<0} {error "$ports-port matvec timing failed WNS=$wns WHS=$whs"}
puts "PASS: $ports-port matvec routed at 100 MHz WNS=$wns WHS=$whs"
