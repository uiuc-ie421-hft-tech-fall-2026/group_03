# Candidate-only, unplaced radix-3 matvec DMA descriptor timing probe.
# From this worktree: vivado -mode batch -source tools/probe_matvec_check.tcl
# Two threads, 4 ns; do not run beside a full build.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build matvec_check_probe candidate]
file mkdir $output
cd $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
create_project -in_memory -part xck26-sfvc784-2LV-c
foreach name {
    bitnet_float_pkg.sv bitnet_board_pkg.sv bitnet_model_pkg.sv
    ternary_dot.sv ternary_matvec.sv radix3_decode.sv radix3_matvec.sv
    bf16_quant_params.sv bf16_quant_element.sv bf16_quantizer.sv
    bf16_mul.sv bf16_projection_scale.sv
    axi_read_stream.sv axi_write_stream.sv matvec_dma.sv
} {
    read_verilog -sv [file join $root rtl $name]
}
foreach rom {quant_scale.mem quant_coeff.mem} {
    file copy -force [file join $root rtl $rom] $rom
}
synth_design -top matvec_dma -generic {RADIX3=1 EXTERNAL_QUANT=1} \
    -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 4.000 [get_ports clk]
set_input_delay 0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 20 -file [file join $output critical.rpt]

# Top-level registers only. The direct address-to-state/error report should
# have no path after the registered predicate boundary. Collection counts and
# explicit NO_PATH markers avoid mistaking an optimized name for a timing cut.
set addresses [get_cells -quiet -filter {
    NAME =~ result_addr_reg* || NAME =~ activation_addr_reg* ||
    NAME =~ weight_addr_reg* || NAME =~ scale_addr_reg*
}]
set endpoints [get_cells -quiet -filter {
    NAME =~ result_end_reg* || NAME =~ activation_end_reg* ||
    NAME =~ weight_end_reg* || NAME =~ scale_end_reg*
}]
set predicates [get_cells -quiet -filter {NAME =~ *_ok_reg*}]
set decision [get_cells -quiet -filter {
    NAME =~ state_reg* || NAME =~ FSM_sequential_state_reg* || NAME =~ errors_reg* || NAME =~ busy_reg*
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
report_family $output captured-address-to-predicates $addresses $predicates
report_family $output endpoints-to-predicates $endpoints $predicates
report_family $output predicates-to-decision $predicates $decision
report_family $output direct-address-to-decision $addresses $decision
set f [open [file join $output collections.txt] w]
foreach {name collection} [list addresses $addresses endpoints $endpoints \
                              predicates $predicates decision $decision] {
    puts $f "$name [llength $collection]"
}
close $f
puts "MATVEC_CHECK_OOC output=$output"
