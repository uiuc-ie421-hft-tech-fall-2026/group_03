"""Compare exponential RTL with archived pinned native SLEEF outputs."""
import argparse
import json
from pathlib import Path
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT

FIXTURE=ROOT/'docs/results/qk-sleef-2026-09-12/sleef_exp_audit'
SOURCES=['rtl/bitnet_fp32_pkg.sv','rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv',
         'tests/fp32_exp_negative_tb.sv','tools/sim_sleef_exp.py']


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path,default=ROOT/'build/sleef_exp_sim')
    parser.add_argument('--vivado-bin',type=Path,default=Path('/tools/Xilinx/2025.2/Vivado/bin'))
    args=parser.parse_args()
    receipt=json.loads((FIXTURE/'results.json').read_text())
    if not receipt['passed'] or sha256(FIXTURE/'vectors.npz')!=receipt['vectors_sha256']:
        raise ValueError('Native fixture provenance changed')
    with np.load(FIXTURE/'vectors.npz') as data:
        vectors=[(int(x),int(y),0) for x,y in zip(data['inputs'],data['expected'])]
    vectors.extend((x,0x7fc00000,1) for x in [1,0x3f800000,0x7f800000,0x7fc00000,0xffc00000])
    args.output.mkdir(parents=True,exist_ok=True)
    (args.output/'vectors.hex').write_text(''.join(f'{error:x}{y:08x}{x:08x}\n' for x,y,error in vectors))
    sources={p:sha256(ROOT/p) for p in SOURCES}
    logs=[]; passed=False
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in SOURCES if p.endswith('.sv')]],
        ['xelab','fp32_exp_negative_tb','-s','sleef_exp_sim'],
        ['xsim','sleef_exp_sim','-runall','-testplusarg',f'CASES={len(vectors)}'],
    ]:
        run=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=args.output,
                           text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        logs.append(run.stdout); print(run.stdout,end='',flush=True)
        passed=not run.returncode and 'Fatal:' not in run.stdout and 'FATAL' not in run.stdout
        if command[0]=='xsim':passed=passed and 'PASS:' in run.stdout
        if not passed:break
    if sources!={p:sha256(ROOT/p) for p in SOURCES}:raise ValueError('Sources changed during simulation')
    (args.output/'run.log').write_text(''.join(logs))
    result=dict(passed=passed,cases=len(vectors),sources=sources,
                native_fixture_sha256=receipt['vectors_sha256'],log_sha256=sha256(args.output/'run.log'))
    (args.output/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    if not passed:raise SystemExit('SLEEF exponential RTL regression failed')


if __name__=='__main__':main()
