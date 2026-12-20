"""Verify resident embedding lookup, bounds and copy-engine completion."""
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
    parser.add_argument('--dma', action='store_true')
    parser.add_argument('--vivado-bin', type=Path, default=Path(os.environ.get(
        'VIVADO_BIN', '/tools/Xilinx/2025.2/Vivado/bin')))
    args = parser.parse_args()
    layout = json.loads((ROOT / 'model/layout.json').read_text())
    embedding = next(t for t in layout['tensors'] if t['name'] == 'model.embed_tokens.weight')
    if (embedding['offset'], embedding['bytes'], embedding['shape'], embedding['format']) != (
            4096, 656670720, [128256, 2560], 'bf16_le'):
        raise ValueError('Update the independent embedding test oracle for the changed layout')
    top = 'embedding_dma_tb' if args.dma else 'embedding_controller_tb'
    out = ROOT / ('build/embedding_dma_sim' if args.dma else 'build/embedding_sim')
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    sources = ['rtl/bitnet_board_pkg.sv', 'rtl/bitnet_model_pkg.sv',
               'rtl/bitnet_layer_pkg.sv', 'rtl/embedding_controller.sv']
    extra = ['tools/sim_embedding.py', 'model/layout.json']
    if args.dma:
        sources += ['rtl/bitnet_float_pkg.sv', 'rtl/bitnet_fp32_pkg.sv',
                    'rtl/fp32_divide.sv', 'rtl/fp32_sqrt.sv', 'rtl/fp32_cascade_sum.sv','rtl/bf16_vector_core.sv',
                    'rtl/bitnet_rope_pkg.sv', 'rtl/rope_coefficients.sv',
                    'rtl/bf16_rope_pair.sv', 'rtl/rope_head_engine.sv',
                    'rtl/axi_read_stream.sv', 'rtl/axi_write_stream.sv',
                    'rtl/vector_dma.sv', 'tests/axi_test_memory.sv']
        for name in ['rope_frequency.mem', 'rope_atan.mem']:
            shutil.copyfile(ROOT / 'rtl' / name, out / name)
            extra.append('rtl/' + name)
    sources.append(f'tests/{top}.sv')
    hashes = {p: sha256(ROOT / p) for p in sources + extra}
    completed = None
    for command in [['xvlog', '--sv', *[str(ROOT / p) for p in sources]],
                    ['xelab', top, '-s', 'embedding_sim', '--timescale', '1ns/1ps'],
                    ['xsim', 'embedding_sim', '-runall']]:
        result = subprocess.run([str(args.vivado_bin / command[0]), *command[1:]],
                                cwd=out, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True)
        print(result.stdout, end='', flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0] == 'xsim':
            completed = re.search(r'PASS: (\d+) embedding commands', result.stdout)
    if not completed:
        raise SystemExit('Embedding simulation did not complete')
    if any(sha256(ROOT / p) != h for p, h in hashes.items()):
        raise SystemExit('Simulation sources changed during execution')
    record = dict(passed=True, commands=int(completed[1]), sources=hashes,
                  scope=('Embedding controller through real vector DMA and queued AXI memory'
                         if args.dma else 'All vocabulary addresses with a stalled copy peer') +
                  '; not public control integration or physical deployment')
    (out / 'results.json').write_text(json.dumps(record, indent=2) + '\n')


if __name__ == '__main__':
    main()
