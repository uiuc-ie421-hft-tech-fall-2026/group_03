# Nested pblocks for the SLR0 joint probe, sourced through PROBE_PRE_IMPL. Kept as a
# record of an experiment that made timing WORSE (session 6: -0.301 ns at 270 MHz,
# 1,267 failing endpoints, against -0.054 with no floorplan). Pinning lanes 12-15 to
# the right-hand columns stretches the single-cycle shared-quantizer broadcast across
# the SLR. Do not use it until that broadcast has a registered stage.
proc fp_block {name range cells} {
    set c [get_cells -quiet $cells]
    create_pblock $name
    resize_pblock $name -add $range
    add_cells_to_pblock $name $c
    puts "FP pblock $name $range: [llength $c] cells"
}
for {set g 0} {$g < 4} {incr g} {
    set x0 [expr {2*$g}]; set x1 [expr {2*$g+1}]
    set mv {}; set hd {}
    for {set i [expr {4*$g}]} {$i < 4*$g+4} {incr i} {
        lappend mv "mvm/lane\[$i\].dma"; lappend hd "head/lane\[$i\].dma"
    }
    fp_block pb_mv$g "CLOCKREGION_X${x0}Y0:CLOCKREGION_X${x1}Y2" $mv
    fp_block pb_hd$g "CLOCKREGION_X${x0}Y2:CLOCKREGION_X${x1}Y3" $hd
}
fp_block pb_mvctl "CLOCKREGION_X3Y1:CLOCKREGION_X4Y1" {mvm/controller mvm/shared_preparation.quantizer}
fp_block pb_hdctl "CLOCKREGION_X3Y3:CLOCKREGION_X4Y3" {head/controller}
