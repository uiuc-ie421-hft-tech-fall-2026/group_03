# Fresh, repository-owned PS/PL control design. Existing prototype XPR is unused.
# This script only builds the project: sources, block design, wrapper, and top.
# It launches no runs, so the result can be opened in the Vivado GUI and
# synthesized interactively, or driven to a bitstream by build_control.tcl.
set root [file normalize [file join [file dirname [info script]] ..]]
source [file join $root boards kv260 board_config.tcl]
set output [file join $root build control]
file mkdir $output
cd $output
set_param general.maxThreads 8
file delete -force [file join $output project]
create_project -force bitnet_control [file join $output project] -part xck26-sfvc784-2LV-c
exec python3 [file join $root tools gen_board_spec.py] --check
# Vivado exports PYTHONHOME for its bundled Python; the project's NumPy check
# must run with the project interpreter and its own runtime libraries.
exec env -u PYTHONHOME -u LD_LIBRARY_PATH PYTHONPATH=$root [file join $root .venv bin python] -m tools.gen_quant_tables --check
foreach source {bitnet_board_pkg.sv bitnet_model_pkg.sv bitnet_float_pkg.sv bf16_mul.sv bf16_projection_scale.sv bf16_quant_params.sv bf16_quant_element.sv bf16_quantizer.sv quantized_activation_fanout.sv bf16_shared_quantizer.sv quant_scale.mem quant_coeff.mem ternary_dot.sv ternary_matvec.sv axi_read_stream.sv axi_write_stream.sv ddr_test_engine.sv radix3_decode.sv radix3_matvec.sv matvec_dma.sv matvec_partition_controller.sv matvec_parallel_dma.sv bitnet_fp32_pkg.sv fp32_divide.sv fp32_sqrt.sv fp32_cascade_sum.sv bf16_vector_core.sv bitnet_rope_pkg.sv rope_coefficients.sv bf16_rope_pair.sv rope_head_engine.sv rope_frequency.mem rope_atan.mem vector_dma.sv fp32_fma.sv fp32_exp_negative.sv bf16_attention_score.sv attention_qk_engine.sv softmax_row_engine.sv attention_probability_engine.sv attention_weighted_v.sv attention_head_engine.sv attention_dma.sv attention_group_qk.sv attention_group_v.sv attention_group_head.sv attention_group_dma.sv bitnet_layer_pkg.sv kv_cache_controller.sv multihead_attention_controller.sv layer_controller.sv embedding_controller.sv decoder_controller.sv decoder_engine.sv lm_head_round.sv lm_head_dot.sv lm_head_stream_dot.sv lm_head_engine.sv lm_head_dma.sv lm_head_partition_controller.sv lm_head_parallel_dma.sv generation_controller.sv axi_bandwidth_monitor.sv bitnet_control.sv bitnet_control_wrapper.v} {
    add_files [file join $root rtl $source]
}
set clock_xdc [file join $root boards kv260 pl_clock.xdc]
add_files -fileset constrs_1 $clock_xdc
set_property PROCESSING_ORDER LATE [get_files $clock_xdc]
set_property USED_IN_SYNTHESIS false [get_files $clock_xdc]
create_bd_design system
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:3.5 ps]
# Linux/boot firmware owns PS initialization. Only PL interfaces are configured
# here; no generated PS init script is run during runtime FPGA activation.
set_property -dict [list \
    CONFIG.PSU__USE__M_AXI_GP0 {1} \
    CONFIG.PSU__MAXIGP0__DATA_WIDTH {128} \
    CONFIG.PSU__USE__M_AXI_GP1 {0} \
    CONFIG.PSU__USE__M_AXI_GP2 {0} \
    CONFIG.PSU__USE__S_AXI_GP0 {0} \
    CONFIG.PSU__USE__S_AXI_GP1 {0} \
    CONFIG.PSU__USE__S_AXI_GP2 {1} \
    CONFIG.PSU__SAXIGP2__DATA_WIDTH {128} \
    CONFIG.PSU__HIGH_ADDRESS__ENABLE {1} \
    CONFIG.PSU__DDRC__MEMORY_TYPE {DDR 4} \
    CONFIG.PSU__DDRC__BUS_WIDTH {64 Bit} \
    CONFIG.PSU__DDRC__DRAM_WIDTH {16 Bits} \
    CONFIG.PSU__DDRC__DEVICE_CAPACITY {8192 MBits} \
    CONFIG.PSU__DDRC__ROW_ADDR_COUNT {16} \
    CONFIG.PSU__DDRC__COL_ADDR_COUNT {10} \
    CONFIG.PSU__DDRC__BANK_ADDR_COUNT {2} \
    CONFIG.PSU__DDRC__BG_ADDR_COUNT {1} \
    CONFIG.PSU__USE__S_AXI_GP3 {1} \
    CONFIG.PSU__SAXIGP3__DATA_WIDTH {128} \
    CONFIG.PSU__USE__S_AXI_GP4 {1} \
    CONFIG.PSU__SAXIGP4__DATA_WIDTH {128} \
    CONFIG.PSU__USE__S_AXI_GP5 {1} \
    CONFIG.PSU__SAXIGP5__DATA_WIDTH {128} \
    CONFIG.PSU__USE__IRQ0 {1} \
    CONFIG.PSU__FPGA_PL0_ENABLE {1} \
    CONFIG.PSU__PSS_REF_CLK__FREQMHZ {33.333333} \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__SRCSEL {IOPLL} \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ {100} \
] $ps
set clkgen [create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 clkgen]
set_property -dict [list CONFIG.PRIM_SOURCE {No_buffer} \
    CONFIG.PRIM_IN_FREQ [expr {[get_property CONFIG.FREQ_HZ [get_bd_pins ps/pl_clk0]]/1000000.0}] \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ [expr {$BITNET_PL_CLOCK_HZ/1000000.0}] \
    CONFIG.RESET_TYPE {ACTIVE_LOW}] $clkgen
set_property CONFIG.PRIM_IN_FREQ.VALUE_SRC USER $clkgen
connect_bd_net [get_bd_pins ps/pl_clk0] [get_bd_pins clkgen/clk_in1]
connect_bd_net [get_bd_pins ps/pl_resetn0] [get_bd_pins clkgen/resetn]
set reset [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 reset]
set control [create_bd_cell -type module -reference bitnet_control_wrapper control]
set fabric [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 fabric]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $fabric
set memory_fabric [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 memory_fabric]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $memory_fabric
set matvec_fabric [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 matvec_fabric]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $matvec_fabric
set vector_fabric [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 vector_fabric]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $vector_fabric
set attention_fabric [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 attention_fabric]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] $attention_fabric
# Register all five AXI channels before each DDR SmartConnect. Full W/R data
# buffering sustains one beat per cycle; Light AW/AR/B also register READY.
foreach slice {memory_slice matvec_slice vector_slice attention_slice} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:axi_register_slice:2.1 $slice
}
set interrupt [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 interrupt]
set_property -dict [list CONFIG.NUM_PORTS {1}] $interrupt
connect_bd_net [get_bd_pins clkgen/clk_out1] [get_bd_pins ps/maxihpm0_fpd_aclk] [get_bd_pins fabric/aclk] [get_bd_pins reset/slowest_sync_clk] [get_bd_pins control/clk]
connect_bd_net [get_bd_pins clkgen/clk_out1] [get_bd_pins ps/saxihp0_fpd_aclk] [get_bd_pins memory_fabric/aclk]
connect_bd_net [get_bd_pins clkgen/clk_out1] [get_bd_pins ps/saxihp1_fpd_aclk] [get_bd_pins matvec_fabric/aclk]
connect_bd_net [get_bd_pins clkgen/clk_out1] [get_bd_pins ps/saxihp2_fpd_aclk] [get_bd_pins vector_fabric/aclk]
connect_bd_net [get_bd_pins clkgen/clk_out1] [get_bd_pins ps/saxihp3_fpd_aclk] [get_bd_pins attention_fabric/aclk]
foreach slice {memory_slice matvec_slice vector_slice attention_slice} {
    connect_bd_net [get_bd_pins clkgen/clk_out1] [get_bd_pins $slice/aclk]
}
connect_bd_net [get_bd_pins clkgen/locked] [get_bd_pins reset/dcm_locked]
connect_bd_net [get_bd_pins ps/pl_resetn0] [get_bd_pins reset/ext_reset_in]
connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins fabric/aresetn] [get_bd_pins control/resetn]
connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins memory_fabric/aresetn]
connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins matvec_fabric/aresetn]
connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins vector_fabric/aresetn]
connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins attention_fabric/aresetn]
foreach slice {memory_slice matvec_slice vector_slice attention_slice} {
    connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins $slice/aresetn]
}
connect_bd_intf_net [get_bd_intf_pins ps/M_AXI_HPM0_FPD] [get_bd_intf_pins fabric/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins fabric/M00_AXI] [get_bd_intf_pins control/s_axi]
connect_bd_intf_net [get_bd_intf_pins control/m_axi] [get_bd_intf_pins memory_slice/S_AXI]
connect_bd_intf_net [get_bd_intf_pins memory_slice/M_AXI] [get_bd_intf_pins memory_fabric/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins memory_fabric/M00_AXI] [get_bd_intf_pins ps/S_AXI_HP0_FPD]
connect_bd_intf_net [get_bd_intf_pins control/mvm_axi] [get_bd_intf_pins matvec_slice/S_AXI]
connect_bd_intf_net [get_bd_intf_pins matvec_slice/M_AXI] [get_bd_intf_pins matvec_fabric/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins matvec_fabric/M00_AXI] [get_bd_intf_pins ps/S_AXI_HP1_FPD]
connect_bd_intf_net [get_bd_intf_pins control/vec_axi] [get_bd_intf_pins vector_slice/S_AXI]
connect_bd_intf_net [get_bd_intf_pins vector_slice/M_AXI] [get_bd_intf_pins vector_fabric/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins vector_fabric/M00_AXI] [get_bd_intf_pins ps/S_AXI_HP2_FPD]
connect_bd_intf_net [get_bd_intf_pins control/attn_axi] [get_bd_intf_pins attention_slice/S_AXI]
connect_bd_intf_net [get_bd_intf_pins attention_slice/M_AXI] [get_bd_intf_pins attention_fabric/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins attention_fabric/M00_AXI] [get_bd_intf_pins ps/S_AXI_HP3_FPD]
connect_bd_net [get_bd_pins control/irq] [get_bd_pins interrupt/In0]
connect_bd_net [get_bd_pins interrupt/dout] [get_bd_pins ps/pl_ps_irq0]
assign_bd_address -offset $BITNET_CONTROL_BASE -range $BITNET_CONTROL_BYTES -target_address_space [get_bd_addr_spaces ps/Data] [get_bd_addr_segs control/s_axi/reg0] -force
set high_ddr [get_bd_addr_segs -quiet ps/SAXIGP2/HP0_DDR_HIGH]
if {[llength $high_ddr] != 1} { error "PS high-DDR segment missing; check memory capacity and high-address enable" }
assign_bd_address -offset $BITNET_DDR_BASE -range $BITNET_DDR_BYTES -target_address_space [get_bd_addr_spaces control/m_axi] $high_ddr -force
set mapped_ddr [get_bd_addr_segs control/m_axi/SEG_ps_HP0_DDR_HIGH]
if {[get_property OFFSET $mapped_ddr] != $BITNET_DDR_BASE || [get_property RANGE $mapped_ddr] != $BITNET_DDR_BYTES} {
    error "PL DDR mapping disagrees with reserved-memory contract"
}
set matvec_ddr [get_bd_addr_segs -quiet ps/SAXIGP3/HP1_DDR_HIGH]
if {[llength $matvec_ddr] != 1} { error "PS HP1 high-DDR segment missing" }
assign_bd_address -offset $BITNET_DDR_BASE -range $BITNET_DDR_BYTES -target_address_space [get_bd_addr_spaces control/mvm_axi] $matvec_ddr -force
set vector_ddr [get_bd_addr_segs -quiet ps/SAXIGP4/HP2_DDR_HIGH]
if {[llength $vector_ddr] != 1} { error "PS HP2 high-DDR segment missing" }
assign_bd_address -offset $BITNET_DDR_BASE -range $BITNET_DDR_BYTES -target_address_space [get_bd_addr_spaces control/vec_axi] $vector_ddr -force
set attention_ddr [get_bd_addr_segs -quiet ps/SAXIGP5/HP3_DDR_HIGH]
if {[llength $attention_ddr] != 1} { error "PS HP3 high-DDR segment missing" }
assign_bd_address -offset $BITNET_DDR_BASE -range $BITNET_DDR_BYTES -target_address_space [get_bd_addr_spaces control/attn_axi] $attention_ddr -force
# The installed IP supports Full data buffering and Light address/response
# buffering after interface propagation. Light registers both directions.
foreach slice {memory_slice matvec_slice vector_slice attention_slice} {
    set cell [get_bd_cells $slice]
    set_property -dict [list CONFIG.REG_AW {7} CONFIG.REG_AR {7} \
        CONFIG.REG_W {1} CONFIG.REG_R {1} CONFIG.REG_B {7}] $cell
}
validate_bd_design
foreach slice {memory_slice matvec_slice vector_slice attention_slice} {
    foreach {channel expected} {AW 7 AR 7 W 1 R 1 B 7} {
        if {[get_property CONFIG.REG_$channel [get_bd_cells $slice]] != $expected} {
            error "$slice $channel AXI register mode changed during validation"
        }
    }
}
# Validate the actual divider ratio against the physical 100 MHz PS input.
# PS metadata has an eight-Hz rounding difference; the input XDC fixes its
# nominal physical period, so use that input for the output-frequency check.
set generated_hz [expr {100000000.0 * [get_property CONFIG.MMCM_CLKFBOUT_MULT_F $clkgen] / \
    [get_property CONFIG.MMCM_DIVCLK_DIVIDE $clkgen] / [get_property CONFIG.MMCM_CLKOUT0_DIVIDE_F $clkgen]}]
if {abs($generated_hz-$BITNET_PL_CLOCK_HZ)>0.001} { error "Clocking Wizard cannot produce requested PL frequency: $generated_hz" }
save_bd_design
generate_target all [get_files system.bd]
set wrapper [make_wrapper -files [get_files system.bd] -top]
add_files -norecurse $wrapper
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1
# To synthesize the PL module on its own, use scripts/probe_control.sh rather
# than an out-of-context run in this project: create_fileset -blockset moves the
# RTL out of sources_1, which would leave the block design without its sources.
puts "PROJECT: [file join $output project bitnet_control.xpr]"
