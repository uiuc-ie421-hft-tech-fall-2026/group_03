"""Verify embedding/all-layer/final-norm token sequencing with stalled peers."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--engine-layer', action='store_true', help='Run the complete layer contract through shared decoder diagnostic ports')
    parser.add_argument('--engine', action='store_true', help='Run all actual controllers against stalled arithmetic peers')
    parser.add_argument('--bounded', action='store_true', help='Limit controller context sweeps to two tokens')
    parser.add_argument('--vivado-bin', type=Path, default=Path(os.environ.get(
        'VIVADO_BIN', '/tools/Xilinx/2025.2/Vivado/bin')))
    args = parser.parse_args()
    out = ROOT / ('build/decoder_engine_layer_sim' if args.engine_layer else 'build/decoder_engine_sim' if args.engine else 'build/decoder_sim')
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    sources = ['rtl/bitnet_board_pkg.sv', 'rtl/bitnet_model_pkg.sv',
               'rtl/bitnet_layer_pkg.sv', 'rtl/decoder_controller.sv',
               'tests/decoder_controller_tb.sv']
    top = 'decoder_controller_tb'
    defines = []
    if args.engine_layer or args.engine:
        top = 'layer_controller_tb' if args.engine_layer else 'decoder_engine_tb'
        defines = ['-d', 'DECODER_ENGINE_TEST'] if args.engine_layer else []
        sources = sources[:-1] + ['rtl/embedding_controller.sv', 'rtl/kv_cache_controller.sv',
                                  'rtl/multihead_attention_controller.sv', 'rtl/layer_controller.sv',
                                  'rtl/decoder_engine.sv']
        sources += ['tests/decoder_engine_layer_adapter.sv', 'tests/layer_controller_tb.sv'] if args.engine_layer else ['tests/decoder_engine_tb.sv']
    extra = ['tests/layer_descriptor_oracle.svh'] if args.engine_layer or args.engine else []
    hashes = {p: sha256(ROOT / p) for p in sources + extra + ['tools/sim_decoder.py']}
    completed = None
    for command in [['xvlog', '--sv', '-i', str(ROOT / 'tests'), *defines, *[str(ROOT / p) for p in sources]],
                    ['xelab', top, '-s', 'decoder_sim', '--timescale', '1ns/1ps'],
                    ['xsim', 'decoder_sim', '-runall', *(['-testplusarg','BOUNDED'] if args.bounded else [])]]:
        result = subprocess.run([str(args.vivado_bin / command[0]), *command[1:]],
                                cwd=out, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True)
        print(result.stdout, end='', flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0] == 'xsim':
            completed = re.search(r'PASS: (\d+) (?:decoder|layer) commands', result.stdout)
    if not completed or any(sha256(ROOT / p) != h for p, h in hashes.items()):
        raise SystemExit('Simulation incomplete or sources changed during execution')
    record = dict(passed=True, bounded=args.bounded, commands=int(completed[1]), sources=hashes,
                  scope=('Shared decoder diagnostic layer path with actual layer/cache controllers and behavioral arithmetic peers; '
                         if args.engine_layer else 'Actual embedding/layer/cache controllers with shared engine arbitration and behavioral arithmetic peers; '
                         if args.engine else 'Token embedding/all-layer/final-norm sequencing with behavioral child peers; ') +
                        'not arithmetic/DMA integration, full-model numerical verification or deployment')
    (out / 'results.json').write_text(json.dumps(record, indent=2) + '\n')


if __name__ == '__main__':
    main()
