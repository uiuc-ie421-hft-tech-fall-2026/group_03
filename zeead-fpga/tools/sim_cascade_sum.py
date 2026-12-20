"""Compare RTL RMSNorm sums with pinned PyTorch across every supported length."""
import json
import re
import subprocess
import argparse
from pathlib import Path

import numpy as np
import torch

from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.numerical import bf16_bits, bf16_float


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--quick', action='store_true',
                        help='Check a bounded set of shapes and at most 32 trace contexts')
    parser.add_argument('--trace', type=Path,
                        help='Optional model_vectors.npz to include in quick mode')
    parser.add_argument('--wide', type=int, choices=(1, 2, 4),
                        help='Check fp32_cascade_sum_wide with W squares per cycle instead')
    args = parser.parse_args()
    torch.set_num_threads(1)
    torch.set_flush_denormal(False)
    if torch.__version__ != '2.8.0+cpu':
        raise ValueError('Use pinned PyTorch')
    out = ROOT / ('build/cascade_sum_sim' + (f'_wide{args.wide}' if args.wide else ''))
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    rng = np.random.default_rng(17260)
    rows = []
    lengths = [8, 16, 24, 40, 128, 504, 512, 520, 640, 2048, 2560, 6912] if args.quick else range(8, 6913, 8)
    for length in lengths:
        rows.append(bf16_bits(np.ldexp(rng.uniform(-1, 1, length).astype(np.float32),
                                     rng.integers(-20, 20, length))))
    trace = args.trace or ROOT / 'build/reference/full_model/model_vectors.npz'
    if not args.quick or args.trace is not None:
        with np.load(trace) as data:
            if args.quick:
                remaining = max(0, 32-len(rows)-2)
                rows.extend(data['embeddings'][:remaining])
                remaining = max(0, 32-len(rows)-2)
                for layer in range(30):
                    if remaining <= 0:
                        break
                    layer_rows = data[f'layer{layer}.streamed'][0]
                    take = min(remaining, len(layer_rows))
                    rows.extend(layer_rows[:take])
                    remaining -= take
            else:
                rows.extend(data['embeddings'])
                for layer in range(30):
                    rows.extend(data[f'layer{layer}.streamed'][0])
    rows.extend([np.zeros(6912, dtype=np.uint16), np.full(6912, 0x3f80, dtype=np.uint16)])
    with (out / 'vectors.txt').open('w') as f:
        f.write(f'{len(rows)}\n')
        for row in rows:
            x = torch.from_numpy(bf16_float(row).copy())
            squares = x*x
            expected = int(squares.sum().numpy().view(np.uint32))
            f.write(f'{len(row)} {expected:08x}\n')
            f.writelines(f'{int(v):08x}\n' for v in squares.numpy().view(np.uint32))
    sources = ['rtl/bitnet_fp32_pkg.sv', 'rtl/fp32_cascade_sum.sv',
               'tests/fp32_cascade_sum_tb.sv', 'tools/sim_cascade_sum.py']
    top = 'fp32_cascade_sum_tb'
    if args.wide:
        sources = ['rtl/bitnet_fp32_pkg.sv', 'rtl/fp32_cascade_sum_wide.sv',
                   'tests/fp32_cascade_sum_wide_tb.sv', 'tools/sim_cascade_sum.py']
        top = 'fp32_cascade_sum_wide_tb'
    hashes = {p: sha256(ROOT/p) for p in sources}
    completed = None
    for command in [['xvlog', '--sv', *[str(ROOT/p) for p in sources[:3]]],
                    ['xelab', top, *(['-generic_top', f'W={args.wide}'] if args.wide else []), '-s', 'cascade_sim'],
                    ['xsim', 'cascade_sim', '-runall']]:
        result = subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0], *command[1:]],
                                cwd=out, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(result.stdout, end='', flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0] == 'xsim':
            completed = re.search(r'PASS: (\d+) cascade reductions', result.stdout)
    if not completed or int(completed[1]) != len(rows):
        raise SystemExit('Incomplete simulation')
    if any(sha256(ROOT/p) != h for p, h in hashes.items()):
        raise SystemExit('Sources changed during simulation')
    record = dict(passed=True, cases=len(rows), sources=hashes,
                  trace_sha256=sha256(trace) if not args.quick or args.trace is not None else None,
                  vectors_sha256=sha256(out/'vectors.txt'),
                  scope=('Standalone FP32 square reduction against pinned Torch sum; bounded shapes '
                         'and at most 32 model contexts, zero/constant rows, input stalls, busy command '
                         'rejection and active reset.' if args.quick else
                         'Standalone FP32 square reduction against pinned Torch sum; every aligned '
                         'length 8..6912, 155 full-model hidden rows, zero/constant rows, input stalls, '
                         'busy command rejection and active reset. Not vector integration or hardware deployment.'))
    (out/'results.json').write_text(json.dumps(record, indent=2)+'\n')


if __name__ == '__main__':
    main()
