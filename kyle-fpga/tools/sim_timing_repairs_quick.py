"""Focused RTL checks for the LM-head setup pipeline and shared weighted-V add."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys

import numpy as np

from tools.numerical import bf16_bits
from tools.weighted_v_contract import weighted_sum


ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / 'docs/results/timing-repair-2026-09-25'
VIVADO = Path('/tools/Xilinx/2025.2/Vivado/bin')


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(label, directory, commands, expected):
    directory.mkdir(parents=True, exist_ok=True)
    log = ''
    for command in commands:
        result = subprocess.run(command, cwd=directory, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        log += result.stdout
        (RESULTS / f'{label}.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            print(result.stdout)
            raise SystemExit(f'{label} failed')
    if expected not in log:
        raise SystemExit(f'{label} did not complete: expected {expected}')
    print(expected)


def beats(bits):
    return ''.join(f'{sum(int(x) << (16*j) for j, x in enumerate(beat)):032x}\n'
                   for beat in bits.reshape(-1, 8))


def weighted_fixtures(out):
    rng = np.random.default_rng(512513)
    cases = []
    for n in (1, 3, 511, 512, 513):
        p = bf16_bits(np.full(n, 1/n, dtype=np.float32))
        v = bf16_bits(rng.normal(size=(n, 128)).astype(np.float32))
        cases.append((p, v, 0))
    for flags in (1, 2, 4, 8):
        cases.append((np.full(5, 0x3e00, dtype=np.uint16),
                      np.full((5, 128), 0x3f80, dtype=np.uint16), flags))
    commands, probabilities, values, outputs = [], '', '', ''
    tokens = 0
    for p, v, flags in cases:
        output, nonfinite = weighted_sum(p, v)
        errors = (2 if flags else 0) | (4 if nonfinite else 0)
        commands.append(f'{len(p) | (flags << 13) | (errors << 17):05x}\n')
        probabilities += ''.join(f'{int(x):04x}\n' for x in p)
        values += beats(v)
        outputs += beats(output)
        tokens += len(p)
    fixtures = {'commands.hex': ''.join(commands), 'p.hex': probabilities,
                'v.hex': values, 'outputs.hex': outputs}
    out.mkdir(parents=True, exist_ok=True)
    for name, content in fixtures.items():
        (out / name).write_text(content)
    return len(cases), tokens, list(fixtures)


def main():
    RESULTS.mkdir(parents=True, exist_ok=True)
    python = [sys.executable, '-m', 'tools.sim_lm_head_partition']
    run('partition-2', ROOT, [python], 'PASS: 96 partition controller commands')
    partition_sources = ['rtl/bitnet_board_pkg.sv', 'rtl/bitnet_model_pkg.sv',
                         'rtl/lm_head_partition_controller.sv',
                         'tests/lm_head_partition_multiport_tb.sv']
    for ports in (3, 4):
        label = f'partition-{ports}'
        out = ROOT / f'build/lm_head_partition_{ports}_quick'
        run(label, out, [
            [str(VIVADO / 'xvlog'), '--sv', *(str(ROOT / p) for p in partition_sources)],
            [str(VIVADO / 'xelab'), 'lm_head_partition_multiport_tb', '--timescale',
             '1ns/1ps', '-generic_top', f'PORTS={ports}', '-s', label],
            [str(VIVADO / 'xsim'), label, '-runall'],
        ], f'PASS: PORTS={ports} 45 partition controller commands')
    out = ROOT / 'build/weighted_v_timing_quick'
    cases, tokens, fixtures = weighted_fixtures(out)
    weighted_sources = ['rtl/bitnet_float_pkg.sv', 'rtl/bitnet_fp32_pkg.sv',
                        'rtl/attention_weighted_v.sv', 'tests/weighted_v_tb.sv']
    run('weighted-v', out, [
        [str(VIVADO / 'xvlog'), '--sv', *(str(ROOT / p) for p in weighted_sources)],
        [str(VIVADO / 'xelab'), 'weighted_v_tb', '-s', 'weighted_v_timing_quick'],
        [str(VIVADO / 'xsim'), 'weighted_v_timing_quick', '-runall',
         '-testplusarg', f'CASES={cases}', '-testplusarg', f'TOKENS={tokens}',
         '-testplusarg', 'QUICK'],
    ], f'PASS: {cases} weighted-V commands, {tokens} tokens, {cases*128} outputs')
    sources = sorted(set(partition_sources + weighted_sources + [
        'tests/lm_head_partition_controller_tb.sv', 'tools/sim_lm_head_partition.py',
        'tools/sim_timing_repairs_quick.py', 'tools/numerical.py',
        'tools/weighted_v_contract.py']))
    record = {'passed': True, 'partition_commands': {'2': 96, '3': 45, '4': 45},
              'weighted_v_commands': cases, 'weighted_v_tokens': tokens,
              'weighted_v_outputs': cases * 128,
              'sources_sha256': {p: sha256(ROOT / p) for p in sources},
              'fixtures_sha256': {p: sha256(out / p) for p in fixtures},
              'logs_sha256': {p: sha256(RESULTS / (p + '.log'))
                              for p in ('partition-2', 'partition-3', 'partition-4', 'weighted-v')}}
    (RESULTS / 'results.json').write_text(json.dumps(record, indent=2) + '\n')


if __name__ == '__main__':
    main()
