# Isolated baseline/candidate comparison at 125 MHz; not full-design timing.
set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root build fma-frequency]
file mkdir $out
set_param general.maxThreads 2
set_param synth.maxThreads 2
foreach variant {baseline candidate} {
    create_project -in_memory -part xck26-sfvc784-2LV-c
    read_verilog -sv [file join $root rtl bitnet_fp32_pkg.sv]
    if {$variant eq "baseline"} {
        read_verilog -sv [file join $out baseline.sv]
    } else {
        read_verilog -sv [file join $root rtl fp32_fma.sv]
    }
    synth_design -top fp32_fma -part xck26-sfvc784-2LV-c -mode out_of_context
    create_clock -period 8.000 [get_ports clk]
    opt_design
    place_design
    phys_opt_design
    route_design
    report_utilization -file [file join $out ${variant}-utilization.rpt]
    report_timing_summary -file [file join $out ${variant}-timing.rpt]
    write_checkpoint -force [file join $out ${variant}.dcp]
    set setup [get_property SLACK [get_timing_paths -setup -max_paths 1]]
    set hold [get_property SLACK [get_timing_paths -hold -max_paths 1]]
    puts "FMA_TIMING variant=$variant setup=$setup hold=$hold period_ns=8.000"
    close_project
}
