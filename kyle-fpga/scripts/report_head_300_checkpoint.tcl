# Report-only timing recovery for a routed 300 MHz OOC LM-head checkpoint.
# Applies missing zero-delay input assumptions after route; not a route rerun or closure claim.
set root [file normalize [file join [file dirname [info script]] ..]]
set checkpoint [file join $root build head-300-probe head_300_routed.dcp]
set original_script [file join $root build head-300-probe probe_head_300.original.tcl]
set original_xdc [file join $root build head-300-probe head_300_constraints.xdc]
set output [file join $root build head-300-probe-recovered]
if {![file isfile $checkpoint]} {error "Missing preserved routed checkpoint: $checkpoint"}
if {![file isfile $original_script]} {error "Missing preserved original probe script: $original_script"}
if {![file isfile $original_xdc]} {error "Missing original XDC: $original_xdc"}
if {[file exists $output]} {error "Refusing to overwrite recovery reports: $output"}
file mkdir $output
cd $output
set_param general.maxThreads 2
open_checkpoint $checkpoint

set clocks [get_clocks head_clk]
if {[llength $clocks] != 1} {error "Expected one preserved head_clk clock"}
set head_clock [lindex $clocks 0]
set period_ns [get_property PERIOD $head_clock]
if {abs($period_ns - 3.333) > 0.001} {error "Unexpected preserved clock period: $period_ns ns"}

# The original XDC's remove_from_collection command was unsupported, so the
# zero-delay input constraints were absent during implementation. Apply these
# only now to recalculate reports; no placement, routing or checkpoint changes.
set inputs [get_ports -filter {DIRECTION == IN && NAME != clk}]
set outputs [all_outputs]
if {![llength $inputs]} {error "No non-clock input ports found"}
if {![llength $outputs]} {error "No output ports found"}
set_input_delay -clock $head_clock -min 0.000 $inputs
set_input_delay -clock $head_clock -max 0.000 $inputs

set provenance [open [file join $output postroute-input-delay-assumption.txt] w]
puts $provenance "Applied after opening the routed checkpoint, for report recalculation only:"
puts $provenance {set head_inputs [get_ports -filter {DIRECTION == IN && NAME != clk}]}
puts $provenance {set_input_delay -clock head_clk -min 0.000 $head_inputs}
puts $provenance {set_input_delay -clock head_clk -max 0.000 $head_inputs}
puts $provenance "The 3.333 ns clock and zero output-delay assumptions are preserved from the original XDC."
puts $provenance "No placement, routing, or checkpoint was modified by this report script."
close $provenance

report_utilization -file [file join $output utilization-routed.rpt]
report_utilization -hierarchical -file [file join $output utilization-routed-hierarchical.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -max_paths 50 \
    -file [file join $output timing-summary-routed-postconstraint.rpt]
check_timing -verbose -file [file join $output timing-coverage-routed-postconstraint.rpt]
report_route_status -file [file join $output route-status.rpt]
report_drc -file [file join $output drc-routed.rpt]

set registers [all_registers]
set shifted_bin_cells [get_cells -hier -filter {NAME =~ *head/dot/shifted_bin_reg*}]
set even_mem_cells [get_cells -hier -filter {NAME =~ *head/dot/operands*even_mem_reg* && REF_NAME =~ RAM*}]
set odd_mem_cells [get_cells -hier -filter {NAME =~ *head/dot/operands*odd_mem_reg* && REF_NAME =~ RAM*}]
if {![llength $registers]} {error "No register endpoints found"}
if {![llength $shifted_bin_cells]} {error "No shifted_bin launch registers matched"}
if {![llength $even_mem_cells]} {error "No distributed even_mem cells matched"}
if {![llength $odd_mem_cells]} {error "No distributed odd_mem cells matched"}

set even_setup_paths [get_timing_paths -from $shifted_bin_cells -to $even_mem_cells -max_paths 1 -delay_type max]
set even_hold_paths [get_timing_paths -from $shifted_bin_cells -to $even_mem_cells -max_paths 1 -delay_type min]
set odd_setup_paths [get_timing_paths -from $shifted_bin_cells -to $odd_mem_cells -max_paths 1 -delay_type max]
set odd_hold_paths [get_timing_paths -from $shifted_bin_cells -to $odd_mem_cells -max_paths 1 -delay_type min]
if {![llength $even_setup_paths] || ![llength $even_hold_paths]} {
    error "No shifted_bin-to-even_mem setup/hold paths matched"
}
if {![llength $odd_setup_paths] || ![llength $odd_hold_paths]} {
    error "No shifted_bin-to-odd_mem setup/hold paths matched"
}
set even_setup_slack [get_property SLACK [lindex $even_setup_paths 0]]
set even_hold_slack [get_property SLACK [lindex $even_hold_paths 0]]
set odd_setup_slack [get_property SLACK [lindex $odd_setup_paths 0]]
set odd_hold_slack [get_property SLACK [lindex $odd_hold_paths 0]]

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
    -file [file join $output input-to-reg-postconstraint.rpt]
report_timing -from $registers -to $outputs -delay_type max -max_paths 50 -nworst 1 \
    -file [file join $output reg-to-output.rpt]
report_timing -from $inputs -to $outputs -delay_type max -max_paths 50 -nworst 1 \
    -file [file join $output input-to-output-postconstraint.rpt]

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
proc sha256 {path} {return [lindex [exec sha256sum $path] 0]}

set util [file join $output utilization-routed.rpt]
set lut [first_resource $util {^\|\s*CLB LUTs\*?\s*\|\s*([0-9]+)}]
set regs_used [first_resource $util {^\|\s*CLB Registers\s*\|\s*([0-9]+)}]
set bram36 [first_resource $util {^\|\s*RAMB36/FIFO\*?\s*\|\s*([0-9]+)}]
set bram18 [first_resource $util {^\|\s*RAMB18\s*\|\s*([0-9]+)}]
set dsp [first_resource $util {^\|\s*DSPs\s*\|\s*([0-9]+)}]
set bram36_equivalent [expr {double($bram36) + double($bram18) / 2.0}]
set internal_setup [internal_slack $registers max]
set internal_hold [internal_slack $registers min]
if {$internal_setup eq ""} {error "No internal register-to-register setup path matched"}
if {$internal_hold eq ""} {error "No internal register-to-register hold path matched"}

set result [open [file join $output report-result.json] w]
puts $result "{"
puts $result {  "top": "lm_head_parallel_dma",}
puts $result {  "part": "xck26-sfvc784-2LV-c",}
puts $result {  "generics": {"PORTS": 4},}
puts $result "  \"preserved_checkpoint_sha256\": \"[sha256 $checkpoint]\","
puts $result "  \"original_probe_script_sha256\": \"[sha256 $original_script]\","
puts $result "  \"original_xdc_sha256\": \"[sha256 $original_xdc]\","
puts $result "  \"report_script_sha256\": \"[sha256 [file join $root scripts report_head_300_checkpoint.tcl]]\","
puts $result "  \"clock_period_ns\": $period_ns,"
puts $result {  "input_delay_assumption_ns": 0.0,}
puts $result {  "input_delay_applied_after_route": true,}
puts $result {  "route_reexecuted": false,}
puts $result {  "timing_closure_claim": false,}
puts $result "  \"nonclock_input_ports\": [llength $inputs],"
puts $result "  \"output_ports\": [llength $outputs],"
puts $result "  \"utilization_routed\": {\"lut\": $lut, \"registers\": $regs_used, \"bram36\": $bram36, \"bram18\": $bram18, \"bram36_equivalent\": $bram36_equivalent, \"dsp\": $dsp},"
puts $result "  \"internal_register_to_register_setup_slack_ns\": $internal_setup,"
puts $result "  \"internal_register_to_register_hold_slack_ns\": $internal_hold,"
puts $result "  \"shifted_bin_register_matches\": [llength $shifted_bin_cells],"
puts $result "  \"distributed_even_mem_cell_matches\": [llength $even_mem_cells],"
puts $result "  \"distributed_odd_mem_cell_matches\": [llength $odd_mem_cells],"
puts $result {  "shifted_bin_to_even_mem_setup_path_matches": 1,}
puts $result {  "shifted_bin_to_even_mem_hold_path_matches": 1,}
puts $result {  "shifted_bin_to_odd_mem_setup_path_matches": 1,}
puts $result {  "shifted_bin_to_odd_mem_hold_path_matches": 1,}
puts $result "  \"shifted_bin_to_even_mem_setup_slack_ns\": $even_setup_slack,"
puts $result "  \"shifted_bin_to_even_mem_hold_slack_ns\": $even_hold_slack,"
puts $result "  \"shifted_bin_to_odd_mem_setup_slack_ns\": $odd_setup_slack,"
puts $result "  \"shifted_bin_to_odd_mem_hold_slack_ns\": $odd_hold_slack,"
puts $result {  "register_to_register_scope": "All-register endpoints; distributed RAM input endpoints are separate targeted paths.",}
puts $result {  "provenance_limit": "Input delay assumptions were added after route for report recovery; this is not implementation timing closure.",}
puts $result {  "reports": ["utilization-routed.rpt", "utilization-routed-hierarchical.rpt", "timing-summary-routed-postconstraint.rpt", "timing-coverage-routed-postconstraint.rpt", "route-status.rpt", "drc-routed.rpt", "internal-reg-to-reg-setup.rpt", "internal-reg-to-reg-hold.rpt", "shifted-bin-to-even-mem-setup.rpt", "shifted-bin-to-even-mem-hold.rpt", "shifted-bin-to-odd-mem-setup.rpt", "shifted-bin-to-odd-mem-hold.rpt", "input-to-reg-postconstraint.rpt", "reg-to-output.rpt", "input-to-output-postconstraint.rpt"],}
puts $result {  "claim_limit": "Report-only OOC checkpoint analysis; not an implementation rerun, full-design timing, bitstream, or board acceptance."}
puts $result "}"
close $result

puts "HEAD_300_REPORT_RECOVERY clock_ns=$period_ns input_ports=[llength $inputs] internal_setup_ns=$internal_setup internal_hold_ns=$internal_hold"
