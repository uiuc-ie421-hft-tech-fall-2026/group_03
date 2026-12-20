# Candidate-only, unplaced BF16 quantizer OOC probe. Do not run beside a full build.
# From this worktree: vivado -mode batch -source tools/probe_quant_operand.tcl
# Two threads, 4 ns; reports under build/quant_operand_probe/candidate.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build quant_operand_probe candidate]
file mkdir $output
cd $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
create_project -in_memory -part xck26-sfvc784-2LV-c
foreach name {
    bitnet_float_pkg.sv bf16_quant_params.sv bf16_quant_element.sv bf16_quantizer.sv
} {
    read_verilog -sv [file join $root rtl $name]
}
foreach rom {quant_scale.mem quant_coeff.mem} {
    file copy -force [file join $root rtl $rom] $rom
}
synth_design -top bf16_quantizer -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk -period 4.000 [get_ports clk]
set_input_delay 0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 20 -file [file join $output critical.rpt]

# Report both sides of the inserted boundary. Match synthesis-renamed cells
# hierarchically; collection counts make an optimized-away target visible.
set source_ram [get_cells -quiet -hier -filter {REF_NAME =~ RAMB*}]
set replay [get_cells -quiet -hier -filter {NAME =~ *word_q_reg* || NAME =~ *read_q_reg*}]
set operand [get_cells -quiet -hier -filter {
    NAME =~ *mantissa_q_reg* || NAME =~ *scale_mantissa_q_reg* ||
    NAME =~ *operand_power_reg* || NAME =~ *operand_bank_reg* ||
    NAME =~ *operand_sign_reg* || NAME =~ *operand_last_reg* || NAME =~ *operand_error_reg*
}]
set product [get_cells -quiet -hier -filter {NAME =~ *product_q_reg* && NAME !~ *detect_product_q_reg*}]
set live_value [get_ports -quiet {in_data[*]}]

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
report_family $output ram-to-operand $source_ram $operand
report_family $output replay-to-operand $replay $operand
report_family $output operand-to-product $operand $product
report_family $output replay-to-product $replay $product
report_family $output live-input-to-product $live_value $product
set f [open [file join $output collections.txt] w]
foreach {name collection} [list ram $source_ram replay $replay operand $operand product $product live_input $live_value] {
    puts $f "$name [llength $collection]"
}
close $f
puts "QUANT_OPERAND_OOC output=$output"
