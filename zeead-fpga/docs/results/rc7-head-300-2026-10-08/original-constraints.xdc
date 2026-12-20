create_clock -name head_clk -period 3.333333333 [get_ports clk]
set head_inputs [remove_from_collection [all_inputs] [get_ports clk]]
set_input_delay -clock head_clk -min 0.000 $head_inputs
set_input_delay -clock head_clk -max 0.000 $head_inputs
set_output_delay -clock head_clk -min 0.000 [all_outputs]
set_output_delay -clock head_clk -max 0.000 [all_outputs]
