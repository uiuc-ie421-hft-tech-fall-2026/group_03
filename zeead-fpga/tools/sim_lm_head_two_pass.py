"""Exact two-pass LM head at 16 lanes: int8 pass 1, BF16 rescore, BF16 fallback.

Builds TOTAL_ROWS = lanes * rows-per-lane tables from the real embedding rows
(build/model/model.bin) and the reference final-norm hidden vectors, plus
synthetic tie / overflow / zero-hidden cases. Every case runs once through the
plain BF16 path (logit capture) and once two-pass; both must give the exact BF16
argmax, lowest row on ties, computed here with exact integer sums.
"""
import argparse
import json
from pathlib import Path
import re
import subprocess

import numpy as np

from tools.fetch_model import sha256
from tools.lm_head_full_audit import exact_rows
from tools.model_spec import ROOT
from tools.numerical import bf16_float
from tools.pack_model import int8_head


def beats(raw):
    """uint8 bytes -> $fread order (each 16-byte little-endian beat stored big-endian)."""
    return raw.reshape(-1, 16)[:, ::-1].reshape(-1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ports', type=int, default=16)
    parser.add_argument('--rows-per-lane', type=int, default=80)
    parser.add_argument('--cand', type=int, default=64)
    parser.add_argument('--hidden-bits', type=int, default=24, choices=range(16, 25))
    parser.add_argument('--mac-width', type=int, default=16, choices=(8, 16))
    args = parser.parse_args()
    lanes, per = args.ports, args.rows_per_lane
    total = lanes * per
    out = ROOT / (f'build/lm_head_two_pass_sim-p{lanes}-c{args.cand}'
                  + (f'-h{args.hidden_bits}' if args.hidden_bits != 24 else '')
                  + (f'-m{args.mac_width}' if args.mac_width != 16 else ''))
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)

    manifest = json.loads((ROOT / 'build/model/manifest.json').read_text())
    t = next(x for x in manifest['tensors'] if x['name'] == 'model.embed_tokens.weight')
    table = np.memmap(ROOT / 'build/model/model.bin', dtype='<u2', mode='r', offset=t['offset'], shape=tuple(t['shape']))
    ref = ROOT / 'build/reference/full_model'
    with np.load(ref / 'model_vectors.npz') as z:
        hidden = np.array(z['final_norm.streamed'][0], dtype=np.uint16)
    reference_tokens = json.loads((ref / 'results.json').read_text())['streamed_next_token_ids']
    rng = np.random.default_rng(20261216)

    def approx(h):
        hf = bf16_float(h).astype(np.float64)
        best = np.empty(table.shape[0])
        for lo in range(0, table.shape[0], 8192):
            best[lo:lo+8192] = bf16_float(np.array(table[lo:lo+8192])).astype(np.float64) @ hf
        return best

    cases, files = [], {}

    def write_case(name, h, rows):
        w = np.array(table[rows], dtype=np.uint16) if rows.dtype != np.uint16 else rows
        assert w.shape == (total, 2560)
        e = (w >> 7) & 255
        assert not np.any(((w & 0x7fff) != 0) & ((e < 97) | (e > 130))), 'row the BF16 engine rejects'
        assert not np.any(((h >> 7) & 255) == 255)
        q = int8_head(w)
        raw = np.concatenate([h.astype('<u2').view(np.uint8), w.astype('<u2').reshape(-1).view(np.uint8), q.reshape(-1)])
        path = out / f'{name}.bin'
        beats(raw).tofile(path)
        logits, _ = exact_rows(h, w)
        files[name] = (path, logits)
        return path, logits

    def add(name, path_name, first, n):
        logits = files[path_name][1]
        part = bf16_float(logits[first:first+n])
        win = int(np.argmax(part))
        cases.append((name, files[path_name][0].name if name == path_name else '-', first, n,
                      first + win, int(logits[first + win])))

    for p, h in enumerate(hidden):
        a = approx(h)
        order = np.argsort(-a)
        assert order[0] == reference_tokens[p]
        top = order[:400]
        others = rng.choice(np.setdiff1d(np.arange(table.shape[0]), top), total - 400, replace=False)
        rows = rng.permutation(np.concatenate([top, others]))
        write_case(f'real_p{p}_top400', h, rows); add(f'real_p{p}_top400', f'real_p{p}_top400', 0, total)
        others = rng.choice(np.setdiff1d(np.arange(table.shape[0]), order[:1]), total - 1, replace=False)
        rows = rng.permutation(np.concatenate([order[:1], others]))
        name = f'real_p{p}_random'
        write_case(name, h, rows); add(name, name, 0, total)
        if p == 3:   # partial and odd commands against this table (no reload)
            for first, n in [(5, 60), (40, 1200), (85, 70), (0, per), (total - 1, 1), (per, per * 2), (per * 7 + 3, 9)]:
                cases.append((f'{name}_cmd{first}_{n}', '-', first, n, first + int(np.argmax(bf16_float(files[name][1][first:first+n]))),
                              int(files[name][1][first + int(np.argmax(bf16_float(files[name][1][first:first+n])))])))
        if p == 2:   # exact ties across and within lanes: the lowest row must win
            tie = rows.copy()
            w0 = order[0]
            for r in [3 * per + 7, 3 * per + 50, 9 * per + 2, 12 * per]:
                tie[r] = w0
            tie[np.where(rows == w0)[0]] = others[0]
            tie[12 * per] = w0
            write_case('real_p2_ties', h, tie); add('real_p2_ties', 'real_p2_ties', 0, total)
        if p == 0:   # every lane-0 row the winner: lane 0 overflows CAND and must fall back
            over = rows.copy(); over[:per] = order[0]
            write_case('overflow_lane0', h, over); add('overflow_lane0', 'overflow_lane0', 0, total)
            zero = np.zeros(2560, dtype=np.uint16)
            write_case('zero_hidden', zero, rows); add('zero_hidden', 'zero_hidden', 0, total)
        if p == 1:   # negated hidden: mostly negative logits
            neg = h ^ np.uint16(0x8000)
            write_case('negated_p1', neg, rows); add('negated_p1', 'negated_p1', 0, total)

    with (out / 'cases.txt').open('w') as f:
        f.write(f'{len(cases)}\n')
        for name, path, first, n, token, logit in cases:
            f.write(f'{name} {path} {first} {n} {token:08x} {logit:04x}\n')
    rtl = ['rtl/bitnet_board_pkg.sv', 'rtl/bitnet_model_pkg.sv', 'rtl/bitnet_layer_pkg.sv', 'rtl/bitnet_float_pkg.sv',
           'rtl/bitnet_fp32_pkg.sv', 'rtl/axi_read_stream.sv', 'rtl/axi_write_stream.sv', 'rtl/lm_head_round.sv',
           'rtl/lm_head_stream_dot.sv', 'rtl/lm_head_engine.sv', 'rtl/lm_head_dma.sv', 'rtl/lm_head_int8_pass.sv',
           'rtl/lm_head_two_pass_lane.sv', 'rtl/lm_head_partition_controller.sv', 'rtl/lm_head_parallel_dma.sv',
           'tests/axi_multiport_test_memory.sv', 'tests/lm_head_two_pass_tb.sv']
    sources = rtl + ['tools/sim_lm_head_two_pass.py', 'tools/pack_model.py']
    hashes = {p: sha256(ROOT / p) for p in sources}
    log = []
    for command in [['xvlog', '--sv', '-d', 'BITNET_CHANNEL_IMAGES', *[str(ROOT / p) for p in rtl]],
                    ['xelab', 'lm_head_two_pass_tb', '-s', 'two_pass_sim', '--timescale', '1ns/1ps',
                     '-generic_top', f'PORTS={lanes}', '-generic_top', f'CHANNEL_ROWS={per}',
                     '-generic_top', f'CAND={args.cand}', '-generic_top', f'HB={args.hidden_bits}',
                     '-generic_top', f'MACW={args.mac_width}'],
                    ['xsim', 'two_pass_sim', '-runall']]:
        p = subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/' + command[0], *command[1:]], cwd=out,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(p.stdout, end='', flush=True)
        log.append(p.stdout)
        if p.returncode or 'Fatal:' in p.stdout or 'FATAL' in p.stdout:
            raise SystemExit('Two-pass head simulation failed')
    match = re.search(r'PASS: (\d+) two-pass LM-head cases', log[-1])
    if not match or int(match[1]) != len(cases) or any(sha256(ROOT / p) != h for p, h in hashes.items()):
        raise SystemExit('Incomplete simulation or source drift')
    rows = [dict(re.findall(r'(\w+)=(\S+)', line)) | dict(name=line.split()[1])
            for line in log[-1].splitlines() if line.startswith('CASE:')]
    result = dict(passed=True, cases=len(cases), lanes=lanes, rows_per_lane=per, cand=args.cand,
                  per_case=rows, sources=hashes,
                  scope='Real embedding rows and reference hidden vectors in a reduced vocabulary; '
                        'both the BF16 capture path and the two-pass path must return the exact argmax.')
    (out / 'results.json').write_text(json.dumps(result, indent=2) + '\n')


if __name__ == '__main__':
    main()
