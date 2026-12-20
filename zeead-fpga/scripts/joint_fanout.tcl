# MAX_FANOUT limits for the SLR0 joint probe (rtl/slr0_joint_probe.sv), sourced through
# PROBE_PRE_IMPL. Limits the broadcast registers to a fanout of 4 on the synthesized
# netlist so the placer may replicate their drivers near the loads. RTL is untouched.
# This is the configuration that closed 270 MHz post-route (session 6, +0.008 ns).
#
#   set PROBE_IMPL=1
#   set PROBE_PERIOD_NS=3.704
#   set PROBE_PRE_IMPL=C:/fpga/fpga_transformer/scripts/joint_fanout.tcl
#   vivado -mode batch -source scripts/probe_part.tcl -tclargs xcu55c-fsvh2892-2L-e \
#       slr0_joint_probe <sources...> slr0_joint_probe.sv quant_scale.mem quant_coeff.mem
set pats {
    mvm/shared_preparation.quantizer/fanout/*_reg*
    mvm/controller/child_activation_addr_reg* mvm/controller/child_scale_addr_reg*
    mvm/controller/child_cols_reg* mvm/controller/child_weight_scale_reg*
    mvm/controller/child_shift_reg* mvm/controller/child_int16_reg*
    mvm/controller/child_bf16_output_reg* mvm/controller/child_bf16_input_reg*
    mvm/controller/child_scale_from_ddr_reg* mvm/controller/state_reg*
    head/controller/child_hidden_addr_reg* head/controller/child_capture_reg*
    head/controller/state_reg*
}
set total 0
foreach pat $pats {
    set cells [get_cells -quiet -hier -filter "NAME =~ $pat && IS_SEQUENTIAL"]
    if {[llength $cells] == 0} { puts "FP fanout: no cells match $pat"; continue }
    set nets [get_nets -quiet -of_objects [get_pins -quiet -of_objects $cells -filter {DIRECTION == OUT}]]
    set big {}
    foreach n $nets { if {[get_property FLAT_PIN_COUNT $n] > 5} { lappend big $n } }
    if {[llength $big]} { set_property MAX_FANOUT 4 $big }
    puts "FP fanout: $pat -> [llength $cells] regs, [llength $big] nets limited to 4"
    incr total [llength $big]
}
puts "FP fanout: $total nets with MAX_FANOUT 4"
