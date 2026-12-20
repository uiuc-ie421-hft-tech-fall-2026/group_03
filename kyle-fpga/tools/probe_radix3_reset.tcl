# Candidate-only radix decoder read-enable check, after root slot release.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build radix3_reset_probe]
file mkdir $output
set_param general.maxThreads 2
set_param synth.maxThreads 2
read_verilog -sv [file join $root rtl radix3_decode.sv]
synth_design -top radix3_decode -part xck26-sfvc784-2LV-c -mode out_of_context
create_clock -name radix_clock -period 4.000 [get_ports clk]
set_input_delay 0 -clock radix_clock [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0 -clock radix_clock [get_ports -filter {DIRECTION == OUT}]
report_utilization -file [file join $output utilization.rpt]
report_timing_summary -file [file join $output timing.rpt]
report_timing -max_paths 5 -file [file join $output critical.rpt]
set rom_enables [get_pins -hier -filter {REF_PIN_NAME == ENARDEN || REF_PIN_NAME == ENBWREN}]
if {[llength $rom_enables] == 0} {error "Expected inferred block ROM read-enable pins"}
report_timing -from [get_ports resetn] -to $rom_enables -max_paths 3 \
    -file [file join $output reset-to-rom-enable-target.rpt]
report_timing -to $rom_enables -max_paths 3 \
    -file [file join $output rom-enable-target.rpt]
