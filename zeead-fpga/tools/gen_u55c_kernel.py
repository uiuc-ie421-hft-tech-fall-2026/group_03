"""Generate the Vitis RTL-kernel files for the 16-channel U55C build.

usage: python -m tools.gen_u55c_kernel [--check]

Writes boards/u55c/vitis/:
  bitnet_u55c.sv        kernel top: ap_clk, ap_rst_n, s_axi_control, interrupt,
                        m_axi_ch00..ch15 (one per HBM pseudo-channel), m_axi_vec, m_axi_attn
  kernel.xml            user-managed RTL kernel description for package_xo
  package_kernel.tcl    Vivado batch script: IP-package the RTL and run package_xo
  connectivity.cfg      banked 16-lane U55C link configuration
  connectivity_global.cfg  historical contiguous-model link mapping

The kernel is user-managed (no ap_ctrl_hs): bitnet_control already owns registers
0x00-0x1c, which ap_ctrl_hs would claim. Host code drives it with xrt::ip register
reads/writes, exactly as the KV260 PS code drives the AXI-Lite map today.
"""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'boards/u55c/vitis'
CHANNELS = 16
# The whole kernel sits in SLR0 beside the shell and the HBM interconnect, and that is
# what limits it: Kyle's kernel routed at 85.2% of SLR0 LUTs, 559af42 (+vector core,
# +prefetch) failed routing by 2 overlaps in the QK query and an LM-head lane.
# VECTOR_LANES: vector core elements per cycle (bf16_vector_core_wide).
# WEIGHT_PREFETCH stays 0: card counters show HBM already feeds the lanes ~0.98 beats per
# cycle, so the 2-URAM-per-lane FIFO buys nothing on hardware. HEAD_INT8 stays 0 (~75-87k
# LUT). WEIGHTED_DIMENSIONS=8 (+6.7k LUT in attention) is left out for routing room.
# QK_QUERY_LUTRAM: the QK query in distributed RAM, the block that failed to route twice.
GENERICS = dict(GROUP_HEADS=2, MVM_PORTS=CHANNELS, SHARED_QUANT=1,
                VECTOR_LANES=4, WEIGHT_PREFETCH=0, HEAD_INT8=0, QK_QUERY_LUTRAM=1)
BOARD = json.loads((OUT.parent / 'memory.json').read_text())
FIRST_WEIGHT_BANK = 3
CHANNEL_STRIDE = BOARD['pseudo_channel_bytes']
CHANNEL_BASE = BOARD['hbm_base'] + FIRST_WEIGHT_BANK * CHANNEL_STRIDE
MUL_STYLE = 'lut'
# Register every AXI channel of every master at the kernel boundary (axi_master_slice).
# Off: ~9k LUT at the HBM edge, and Kyle's 200 MHz build met timing without them.
BOUNDARY_SLICES = False
KERNEL = 'bitnet_u55c'
# (field, width, direction from the master)
FIELDS = [('araddr', 40, 'o'), ('arlen', 8, 'o'), ('arsize', 3, 'o'), ('arburst', 2, 'o'), ('arid', 6, 'o'),
          ('arcache', 4, 'o'), ('arprot', 3, 'o'), ('arlock', 1, 'o'), ('arqos', 4, 'o'), ('arvalid', 1, 'o'),
          ('arready', 1, 'i'), ('rdata', 128, 'i'), ('rresp', 2, 'i'), ('rid', 6, 'i'), ('rlast', 1, 'i'),
          ('rvalid', 1, 'i'), ('rready', 1, 'o'), ('awaddr', 40, 'o'), ('awlen', 8, 'o'), ('awsize', 3, 'o'),
          ('awburst', 2, 'o'), ('awid', 6, 'o'), ('awcache', 4, 'o'), ('awprot', 3, 'o'), ('awlock', 1, 'o'),
          ('awqos', 4, 'o'), ('awvalid', 1, 'o'), ('awready', 1, 'i'), ('wdata', 128, 'o'),
          ('wstrb', 16, 'o'), ('wlast', 1, 'o'), ('wvalid', 1, 'o'), ('wready', 1, 'i'), ('bresp', 2, 'i'),
          ('bid', 6, 'i'), ('bvalid', 1, 'i'), ('bready', 1, 'o')]
SLAVE = [('awaddr', 16, 'i'), ('awprot', 3, 'i'), ('awvalid', 1, 'i'), ('awready', 1, 'o'), ('wdata', 32, 'i'),
         ('wstrb', 4, 'i'), ('wvalid', 1, 'i'), ('wready', 1, 'o'), ('bresp', 2, 'o'), ('bvalid', 1, 'o'),
         ('bready', 1, 'i'), ('araddr', 16, 'i'), ('arprot', 3, 'i'), ('arvalid', 1, 'i'), ('arready', 1, 'o'),
         ('rdata', 32, 'o'), ('rresp', 2, 'o'), ('rvalid', 1, 'o'), ('rready', 1, 'i')]
MASTERS = [f'ch{i:02d}' for i in range(CHANNELS)] + ['vec', 'attn']
# Sources in create_control_project.tcl order, with the U55C board package in place of rtl/'s.
RTL = ('bitnet_model_pkg.sv bitnet_channel_pkg.sv bitnet_float_pkg.sv bf16_mul.sv bf16_projection_scale.sv bf16_quant_params.sv '
       'bf16_quant_element.sv bf16_quantizer.sv quantized_activation_fanout.sv bf16_shared_quantizer.sv '
       'ternary_dot.sv ternary_matvec.sv axi_read_stream.sv axi_write_stream.sv axi_skid.sv axi_master_slice.sv '
       'ddr_test_engine.sv radix3_decode.sv radix3_matvec.sv stream_fifo.sv matvec_dma.sv matvec_partition_controller.sv '
       'matvec_parallel_dma.sv bitnet_fp32_pkg.sv fp32_divide.sv fp32_sqrt.sv fp32_cascade_sum.sv '
       'bf16_vector_core.sv fp32_cascade_sum_wide.sv bf16_vector_core_wide.sv bitnet_rope_pkg.sv rope_coefficients.sv bf16_rope_pair.sv rope_head_engine.sv '
       'vector_dma.sv fp32_fma.sv fp32_exp_negative.sv bf16_attention_score.sv '
       'attention_qk_engine.sv softmax_row_engine.sv attention_probability_engine.sv attention_weighted_v.sv '
       'attention_head_engine.sv attention_dma.sv attention_group_qk.sv attention_group_v.sv '
       'attention_group_head.sv attention_group_dma.sv bitnet_layer_pkg.sv kv_cache_controller.sv '
       'multihead_attention_controller.sv layer_controller.sv embedding_controller.sv decoder_controller.sv '
       'decoder_engine.sv lm_head_round.sv lm_head_dot.sv lm_head_stream_dot.sv lm_head_engine.sv lm_head_dma.sv '
       'lm_head_int8_pass.sv lm_head_two_pass_lane.sv '
       'lm_head_partition_controller.sv lm_head_parallel_dma.sv generation_controller.sv '
       'axi_bandwidth_monitor.sv bitnet_control.sv').split()


def w(n):
    return f'[{n - 1}:0] ' if n > 1 else ''


def top():
    flip = {'o': 'output', 'i': 'input'}
    ports = ['    input  logic ap_clk,', '    input  logic ap_rst_n,', '    output logic interrupt,']
    ports += [f'    {flip[d]:6} logic {w(n)}s_axi_control_{f},' for f, n, d in SLAVE]
    for m in MASTERS:
        for f, n, d in FIELDS:
            n = 64 if f.endswith('addr') else n
            ports.append(f'    {flip[d]:6} logic {w(n)}m_axi_{m}_{f},')
    ports[-1] = ports[-1].rstrip(',')
    body = []
    for f, n, d in FIELDS:
        body.append(f'    logic {w(n)}ch_{f} [{CHANNELS}];')
    if BOUNDARY_SLICES:
        body += boundary_slices()
    for i in range(CHANNELS if not BOUNDARY_SLICES else 0):
        m = f'ch{i:02d}'
        for f, n, d in FIELDS:
            if d == 'o':
                body.append(f'    assign m_axi_{m}_{f}=' + (f"{{24'd0,ch_{f}[{i}]}};" if f.endswith('addr') else f'ch_{f}[{i}];'))
            else:
                body.append(f'    assign ch_{f}[{i}]=m_axi_{m}_{f};')
    for m in ('vec', 'attn') if not BOUNDARY_SLICES else ():
        for f, n, d in FIELDS:
            if d == 'o' and f.endswith('addr'):
                body.append(f'    logic [39:0] {m}_{f};')
                body.append(f"    assign m_axi_{m}_{f}={{24'd0,{m}_{f}}};")
    # m_axi (DDR test engine) and mvm_axi (unused in the per-channel mapping) are not
    # kernel ports: their outputs dangle and their response inputs are held idle.
    for m in ('m', 'mvm'):
        for f, n, d in FIELDS:
            body.append(f'    logic {w(n)}{m}_{f};')
            if d == 'i':
                body.append(f"    assign {m}_{f}='0;")
    conn = [f'        .{f}(s_axi_control_{f}),'.replace(f'.{f}(', f'.s_axi_{f}(') for f, n, d in SLAVE]
    for m in ('m', 'mvm'):
        conn += [f'        .{m}_axi_{f}({m}_{f}),' for f, n, d in FIELDS]
    for m in ('vec', 'attn'):
        conn += [f'        .{m}_axi_{f}(' + (f'{m}_{f}' if BOUNDARY_SLICES or (d == 'o' and f.endswith('addr'))
                                            else f'm_axi_{m}_{f}') + '),' for f, n, d in FIELDS]
    conn += [f'        .ch_axi_{f}(ch_{f}),' for f, n, d in FIELDS]
    conn[-1] = conn[-1].rstrip(',')
    generics = ','.join(f'.{k}({v})' for k, v in GENERICS.items()) + f',.MUL_STYLE("{MUL_STYLE}")'
    generics += f",.CHANNEL_BASE(40'h{CHANNEL_BASE:010x}),.CHANNEL_STRIDE(40'h{CHANNEL_STRIDE:010x})"
    return ('// Generated by python -m tools.gen_u55c_kernel; do not edit.\n'
            '// Vitis RTL kernel top for the Alveo U55C: bitnet_control in the per-channel\n'
            f'// mapping, {CHANNELS} HBM masters plus dedicated vector and attention masters.\n'
            '// Compile with the banked sources from package_kernel.tcl and the U55C board package.\n'
            '`timescale 1ns / 1ps\n'
            f'module {KERNEL} (\n' + '\n'.join(ports) + '\n);\n' + '\n'.join(body) + '\n'
            f'    bitnet_control #({generics}) control (\n'
            '        .clk(ap_clk),\n        .resetn(ap_rst_n),\n        .irq(interrupt),\n' + '\n'.join(conn) +
            '\n    );\nendmodule\n')


def boundary_slices():
    """One axi_master_slice per master between bitnet_control and its kernel port."""
    body = []
    for m in ('vec', 'attn'):
        body += [f'    logic {w(n)}{m}_{f};' for f, n, d in FIELDS]
    for index, m in enumerate(MASTERS):
        inner = (lambda f, i=index: f'ch_{f}[{i}]') if m.startswith('ch') else (lambda f, m=m: f'{m}_{f}')
        body.append(f'    logic [39:0] {m}_port_araddr, {m}_port_awaddr;')
        body.append(f"    assign m_axi_{m}_araddr={{24'd0,{m}_port_araddr}};")
        body.append(f"    assign m_axi_{m}_awaddr={{24'd0,{m}_port_awaddr}};")
        pins = [f'.s_{f}({inner(f)})' for f, n, d in FIELDS]
        pins += [f'.m_{f}(' + (f'{m}_port_{f}' if f.endswith('addr') else f'm_axi_{m}_{f}') + ')' for f, n, d in FIELDS]
        body.append(f'    axi_master_slice slice_{m} (.clk(ap_clk),.resetn(ap_rst_n),\n        ' +
                    ',\n        '.join(','.join(pins[k:k + 6]) for k in range(0, len(pins), 6)) + ');')
    return body


def kernel_xml():
    ports = ['      <port name="s_axi_control" mode="slave" range="0x10000" dataWidth="32" portType="addressable" base="0x0"/>']
    ports += [f'      <port name="m_axi_{m}" mode="master" range="0xFFFFFFFFFFFFFFFF" dataWidth="128" portType="addressable" base="0x0"/>'
              for m in MASTERS]
    # One pointer argument per master so v++ can bind it to HBM banks. The kernel is
    # user-managed and takes its addresses from the compile-time HBM window, so these
    # offsets are placeholders in an unused part of the register map; the host never
    # writes them.
    args = [f'      <arg name="{m}" addressQualifier="1" id="{i}" port="m_axi_{m}" size="0x8" offset="0x{0xf000 + 8 * i:x}" '
            f'type="void*" hostOffset="0x0" hostSize="0x8"/>' for i, m in enumerate(MASTERS)]
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            '<!-- Generated by python -m tools.gen_u55c_kernel; do not edit. -->\n'
            '<root versionMajor="1" versionMinor="9">\n'
            f'  <kernel name="{KERNEL}" language="ip" vlnv="bitnet:kernel:{KERNEL}:1.0" attributes="" '
            'preferredWorkGroupSizeMultiple="0" workGroupSize="1" hwControlProtocol="user_managed">\n'
            '    <ports>\n' + '\n'.join(ports) + '\n    </ports>\n'
            '    <args>\n' + '\n'.join(args) + '\n    </args>\n'
            '  </kernel>\n</root>\n')


def package_tcl():
    prepared = {'bf16_quant_params.sv', 'bf16_quant_element.sv', 'rope_coefficients.sv',
                'layer_controller.sv', 'bitnet_control.sv', 'vector_dma.sv', 'lm_head_parallel_dma.sv',
                'axi_read_stream.sv'}
    rtl = ' \\\n    '.join(f'${"prepared" if n in prepared else "root/rtl"}/{n}' for n in RTL)
    assoc = '\n'.join(f'ipx::associate_bus_interfaces -busif m_axi_{m} -clock ap_clk $core' for m in MASTERS)
    # Register map for the packager: one 64-bit pointer register per master, at the
    # placeholder offsets kernel.xml uses, each tied to its m_axi interface.
    assoc += ('\nset mem_map [ipx::add_memory_map s_axi_control $core]'
              '\nset block [ipx::add_address_block registers $mem_map]'
              '\nset_property range 0x10000 $block'
              '\nset_property width 32 $block'
              '\nset_property slave_memory_map_ref s_axi_control [ipx::get_bus_interfaces -of $core s_axi_control]')
    for i, m in enumerate(MASTERS):
        assoc += (f'\nset reg [ipx::add_register -quiet {m} $block]'
                  f'\nset_property address_offset 0x{0xf000 + 8 * i:x} $reg'
                  f'\nset_property size 64 $reg'
                  f'\nset_property value m_axi_{m} [ipx::add_register_parameter -quiet ASSOCIATED_BUSIF $reg]')
    return f'''# Generated by python -m tools.gen_u55c_kernel; do not edit.
# Package bitnet_u55c as a Vitis RTL kernel (.xo). Run from the repository root:
#   vivado -mode batch -source boards/u55c/vitis/package_kernel.tcl
# This script is invoked by link_banked.sh from a private packaging directory.
set root [file normalize [file join [file dirname [info script]] ../../..]]
set work [pwd]
set prepared $work/prepared_rtl
exec python3 $root/tools/inline_u55c_roms.py $root/rtl $prepared
create_project -force kernel_pack $work/project -part xcu55c-fsvh2892-2L-e
add_files -norecurse [list \\
    $root/boards/u55c/bitnet_board_pkg.sv \\
    {rtl} \\
    $root/boards/u55c/vitis/{KERNEL}.sv]
set_property top {KERNEL} [get_filesets sources_1]
update_compile_order -fileset sources_1
ipx::package_project -root_dir $work/ip -vendor bitnet -library kernel -taxonomy /KernelIP -import_files -set_current true
set core [ipx::current_core]
set_property core_revision 1 $core
set_property sdx_kernel true $core
set_property sdx_kernel_type rtl $core
set_property ipi_drc {{ignore_freq_hz true}} $core
set_property vitis_drc {{ctrl_protocol user_managed}} $core
ipx::associate_bus_interfaces -busif s_axi_control -clock ap_clk $core
{assoc}
ipx::create_xgui_files $core
ipx::update_checksums $core
ipx::check_integrity -kernel $core
ipx::save_core $core
package_xo -force -xo_path $work/{KERNEL}.xo -kernel_name {KERNEL} -ip_directory $work/ip -ctrl_protocol user_managed
puts "PACKAGED: $work/{KERNEL}.xo"
'''


def connectivity(global_map):
    lines = ['# Generated by python -m tools.gen_u55c_kernel; do not edit.']
    clock_mhz, remainder = divmod(BOARD['kernel_clock_hz'], 1000000)
    if remainder:
        raise ValueError('The Vitis link config requires an integer MHz kernel clock')
    if global_map:
        lines += ['# Full-HBM visibility for the banked wrapper, for link diagnostics.']
    else:
        lines += ['# Lane i streams weights from HBM[i+3] and accesses shared operands/results',
                  '# at HBM[0:2]. Vitis requires one contiguous address range per master.']
    lines += [f'kernel_frequency=0:{clock_mhz}', '', '[connectivity]', f'nk={KERNEL}:1:{KERNEL}_1']
    for i in range(CHANNELS):
        end = 31 if global_map else FIRST_WEIGHT_BANK + i
        lines.append(f'sp={KERNEL}_1.ch{i:02d}:HBM[0:{end}]')
    shared_end = 31 if global_map else FIRST_WEIGHT_BANK - 1
    lines += [f'sp={KERNEL}_1.vec:HBM[0:{shared_end}]', f'sp={KERNEL}_1.attn:HBM[0:{shared_end}]',
              f'slr={KERNEL}_1:SLR0', '']
    return '\n'.join(lines)


def kernel_clock_tcl():
    """Pin the kernel MMCM's generated clock to memory.json's kernel clock.

    The 202210.1 shell feeds clock index 0 from a 100 MHz reference; Vitis and XRT
    reprogram that MMCM to any requested rate, so 250 MHz is a ratio of 5/2 here.
    """
    from fractions import Fraction
    ratio = Fraction(BOARD['kernel_clock_hz'], 100_000_000)
    period = Fraction(10**9, BOARD['kernel_clock_hz'])
    if period.denominator > 1000:
        raise ValueError('Kernel clock period must be a whole number of picoseconds')
    mhz = BOARD['kernel_clock_hz'] / 1e6
    scale = f'-multiply_by {ratio.numerator}' + (f' -divide_by {ratio.denominator}' if ratio.denominator > 1 else '')
    period_text = f'{float(period):.3f}'.rstrip('0').rstrip('.') if period.denominator > 1 else f'{int(period)}.0'
    return f"""# Match the physical kernel clock constraint to the {mhz:g} MHz scalable clock
# requested in xrt.cfg. The 202210.1 U55C shell supplies a 100 MHz reference.
set mmcm level0_i/ulp/ulp_ucs/inst/aclk_kernel_00_hierarchy/clkwiz_aclk_kernel_00/inst/CLK_CORE_DRP_I/clk_inst/mmcme4_adv_inst
set ref_pin [get_pins $mmcm/CLKIN1]
set out_pin [get_pins $mmcm/CLKOUT0]
set ref_clock [get_clocks -of_objects $ref_pin]
if {{[llength $ref_clock] != 1 || [get_property PERIOD $ref_clock] != 10.0}} {{
    error "Unexpected U55C kernel reference clock on $ref_pin"
}}
set kernel_clock clk_kernel_00_unbuffered_net
create_generated_clock -name $kernel_clock -source $ref_pin {scale} $out_pin
set kernel_period [get_property PERIOD [get_clocks -of_objects $out_pin]]
if {{abs($kernel_period - {period_text}) > 0.001}} {{
    error "U55C kernel clock period is $kernel_period ns, expected {period_text.rstrip('0').rstrip('.') if '.' in period_text else period_text} ns"
}}
puts "U55C kernel clock constrained to $kernel_period ns on $out_pin"
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    outputs = {OUT / f'{KERNEL}.sv': top(), OUT / 'kernel.xml': kernel_xml(),
               OUT / 'package_kernel.tcl': package_tcl(),
               OUT / 'connectivity.cfg': connectivity(False), OUT / 'connectivity_global.cfg': connectivity(True),
               OUT / 'u55c_kernel_clock.tcl': kernel_clock_tcl()}
    OUT.mkdir(parents=True, exist_ok=True)
    for path, text in outputs.items():
        if args.check:
            if not path.exists() or path.read_bytes() != text.encode():
                raise SystemExit(f'Stale kernel file: {path}')
        else:
            path.write_bytes(text.encode())
    print('PASS: U55C kernel files are consistent')


if __name__ == '__main__':
    main()
