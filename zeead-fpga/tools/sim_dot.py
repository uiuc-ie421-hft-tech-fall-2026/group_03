#!/usr/bin/env python3
"""Generate vectors and run the ternary primitive in Vivado XSim."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess

from tools.dot_vectors import generate
from tools.model_spec import ROOT, MODEL_ABI
from tools.fetch_model import sha256


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--group-heads',type=int,choices=(1,2,4),default=1)
    parser.add_argument('--checkpoint', type=Path)
    parser.add_argument('--control', action='store_true', help='Run the AXI-Lite control integration test')
    parser.add_argument('--ddr-only', action='store_true', help='Stop the control test after DDR diagnostics')
    parser.add_argument('--vivado-bin', type=Path,
                        default=Path(os.environ.get('VIVADO_BIN', '/tools/Xilinx/2025.2/Vivado/bin')))
    args = parser.parse_args()
    if args.ddr_only and not args.control: parser.error('--ddr-only requires --control')
    work = ROOT / ('build/control_sim' if args.control else 'build/sim')
    if args.control and args.group_heads!=1: work=work.with_name(work.name+f'-group{args.group_heads}')
    (work / 'results.json').unlink(missing_ok=True)
    generate(work, args.checkpoint)
    counts = json.loads((work / 'dot_vectors.json').read_text())
    top = 'bitnet_control_tb' if args.control else 'ternary_dot_tb'
    sources = [ROOT / 'rtl/ternary_dot.sv']
    if args.control:
        for name in ['quant_scale.mem','quant_coeff.mem','rope_frequency.mem','rope_atan.mem']: shutil.copyfile(ROOT/'rtl'/name,work/name)
        sources.extend(ROOT / f'rtl/{name}' for name in ['bitnet_float_pkg.sv','bf16_quant_params.sv','bf16_quant_element.sv','bf16_quantizer.sv','bf16_mul.sv','bf16_projection_scale.sv','bitnet_board_pkg.sv', 'bitnet_model_pkg.sv', 'axi_read_stream.sv',
                       'axi_write_stream.sv', 'ddr_test_engine.sv', 'ternary_matvec.sv', 'matvec_dma.sv', 'bitnet_fp32_pkg.sv',
                       'fp32_divide.sv', 'fp32_sqrt.sv', 'fp32_cascade_sum.sv', 'bf16_vector_core.sv', 'bitnet_rope_pkg.sv', 'rope_coefficients.sv', 'bf16_rope_pair.sv', 'rope_head_engine.sv', 'vector_dma.sv', 'fp32_fma.sv', 'fp32_exp_negative.sv', 'bf16_attention_score.sv', 'attention_qk_engine.sv', 'softmax_row_engine.sv', 'attention_probability_engine.sv', 'attention_weighted_v.sv', 'attention_head_engine.sv', 'attention_dma.sv', 'bitnet_layer_pkg.sv', 'kv_cache_controller.sv', 'multihead_attention_controller.sv', 'layer_controller.sv', 'lm_head_round.sv', 'lm_head_dot.sv', 'lm_head_stream_dot.sv', 'lm_head_engine.sv', 'lm_head_dma.sv', 'lm_head_partition_controller.sv', 'lm_head_parallel_dma.sv', 'generation_controller.sv', 'axi_bandwidth_monitor.sv', 'bitnet_control.sv'])
        control_index = sources.index(ROOT / 'rtl/bitnet_control.sv')
        sources[control_index:control_index] = [ROOT / 'rtl' / name for name in
                                             ['radix3_decode.sv','radix3_matvec.sv','matvec_partition_controller.sv','matvec_parallel_dma.sv']]
        control_index = sources.index(ROOT / 'rtl/bitnet_control.sv')
        sources[control_index:control_index] = [ROOT / 'rtl' / name for name in
                                             ['embedding_controller.sv', 'decoder_controller.sv', 'decoder_engine.sv']]
        sources.extend(ROOT/'rtl'/f'{name}.sv' for name in ['attention_group_qk','attention_group_v','attention_group_head','attention_group_dma'])
        sources.append(ROOT / 'tests/axi_test_memory.sv')
    sources.append(ROOT / f'tests/{top}.sv')
    tracked = sources + [ROOT/'tools/sim_dot.py', ROOT/'tools/dot_vectors.py']
    if args.control:
        tracked += [ROOT/'rtl'/name for name in ['quant_scale.mem','quant_coeff.mem','rope_frequency.mem','rope_atan.mem']]
    hashes = {str(p.relative_to(ROOT)):sha256(p) for p in tracked}
    for command in [
        ['xvlog', '--sv', *map(str, sources)],
        ['xelab', top, *(['-generic_top',f'GROUP_HEADS={args.group_heads}'] if args.control else []), '-s', top + '_sim'],
        ['xsim', top + '_sim', '-runall', '-testplusarg', f'BEATS={counts["beats"]}',
         '-testplusarg', f'PACKETS={counts["packets"]}',
         *(['-testplusarg', 'DDR_ONLY'] if args.ddr_only else [])],
    ]:
        executable = shutil.which(command[0]) or str(args.vivado_bin / command[0])
        result = subprocess.run([executable, *command[1:]], cwd=work, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        print(result.stdout, end='', flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0] == 'xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not report completion')
    if any(sha256(ROOT/p)!=h for p,h in hashes.items()):
        raise SystemExit('Sources changed during simulation')
    record = dict(passed=True,group_heads=args.group_heads,ddr_only=args.ddr_only,**counts,sources=hashes,
                  vectors={name:sha256(work/name) for name in ['dot_beats.hex','dot_expected.hex']},
                  scope=('DDR diagnostic AXI-Lite/IRQ, stalled writes, read/checksum/mismatch, wrap, boundary, invalid commands and reset; no deployment'
                         if args.ddr_only else 'Public AXI-Lite/IRQ, dual-matvec numerical results and port exclusion, LM-head numerical/fault checks, generation ownership/output with stub children and real decoder fault; no deployment')
                        if args.control else 'Ternary arithmetic stream simulation; no deployment')
    if args.control: record['model_abi']=MODEL_ABI
    (work/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__ == '__main__':
    main()
