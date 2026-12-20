set_param general.maxThreads 2
open_checkpoint build/control/project/bitnet_control.runs/impl_1/system_wrapper_physopt.dcp
report_timing -max_paths 30 -nworst 1 -file build/clock_path_probe/critical.rpt
set out [open build/clock_path_probe/source-families.tsv w]
set seen [dict create]
foreach p [get_timing_paths -max_paths 1000 -nworst 1] {
    set src [get_property STARTPOINT_PIN $p]
    set family [regsub -all {\[[0-9]+\]} $src {}]
    if {![dict exists $seen $family]} {
        dict set seen $family 1
        puts $out "[get_property SLACK $p]\t$src\t[get_property ENDPOINT_PIN $p]"
    }
}
close $out
exit
