"""Run unchanged CPU softmax probabilities from two isolated physical failures."""
import argparse
import json
from pathlib import Path
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT

FIXTURE = ROOT/'docs/results/softmax-normalization-2026-09-12/softmax-case.npz'
SOURCES = ['rtl/bitnet_float_pkg.sv', 'rtl/bitnet_fp32_pkg.sv',
           'rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv',
           'rtl/fp32_divide.sv', 'rtl/softmax_row_engine.sv',
           'tests/softmax_row_tb.sv']


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT/'build/softmax_repro')
    parser.add_argument('--vivado-bin', type=Path, default=Path('/tools/Xilinx/2025.2/Vivado/bin'))
    args = parser.parse_args()
    provenance = json.loads(FIXTURE.with_name('fixture-provenance.json').read_text())
    if sha256(FIXTURE) != provenance['fixture_sha256']:
        raise ValueError('Captured CPU fixture changed')
    commands, inputs, outputs = [], [], []
    with np.load(FIXTURE) as data:
        for layer, length in ((28, 30), (3, 134)):
            logits, expected = data[f'layer{layer}_logits'], data[f'layer{layer}_probabilities']
            if logits.shape != (20, length) or expected.shape != logits.shape:
                raise ValueError('Captured probability geometry changed')
            commands.extend([length]*20)
            inputs.extend(logits.ravel()); outputs.extend(expected.ravel())
    capture_dir=ROOT/'docs/results/qk-sleef-2026-09-12/attention_trace_qk_final'
    capture_report=json.loads((capture_dir/'results.json').read_text())
    captured_sources={}
    for item in capture_report['failures']:
        path=capture_dir/'failures'/Path(item['file']).name
        if sha256(path)!=item['sha256']:
            raise ValueError('Captured SLEEF failure changed')
        captured_sources[str(path.relative_to(ROOT))]=item['sha256']
        with np.load(path) as data:
            logits=data['cpu_logits'][:,0]
            expected=data['cpu_probabilities'][:,0]
            commands.extend([logits.shape[1]]*20)
            inputs.extend(logits.ravel()); outputs.extend(expected.ravel())
    args.output.mkdir(parents=True, exist_ok=True)
    for name, values, width in [('commands', commands, 5), ('inputs', inputs, 4), ('outputs', outputs, 4)]:
        (args.output/f'{name}.hex').write_text(''.join(f'{int(v):0{width}x}\n' for v in values))
    sources = {name: sha256(ROOT/name) for name in SOURCES + ['tools/sim_softmax_repro.py']}
    passed = True
    logs = []
    for command in [
        ['xvlog', '--sv', *[str(ROOT/name) for name in SOURCES]],
        ['xelab', 'softmax_row_tb', '-s', 'softmax_repro'],
        ['xsim', 'softmax_repro', '-runall', '-testplusarg', f'CASES={len(commands)}',
         '-testplusarg', f'ELEMENTS={len(inputs)}'],
    ]:
        process = subprocess.run([str(args.vivado_bin/command[0]), *command[1:]],
                                 cwd=args.output, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        logs.append(process.stdout); print(process.stdout, end='', flush=True)
        passed = not process.returncode and 'Fatal:' not in process.stdout and 'FATAL' not in process.stdout
        if command[0] == 'xsim':
            passed = passed and 'PASS:' in process.stdout
        if not passed:
            break
    if sources != {name: sha256(ROOT/name) for name in sources}:
        raise ValueError('Sources changed during simulation')
    (args.output/'run.log').write_text(''.join(logs))
    result = dict(passed=passed, rows=len(commands), probabilities=len(outputs),
                  fixture_sha256=sha256(FIXTURE), captured_sources=captured_sources, sources=sources,
                  log_sha256=sha256(args.output/'run.log'))
    (args.output/'results.json').write_text(json.dumps(result, indent=2)+'\n')
    if not passed:
        raise SystemExit('Captured CPU softmax regression failed')


if __name__ == '__main__':
    main()
