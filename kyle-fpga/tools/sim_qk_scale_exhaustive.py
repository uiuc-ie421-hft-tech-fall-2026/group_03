"""Exhaustively compare the pipelined QK scale against the FP32 contract."""
import hashlib
import json
from pathlib import Path
import subprocess

from tools.model_spec import ROOT


SOURCES = ['rtl/bitnet_float_pkg.sv', 'rtl/bitnet_fp32_pkg.sv',
           'rtl/attention_qk_engine.sv', 'tests/qk_scale_exhaustive_tb.sv']
PASS = 'PASS: all 65536 BF16 scale partials and FP32 rounded scores exact'


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    out = ROOT / 'build/qk_scale_exhaustive_sim'
    out.mkdir(parents=True, exist_ok=True)
    tracked = SOURCES + ['tools/sim_qk_scale_exhaustive.py']
    hashes = {name: sha256(ROOT / name) for name in tracked}
    vivado = Path('/tools/Xilinx/2025.2/Vivado/bin')
    logs = []
    for args in (
        ['xvlog', '--sv', *(str(ROOT / p) for p in SOURCES)],
        ['xelab', 'qk_scale_exhaustive_tb', '--timescale', '1ns/1ps', '-mt', 'off', '-s', 'qk_scale_sim'],
        ['xsim', 'qk_scale_sim', '-runall'],
    ):
        result = subprocess.run([str(vivado / args[0]), *args[1:]], cwd=out,
                                capture_output=True, text=True)
        log = result.stdout + result.stderr
        logs.append(log)
        if result.returncode or 'Fatal:' in log or 'FATAL' in log:
            (out / 'run.log').write_text(''.join(logs))
            raise RuntimeError(f'{args[0]} failed: {log[-3000:]}')
    full_log = ''.join(logs)
    (out / 'run.log').write_text(full_log)
    if PASS not in full_log or hashes != {name: sha256(ROOT / name) for name in tracked}:
        raise RuntimeError('Incomplete scale check or source drift')
    (out / 'results.json').write_text(json.dumps(dict(passed=True, bf16_values=65536,
        sources=hashes, run_log_sha256=sha256(out / 'run.log')), indent=2) + '\n')
    print(PASS)


if __name__ == '__main__':
    main()
