read_verilog build/control/project/bitnet_control.gen/sources_1/bd/system/ip/system_clkgen_0/system_clkgen_0.v
read_verilog build/control/project/bitnet_control.gen/sources_1/bd/system/ip/system_clkgen_0/system_clkgen_0_clk_wiz.v
synth_design -top system_clkgen_0 -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name clk_pl_0 -period 10 [get_ports clk_in1]
set clocks [get_clocks -of_objects [get_ports clk_out1]]
if {[llength $clocks]!=1} {error "Missing output clock"}
set name [get_property NAME $clocks]
set period [get_property PERIOD $clocks]
if {![string match clk_out1_* $name] || abs($period-8)>0.000501} {error "Unexpected generated clock: $name $period"}
report_clocks -file build/generated-clock-report.rpt
puts "GENERATED_CLOCK_PASS $name PERIOD $period"
