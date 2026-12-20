# launch_runs -jobs controls run count, not synthesis subprocess fan-out.
# Cap each run as well, including the large module-reference OOC synthesis.
set_param general.maxThreads 2
set_param synth.maxThreads 2
puts "SYNTHESIS_LIMITS: general=[get_param general.maxThreads] synth=[get_param synth.maxThreads]"
