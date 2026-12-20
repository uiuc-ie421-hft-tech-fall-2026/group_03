"""Regress captured independent CPU QK failures through the streaming RTL wrapper."""
import argparse
import json
from pathlib import Path
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT

FIXTURES = ROOT/'docs/results/attention-trace-2026-09-12'
SOURCES = ['rtl/bitnet_float_pkg.sv', 'rtl/bitnet_fp32_pkg.sv',
           'rtl/bf16_attention_score.sv', 'rtl/attention_qk_engine.sv',
           'tests/attention_qk_tb.sv', 'tools/sim_qk_repro.py']


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT/'build/qk_repro')
    parser.add_argument('--vivado-bin', type=Path, default=Path('/tools/Xilinx/2025.2/Vivado/bin'))
    args = parser.parse_args()
    report = json.loads((FIXTURES/'results.json').read_text())
    commands, queries, keys, scores, records = [], [], [], [], []
    def pack(data):
        return [sum(int(v) << (16*j) for j,v in enumerate(row)) for row in data.reshape(-1,8)]
    for failure in report['failures']:
        path = FIXTURES/'failures'/Path(failure['file']).name
        if sha256(path) != failure['sha256']:
            raise ValueError('Captured CPU fixture changed')
        with np.load(path) as data:
            for head in range(20):
                expected = data['cpu_logits'][head,0]
                if np.array_equal(expected, data['contract_logits'][head,0]):
                    continue
                length = len(expected)
                commands.append(length | ((length-1) << 13))
                queries.extend(pack(data['q'][head,0]))
                keys.extend(pack(data['k'][head//4]))
                scores.extend(expected)
                records.append(dict(layer=failure['layer'], position=failure['position'], head=head,
                                    fixture_sha256=failure['sha256']))
    if not commands or len(commands)>64 or len(scores)>16384:
        raise ValueError('Fixture count exceeds testbench capacity or is empty')
    args.output.mkdir(parents=True, exist_ok=True)
    for name, values, width in [('commands',commands,9),('q',queries,32),('k',keys,32),('scores',scores,4)]:
        (args.output/f'{name}.hex').write_text(''.join(f'{int(v):0{width}x}\n' for v in values))
    sources = {p:sha256(ROOT/p) for p in SOURCES}
    logs = []; passed = False
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in SOURCES if p.endswith('.sv')]],
        ['xelab','attention_qk_tb','-s','qk_repro'],
        ['xsim','qk_repro','-runall','-testplusarg',f'CASES={len(commands)}',
         '-testplusarg',f'TOKENS={len(scores)}'],
    ]:
        run = subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=args.output,
                             text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        logs.append(run.stdout); print(run.stdout,end='',flush=True)
        passed = not run.returncode and 'Fatal:' not in run.stdout and 'FATAL' not in run.stdout
        if command[0]=='xsim':
            passed = passed and 'PASS:' in run.stdout
        if not passed:
            break
    if sources != {p:sha256(ROOT/p) for p in SOURCES}:
        raise ValueError('Sources changed during simulation')
    (args.output/'run.log').write_text(''.join(logs))
    result = dict(passed=passed,heads=len(commands),scores=len(scores),records=records,sources=sources,
                  fixture_report_sha256=sha256(FIXTURES/'results.json'),
                  log_sha256=sha256(args.output/'run.log'))
    (args.output/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    if not passed:
        raise SystemExit('Captured CPU QK regression failed')


if __name__=='__main__':
    main()
