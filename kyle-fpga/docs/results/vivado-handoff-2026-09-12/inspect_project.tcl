open_project -read_only /home/kyle/fpga_transformer/.cache/weighted-v-four-worktree/build/control/project/bitnet_control.xpr
puts "HANDOFF part=[get_property PART [current_project]] top=[get_property TOP [get_filesets sources_1]]"
foreach run {synth_1 impl_1} {
 puts "HANDOFF $run status=[get_property STATUS [get_runs $run]] progress=[get_property PROGRESS [get_runs $run]] refresh=[get_property NEEDS_REFRESH [get_runs $run]]"
}
puts "HANDOFF post_route=[get_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED [get_runs impl_1]] directive=[get_property STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE [get_runs impl_1]]"
close_project
