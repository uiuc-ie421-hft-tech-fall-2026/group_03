"""Verify mixed single/group commands against accepted grouped arithmetic fixtures."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixture-root', type=Path, required=True)
    args = parser.parse_args()
    common = ['bitnet_float_pkg', 'bitnet_board_pkg', 'bitnet_fp32_pkg', 'fp32_fma',
              'fp32_exp_negative', 'fp32_divide', 'softmax_row_engine',
              'attention_qk_engine', 'attention_group_qk', 'attention_weighted_v',
              'attention_group_v', 'attention_group_head']
    for heads in (2, 4):
        source = args.fixture_root / f'build/grouped-attention-{heads}'
        receipt = json.loads((source / 'results.json').read_text())
        if not receipt['passed'] or receipt['heads'] != heads:
            raise ValueError('Unaccepted arithmetic fixture')
        for path, digest in receipt['sources'].items():
            if sha256(args.fixture_root / path) != digest:
                raise ValueError(f'Original fixture source drift: {path}')
            if path.startswith('tools/') and sha256(ROOT / path) != digest:
                raise ValueError(f'Numerical oracle drift: {path}')
        if sha256(source / 'vectors.txt') != receipt['fixture_sha256']:
            raise ValueError('Fixture hash mismatch')
        lines = iter((source / 'vectors.txt').read_text().splitlines())
        count = int(next(lines))
        cases = []
        for _ in range(count):
            n, pos, flags, errors = map(int, next(lines).split())
            q = [next(lines) for _ in range(heads * 16)]
            k = [next(lines) for _ in range(n * 16)]
            v = [next(lines) for _ in range(n * 16)]
            p = [next(lines) for _ in range(n * heads)]
            y = [next(lines) for _ in range(heads * 16)]
            cases.append((n, pos, flags, errors, q, k, v, p, y))
            for selected in (0, heads - 1):
                sq = q[selected * 16:(selected + 1) * 16]
                sp = p[selected::heads]
                sy = y[selected * 16:(selected + 1) * 16]
                # Group errors are aggregated. An inactive query's NaN must not
                # poison a single-head command; preserve input nonfinite checks.
                bad = any(((int(beat, 16) >> shift) & 0x7f80) == 0x7f80
                          for beat in sq + k + v + sy for shift in range(0, 128, 16))
                bad |= any((int(value, 16) & 0x7f80) == 0x7f80 for value in sp)
                single_errors = (2 if flags else 0) | (4 if bad else 0)
                cases.append((n, pos, flags | 8, single_errors, sq, k, v, sp, sy))
        if next(lines, None) is not None:
            raise ValueError('Trailing fixture data')
        text = str(len(cases)) + '\n'
        text += ''.join(f'{n} {pos} {flags} {errors}\n' + '\n'.join(q+k+v+p+y) + '\n'
                        for n, pos, flags, errors, q, k, v, p, y in cases)
        for dma in (False, True):
            name = 'dma' if dma else 'head'
            out = ROOT / f'build/grouped-modes-{heads}-{name}'
            out.mkdir(parents=True, exist_ok=True)
            (out / 'results.json').unlink(missing_ok=True)
            (out / 'vectors.txt').write_text(text)
            sources = ['rtl/' + name + '.sv' for name in common]
            if dma:
                sources += ['rtl/axi_read_stream.sv', 'rtl/axi_write_stream.sv',
                            'rtl/attention_group_dma.sv', 'tests/axi_test_memory.sv']
            top = f'attention_group_{name}_tb'
            sources += [f'tests/{top}.sv']
            hashes = {p: sha256(ROOT / p) for p in sources + ['tools/sim_grouped_modes.py']}
            logs = []
            for command in [['xvlog', '--sv', *[str(ROOT/p) for p in sources]],
                            ['xelab', top, '-generic_top', f'HEADS={heads}', '-s', 'modes_sim'],
                            ['xsim', 'modes_sim', '-runall']]:
                run = subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/' + command[0], *command[1:]],
                                     cwd=out, capture_output=True, text=True)
                log = run.stdout + run.stderr
                logs.append(log); print(log, end='', flush=True)
                (out / 'run.log').write_text(''.join(logs))
                if run.returncode or 'Fatal:' in log or 'FATAL' in log:
                    raise RuntimeError(f'{command[0]} failed')
                expected = (f'PASS: {len(cases)+32} grouped attention DMA commands at {heads} heads' if dma
                            else f'PASS: {len(cases)} grouped attention commands at {heads} heads')
                if command[0] == 'xsim' and expected not in log:
                    raise RuntimeError('Mixed-mode simulation incomplete')
            if any(sha256(ROOT / p) != h for p, h in hashes.items()):
                raise ValueError('Source drift')
            record = dict(passed=True, physical_heads=heads, fixture_commands=len(cases),
                          single_commands=2*count, grouped_commands=count,
                          extra_dma_commands=32 if dma else 0, sources=hashes,
                          original_fixture_sha256=receipt['fixture_sha256'],
                          mixed_fixture_sha256=sha256(out/'vectors.txt'),
                          scope='Mixed single/group exact arithmetic and framing' +
                                (' through stalled AXI with traffic/bounds/fault checks' if dma else '') +
                                '; no public control, routing or physical acceptance')
            (out/'results.json').write_text(json.dumps(record, indent=2)+'\n')


if __name__ == '__main__':
    main()
