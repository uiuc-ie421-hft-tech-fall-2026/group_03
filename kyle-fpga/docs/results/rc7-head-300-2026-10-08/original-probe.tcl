# Conditional OOC feasibility gate for four-lane LM-head DMA at 300 MHz.
# No bitstream/export, CDC claim, or integrated timing claim is produced.
set root [file normalize [file join [file dirname [info script]] ..]]
set output [file join $root build head-300-probe]
if {[file exists $output]} {error "Refusing to overwrite existing probe output: $output"}
file mkdir $output
cd $output

set_param general.maxThreads 2
set_param synth.maxThreads 2
create_project -in_memory -part xck26-sfvc784-2LV-c

set rtl_names {bitnet_board_pkg.sv bitnet_model_pkg.sv bitnet_layer_pkg.sv axi_read_stream.sv axi_write_stream.sv lm_head_round.sv lm_head_dot.sv lm_head_stream_dot.sv lm_head_engine.sv lm_head_dma.sv lm_head_partition_controller.sv lm_head_parallel_dma.sv}
set sources {}
foreach name $rtl_names {
    set source [file join $root rtl $name]
    lappend sources $source
    read_verilog -sv $source
}

# OOC board-boundary assumption: no external setup/hold budget is available,
# so all non-clock inputs and outputs use 0 ns delays relative to the core clock.
# This keeps boundary paths visible; it is only a provisional interface model.
set xdc [file join $output head_300_constraints.xdc]
set xdc_fd [open $xdc w]
puts $xdc_fd {create_clock -name head_clk -period 3.333333333 [get_ports clk]}
puts $xdc_fd {set head_inputs [remove_from_collection [all_inputs] [get_ports clk]]}
puts $xdc_fd {set_input_delay -clock head_clk -min 0.000 $head_inputs}
puts $xdc_fd {set_input_delay -clock head_clk -max 0.000 $head_inputs}
puts $xdc_fd {set_output_delay -clock head_clk -min 0.000 [all_outputs]}
puts $xdc_fd {set_output_delay -clock head_clk -max 0.000 [all_outputs]}
close $xdc_fd
lappend sources $xdc
read_xdc $xdc

proc relative_to_root {root path} {
    set root [file normalize $root]
    set path [file normalize $path]
    set prefix "$root/"
    if {[string first $prefix $path] != 0} {error "Path is outside repository root: $path"}
    return [string range $path [string length $prefix] end]
}
set sources [concat $sources [list [file join $root scripts probe_head_300.tcl]]]
set source_hashes [dict create]
foreach source $sources {
    dict set source_hashes [relative_to_root $root $source] [lindex [exec sha256sum $source] 0]
}

set synthesis_start [clock seconds]
synth_design -top lm_head_parallel_dma -part xck26-sfvc784-2LV-c \
    -mode out_of_context -flatten_hierarchy rebuilt -generic {PORTS=4}
set synthesis_elapsed [expr {[clock seconds] - $synthesis_start}]
report_utilization -file [file join $output utilization-synth.rpt]
report_utilization -hierarchical -file [file join $output utilization-synth-hierarchical.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -max_paths 50 \
    -file [file join $output timing-summary-synth.rpt]

opt_design
place_design
phys_opt_design
route_design
# Preserve the completed physical result before any report/query can fail.
write_checkpoint -force [file join $output head_300_routed.dcp]

report_utilization -file [file join $output utilization-routed.rpt]
report_utilization -hierarchical -file [file join $output utilization-routed-hierarchical.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -max_paths 50 \
    -file [file join $output timing-summary-routed.rpt]
check_timing -verbose -file [file join $output timing-coverage-routed.rpt]
report_route_status -file [file join $output route-status.rpt]
report_drc -file [file join $output drc-routed.rpt]

set registers [all_registers]
set inputs [remove_from_collection [all_inputs] [get_ports clk]]
set outputs [all_outputs]
set shifted_bin_cells [get_cells -hier -filter {NAME =~ *head/dot/shifted_bin_reg*}]
set even_mem_cells [get_cells -hier -filter {NAME =~ *head/dot/operands*even_mem_reg* && REF_NAME =~ RAM*}]
set odd_mem_cells [get_cells -hier -filter {NAME =~ *head/dot/operands*odd_mem_reg* && REF_NAME =~ RAM*}]
if {![llength $shifted_bin_cells]} {error "No shifted_bin launch registers matched in synthesized head"}
if {![llength $even_mem_cells]} {error "No distributed even_mem cells matched in synthesized head"}
if {![llength $odd_mem_cells]} {error "No distributed odd_mem cells matched in synthesized head"}

set even_setup_paths [get_timing_paths -from $shifted_bin_cells -to $even_mem_cells -max_paths 1 -delay_type max]
set even_hold_paths [get_timing_paths -from $shifted_bin_cells -to $even_mem_cells -max_paths 1 -delay_type min]
set odd_setup_paths [get_timing_paths -from $shifted_bin_cells -to $odd_mem_cells -max_paths 1 -delay_type max]
set odd_hold_paths [get_timing_paths -from $shifted_bin_cells -to $odd_mem_cells -max_paths 1 -delay_type min]
if {![llength $even_setup_paths] || ![llength $even_hold_paths]} {
    error "No shifted_bin-to-even_mem setup/hold path matched"
}
if {![llength $odd_setup_paths] || ![llength $odd_hold_paths]} {
    error "No shifted_bin-to-odd_mem setup/hold path matched"
}
set even_setup_slack [get_property SLACK [lindex $even_setup_paths 0]]
set even_hold_slack [get_property SLACK [lindex $even_hold_paths 0]]
set odd_setup_slack [get_property SLACK [lindex $odd_setup_paths 0]]
set odd_hold_slack [get_property SLACK [lindex $odd_hold_paths 0]]
set accumulator_ram_setup_nonnegative false
set accumulator_ram_hold_nonnegative false
if {$even_setup_slack >= 0.0 && $odd_setup_slack >= 0.0} {set accumulator_ram_setup_nonnegative true}
if {$even_hold_slack >= 0.0 && $odd_hold_slack >= 0.0} {set accumulator_ram_hold_nonnegative true}
report_timing -from $registers -to $registers -delay_type max -max_paths 50 -nworst 1 \
    -file [file join $output internal-reg-to-reg-setup.rpt]
report_timing -from $registers -to $registers -delay_type min -max_paths 50 -nworst 1 \
    -file [file join $output internal-reg-to-reg-hold.rpt]
report_timing -from $shifted_bin_cells -to $even_mem_cells -delay_type max -max_paths 20 -nworst 1 \
    -file [file join $output shifted-bin-to-even-mem-setup.rpt]
report_timing -from $shifted_bin_cells -to $even_mem_cells -delay_type min -max_paths 20 -nworst 1 \
    -file [file join $output shifted-bin-to-even-mem-hold.rpt]
report_timing -from $shifted_bin_cells -to $odd_mem_cells -delay_type max -max_paths 20 -nworst 1 \
    -file [file join $output shifted-bin-to-odd-mem-setup.rpt]
report_timing -from $shifted_bin_cells -to $odd_mem_cells -delay_type min -max_paths 20 -nworst 1 \
    -file [file join $output shifted-bin-to-odd-mem-hold.rpt]
report_timing -from $inputs -to $registers -delay_type max -max_paths 50 -nworst 1 \
    -file [file join $output input-to-reg.rpt]
report_timing -from $registers -to $outputs -delay_type max -max_paths 50 -nworst 1 \
    -file [file join $output reg-to-output.rpt]
report_timing -from $inputs -to $outputs -delay_type max -max_paths 50 -nworst 1 \
    -file [file join $output input-to-output.rpt]

proc first_resource {report expression} {
    set fd [open $report r]
    set value ""
    while {[gets $fd line] >= 0} {
        if {[regexp $expression $line -> found]} {set value $found; break}
    }
    close $fd
    if {$value eq ""} {error "Missing utilization row in $report: $expression"}
    return $value
}
proc internal_slack {registers delay_type} {
    set paths [get_timing_paths -from $registers -to $registers -max_paths 1 -delay_type $delay_type]
    if {![llength $paths]} {return ""}
    return [get_property SLACK [lindex $paths 0]]
}

set util [file join $output utilization-routed.rpt]
set lut [first_resource $util {^\|\s*CLB LUTs\*?\s*\|\s*([0-9]+)}]
set regs_used [first_resource $util {^\|\s*CLB Registers\s*\|\s*([0-9]+)}]
set bram36 [first_resource $util {^\|\s*RAMB36/FIFO\*?\s*\|\s*([0-9]+)}]
set bram18 [first_resource $util {^\|\s*RAMB18\s*\|\s*([0-9]+)}]
set dsp [first_resource $util {^\|\s*DSPs\s*\|\s*([0-9]+)}]
set bram36_equivalent [expr {double($bram36) + double($bram18) / 2.0}]
set internal_setup [internal_slack $registers max]
set internal_hold [internal_slack $registers min]
set setup_json null
set hold_json null
set setup_ok false
set hold_ok false
if {$internal_setup ne ""} {
    set setup_json $internal_setup
    if {$internal_setup >= 0.0} {set setup_ok true}
}
if {$internal_hold ne ""} {
    set hold_json $internal_hold
    if {$internal_hold >= 0.0} {set hold_ok true}
}

foreach source $sources {
    set key [relative_to_root $root $source]
    set digest [lindex [exec sha256sum $source] 0]
    if {[dict get $source_hashes $key] ne $digest} {error "Source changed during probe: $key"}
}
set result [open [file join $output result.json] w]
puts $result "{"
puts $result {  "top": "lm_head_parallel_dma",}
puts $result {  "part": "xck26-sfvc784-2LV-c",}
puts $result {  "generics": {"PORTS": 4},}
puts $result {  "clock_period_ns": 3.333333333,}
puts $result {  "clock_constraint_loaded_before_synthesis": true,}
puts $result {  "boundary_delay_assumption_ns": 0.0,}
puts $result {  "boundary_assumption": "All non-clock inputs and outputs use 0 ns min/max delay relative to head_clk; provisional OOC model",}
puts $result {  "threads": 2,}
puts $result "  \"synthesis_elapsed_seconds\": $synthesis_elapsed,"
puts $result "  \"utilization_routed\": {\"lut\": $lut, \"registers\": $regs_used, \"bram36\": $bram36, \"bram18\": $bram18, \"bram36_equivalent\": $bram36_equivalent, \"dsp\": $dsp},"
puts $result "  \"internal_register_to_register_setup_slack_ns\": $setup_json,"
puts $result "  \"internal_register_to_register_hold_slack_ns\": $hold_json,"
puts $result "  \"internal_setup_nonnegative\": $setup_ok,"
puts $result "  \"internal_hold_nonnegative\": $hold_ok,"
puts $result "  \"shifted_bin_register_matches\": [llength $shifted_bin_cells],"
puts $result "  \"distributed_even_mem_cell_matches\": [llength $even_mem_cells],"
puts $result "  \"distributed_odd_mem_cell_matches\": [llength $odd_mem_cells],"
puts $result "  \"shifted_bin_to_even_mem_setup_path_matches\": [llength $even_setup_paths],"
puts $result "  \"shifted_bin_to_even_mem_hold_path_matches\": [llength $even_hold_paths],"
puts $result "  \"shifted_bin_to_odd_mem_setup_path_matches\": [llength $odd_setup_paths],"
puts $result "  \"shifted_bin_to_odd_mem_hold_path_matches\": [llength $odd_hold_paths],"
puts $result "  \"shifted_bin_to_even_mem_setup_slack_ns\": $even_setup_slack,"
puts $result "  \"shifted_bin_to_even_mem_hold_slack_ns\": $even_hold_slack,"
puts $result "  \"shifted_bin_to_odd_mem_setup_slack_ns\": $odd_setup_slack,"
puts $result "  \"shifted_bin_to_odd_mem_hold_slack_ns\": $odd_hold_slack,"
puts $result "  \"accumulator_ram_setup_nonnegative\": $accumulator_ram_setup_nonnegative,"
puts $result "  \"accumulator_ram_hold_nonnegative\": $accumulator_ram_hold_nonnegative,"
puts $result {  "shifted_bin_to_even_mem_setup_and_hold_paths_found": true,}
puts $result {  "shifted_bin_to_odd_mem_setup_and_hold_paths_found": true,}
puts $result {  "memory_path_query_max_paths": 1,}
puts $result {  "memory_path_scope": "Targeted shifted_bin register to distributed-RAM cell setup/hold paths; separate from register-to-register paths",}
puts $result {  "register_to_register_scope": "all_registers endpoints only; distributed-RAM input endpoints are checked in the separate shifted_bin-to-memory reports",}
puts $result {  "reports": ["utilization-synth.rpt", "utilization-synth-hierarchical.rpt", "utilization-routed.rpt", "utilization-routed-hierarchical.rpt", "timing-summary-synth.rpt", "timing-summary-routed.rpt", "timing-coverage-routed.rpt", "internal-reg-to-reg-setup.rpt", "internal-reg-to-reg-hold.rpt", "shifted-bin-to-even-mem-setup.rpt", "shifted-bin-to-even-mem-hold.rpt", "shifted-bin-to-odd-mem-setup.rpt", "shifted-bin-to-odd-mem-hold.rpt", "input-to-reg.rpt", "reg-to-output.rpt", "input-to-output.rpt", "route-status.rpt", "drc-routed.rpt"],}
puts $result {  "checkpoint": "head_300_routed.dcp",}
puts $result {  "claim_limit": "Out-of-context head feasibility only; not full-design timing, CDC, bitstream, or board acceptance",}
puts $result "  \"source_sha256\": {"
set n [dict size $source_hashes]
set i 0
dict for {name hash} $source_hashes {
    incr i
    set comma [expr {$i < $n ? "," : ""}]
    puts $result "    \"$name\": \"$hash\"$comma"
}
puts $result "  }"
puts $result "}"
close $result

puts "HEAD_300_PROBE top=lm_head_parallel_dma ports=4 clock_ns=3.333333333 lut=$lut registers=$regs_used bram36_equivalent=$bram36_equivalent dsp=$dsp internal_setup_ns=$setup_json internal_hold_ns=$hold_json"
