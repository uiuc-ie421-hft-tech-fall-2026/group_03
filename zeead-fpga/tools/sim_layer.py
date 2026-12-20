"""Verify the resident decoder-layer controller with stalled engine peers."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ownership-only',action='store_true')
    parser.add_argument('--bounded',action='store_true',help='Use a short layer/position sweep in controller tests')
    parser.add_argument('--shared-quant',action='store_true')
    parser.add_argument('--mvm-ports',type=int,choices=(2,4,16,32),default=2,
                        help='2 or 4: KV260 port mapping; 16 or 32: per-channel mapping (BITNET_CHANNEL_PORTS)')
    parser.add_argument('--group-heads', type=int, choices=(1,2,4), default=1)
    parser.add_argument('--channel-images', action='store_true',
                        help='Per-channel weights: load build/model/channelNN.bin, poison the contiguous '
                             'projection weights, and compile with the U55C board package')
    parser.add_argument('--vector-lanes', type=int, choices=(1,2,4,8), default=1,
                        help='Vector core elements per cycle (bf16_vector_core_wide); needs --mvm-ports 16 or 32')
    parser.add_argument('--prefetch', type=int, default=0, metavar='BEATS',
                        help='Per-lane matvec weight prefetch FIFO depth (power of two); needs --mvm-ports 16 or 32')
    parser.add_argument('--weighted-dimensions', type=int, choices=(4,8), default=4,
                        help='Grouped-attention weighted-V dimensions per issue')
    parser.add_argument('--dma', action='store_true', help='Run all real engines against the complete layer trace')
    parser.add_argument('--control', action='store_true', help='Run the real layer through public AXI-Lite control (implies --dma)')
    parser.add_argument('--vivado-bin', type=Path,
                        default=Path(os.environ.get('VIVADO_BIN', '/tools/Xilinx/2025.2/Vivado/bin')))
    args = parser.parse_args()
    if args.ownership_only and (not args.control or args.mvm_ports!=4):
        parser.error('--ownership-only requires --control --mvm-ports 4')
    if args.shared_quant and not args.control: parser.error('--shared-quant requires --control')
    args.dma = args.dma or args.control
    out = ROOT / ('build/layer_control_dma_sim' if args.control else 'build/layer_dma_sim' if args.dma else 'build/layer_sim')
    if args.group_heads!=1: out=out.with_name(out.name+f'-group{args.group_heads}')
    if args.mvm_ports!=2:
        if not args.control: parser.error('--mvm-ports requires --control')
        out=out.with_name(out.name+f'-mvm{args.mvm_ports}')
    if args.shared_quant: out=out.with_name(out.name+'-shared')
    if args.channel_images:
        if args.mvm_ports < 8: parser.error('--channel-images needs --mvm-ports 16 or 32')
        out=out.with_name(out.name+'-channels')
    if args.vector_lanes!=1:
        if args.mvm_ports < 8: parser.error('--vector-lanes needs --mvm-ports 16 or 32')
        out=out.with_name(out.name+f'-vec{args.vector_lanes}')
    if args.prefetch:
        if args.mvm_ports < 8 or args.prefetch & (args.prefetch-1): parser.error('--prefetch needs --mvm-ports 16 or 32 and a power of two')
        out=out.with_name(out.name+f'-pf{args.prefetch}')
    if args.weighted_dimensions!=4: out=out.with_name(out.name+f'-wv{args.weighted_dimensions}')
    if args.ownership_only: out=out.with_name(out.name+'-ownership')
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    sources = ['boards/u55c/bitnet_board_pkg.sv' if args.channel_images else 'rtl/bitnet_board_pkg.sv',
               'rtl/bitnet_model_pkg.sv', 'rtl/bitnet_layer_pkg.sv',
               'rtl/kv_cache_controller.sv', 'rtl/multihead_attention_controller.sv',
               'rtl/layer_controller.sv']
    extra_inputs = []
    fixtures = None
    top = 'layer_control_dma_tb' if args.control else 'layer_dma_tb' if args.dma else 'layer_controller_tb'
    if args.dma:
        from tools.layer_fixtures import generate
        fixtures = generate(out)
        if args.channel_images:
            from tools.layer_fixtures import channel_fixtures
            fixtures['channels'] = channel_fixtures(out)
            sources.insert(3, 'rtl/bitnet_channel_pkg.sv')
            extra_inputs += ['build/model/channels.json']
        sources += ['rtl/bitnet_float_pkg.sv', 'rtl/bitnet_fp32_pkg.sv',
                    'rtl/fp32_divide.sv', 'rtl/fp32_sqrt.sv', 'rtl/fp32_cascade_sum.sv','rtl/bf16_vector_core.sv',
                    'rtl/bitnet_rope_pkg.sv', 'rtl/rope_coefficients.sv', 'rtl/bf16_rope_pair.sv',
                    'rtl/rope_head_engine.sv', 'rtl/axi_read_stream.sv', 'rtl/axi_write_stream.sv',
                    'rtl/vector_dma.sv', 'rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv',
                    'rtl/bf16_attention_score.sv', 'rtl/attention_qk_engine.sv', 'rtl/softmax_row_engine.sv',
                    'rtl/attention_probability_engine.sv', 'rtl/attention_weighted_v.sv',
                    'rtl/attention_head_engine.sv', 'rtl/attention_dma.sv',
                    'rtl/bf16_quant_params.sv', 'rtl/bf16_quant_element.sv', 'rtl/bf16_quantizer.sv',
                    'rtl/bf16_mul.sv', 'rtl/bf16_projection_scale.sv', 'rtl/ternary_dot.sv',
                    'rtl/ternary_matvec.sv', 'rtl/matvec_dma.sv', 'tests/axi_test_memory.sv']
        sources += ['rtl/'+name+'.sv' for name in ['radix3_decode','radix3_matvec','attention_group_qk','attention_group_v','attention_group_head','attention_group_dma']]
        for name in ['rope_frequency.mem', 'rope_atan.mem', 'quant_scale.mem', 'quant_coeff.mem']:
            shutil.copyfile(ROOT / 'rtl' / name, out / name)
            extra_inputs.append('rtl/' + name)
        extra_inputs += ['tools/layer_fixtures.py', 'tools/attention_reference.py',
                         'model/layout.json', 'model/source.lock.json']
    if args.control:
        sources += ['rtl/quantized_activation_fanout.sv','rtl/bf16_shared_quantizer.sv','rtl/matvec_partition_controller.sv',
                    'rtl/matvec_parallel_dma.sv','tests/axi_multiport_test_memory.sv']
        sources += ['rtl/ddr_test_engine.sv', 'rtl/embedding_controller.sv', 'rtl/decoder_controller.sv', 'rtl/decoder_engine.sv', 'rtl/lm_head_round.sv', 'rtl/lm_head_dot.sv','rtl/lm_head_stream_dot.sv', 'rtl/lm_head_engine.sv', 'rtl/lm_head_dma.sv', 'rtl/lm_head_partition_controller.sv', 'rtl/lm_head_parallel_dma.sv', 'rtl/generation_controller.sv', 'rtl/axi_bandwidth_monitor.sv', 'rtl/bitnet_control.sv']
    if args.vector_lanes!=1:
        sources[sources.index('rtl/bf16_vector_core.sv')+1:sources.index('rtl/bf16_vector_core.sv')+1] = [
            'rtl/fp32_cascade_sum_wide.sv', 'rtl/bf16_vector_core_wide.sv']
    if args.prefetch:
        sources.insert(sources.index('rtl/matvec_dma.sv'), 'rtl/stream_fifo.sv')
    sources += [f'tests/{top}.sv']
    completed = None
    verified = None
    measurements = []
    if not args.dma:
        extra_inputs.append('tests/layer_descriptor_oracle.svh')
    source_hashes = {p: sha256(ROOT / p) for p in sources + extra_inputs + ['tools/sim_layer.py']}
    defines = (['-d', 'BITNET_CHANNEL_PORTS'] if args.mvm_ports >= 8 else []) + (['-d', 'BITNET_CHANNEL_IMAGES'] if args.channel_images else [])
    for command in [['xvlog', '--sv', '-i', str(ROOT / 'tests'), *defines, *[str(ROOT / p) for p in sources]],
                    ['xelab', top, '-generic_top',f'GROUP_HEADS={args.group_heads}', *(['-generic_top',f'MVM_PORTS={args.mvm_ports}','-generic_top',f'SHARED_QUANT={int(args.shared_quant)}'] if args.control else []),
                     *(['-generic_top',f'VECTOR_LANES={args.vector_lanes}'] if args.vector_lanes!=1 else []),
                     *(['-generic_top',f'WEIGHT_PREFETCH={args.prefetch}'] if args.prefetch else []),
                     *(['-generic_top',f'WEIGHTED_DIMENSIONS={args.weighted_dimensions}'] if args.weighted_dimensions!=4 else []),
                     *(['-generic_top',f'CHANNEL_BASE_PAGES={fixtures["channels"]["channel_base"]>>12}',
                        '-generic_top',f'CHANNEL_STRIDE_PAGES={fixtures["channels"]["channel_stride"]>>12}'] if args.channel_images else []), '-s', 'layer_sim', '--timescale', '1ns/1ps'],
                    ['xsim', 'layer_sim', '-runall', *(['-testplusarg','OWNERSHIP_ONLY'] if args.ownership_only else []),
                     *(['-testplusarg','BOUNDED'] if args.bounded and not args.dma else [])]]:
        result = subprocess.run([str(args.vivado_bin / command[0]), *command[1:]], cwd=out,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(result.stdout, end='', flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0] == 'xsim':
            completed = re.search(r'PASS: (\d+) layer commands', result.stdout)
            if not completed:
                raise SystemExit('Layer simulation did not complete')
            if args.ownership_only and 'PASS: standalone projection ownership conflicts and all-peer drain' not in result.stdout:
                raise SystemExit('Ownership checks did not complete')
            if args.dma and not args.ownership_only:
                verified = re.search(r'VERIFIED: (\d+) stages / (\d+) BF16 intermediate elements', result.stdout)
                if not verified or int(verified[1]) < 90 or int(verified[2]) < fixtures['compared_elements_per_token'] * 5:
                    raise SystemExit('Missing full-layer intermediate comparisons')
                measurements = [dict(zip(['command', 'error', 'stages', 'cycles', 'read_beats', 'write_beats'],
                                         map(int, row))) for row in re.findall(
                    r'LAYER: command=(\d+) error=(\d+) stages=(\d+) cycles=(\d+) reads=(\d+) writes=(\d+)',
                    result.stdout)]
                if args.channel_images and len(re.findall(r'CHANNEL: \d+ read_bursts=[1-9]', result.stdout)) != args.mvm_ports:
                    raise SystemExit('Not every channel image was read')
                if len(measurements) != int(completed[1]):
                    raise SystemExit('Missing per-command measurements')
    if any(sha256(ROOT / p) != digest for p, digest in source_hashes.items()):
        raise SystemExit('Simulation sources changed during the run')
    record = dict(passed=True, shared_quant=args.shared_quant, mvm_ports=args.mvm_ports, group_heads=args.group_heads,
                  channel_images=args.channel_images,
                  **({'vector_lanes': args.vector_lanes} if args.vector_lanes!=1 else {}),
                  **({'weight_prefetch': args.prefetch} if args.prefetch else {}),
                  bounded=args.bounded and not args.dma, commands=int(completed[1]),
                  scope=('Standalone four-port projection conflict rejection against vector/attention, real DMA and drain; no layer numerical validation or physical deployment' if args.ownership_only else
                         'Complete resident layer-0 through public AXI-Lite, with actual DMA engines, ownership and IRQ checks; not physical deployment'
                         if args.control else 'Complete resident layer-0 with actual vector/matvec/attention DMA engines; not physical deployment'
                         if args.dma else 'Complete layer command sequencing with behavioral engine peers; '
                         'not DMA arithmetic, complete-layer numerical validation or deployment'),
                  fixtures=fixtures, verified_stages=int(verified[1]) if verified else None,
                  verified_elements=int(verified[2]) if verified else None,
                  measurements=measurements, sources=source_hashes)
    (out / 'results.json').write_text(json.dumps(record, indent=2) + '\n')


if __name__ == '__main__':
    main()
