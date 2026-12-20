"""Run the captured CPU weighted-V expectation through the current RTL."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--case',type=Path,default=ROOT/'docs/results/context-kv-2026-09-12/weighted-v-case.npz')
    parser.add_argument('--output',type=Path,default=ROOT/'build/weighted_v_repro')
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args();args.output.mkdir(parents=True,exist_ok=True)
    with np.load(args.case) as data:
        p,v,y=data['probabilities'][:,0],data['v'],data['cpu'][:,0]
    if p.shape!=(20,16) or v.shape!=(5,16,128) or y.shape!=(20,128):
        raise ValueError('Expected the audited layer-7 position-15 case')
    def beats(values):
        return ''.join(f'{sum(int(x)<<(16*j) for j,x in enumerate(row)):032x}\n' for row in values.reshape(-1,8))
    (args.output/'commands.hex').write_text('00010\n'*20)
    (args.output/'p.hex').write_text(''.join(f'{int(x):04x}\n' for x in p.reshape(-1)))
    (args.output/'v.hex').write_text(beats(np.repeat(v,4,axis=0)))
    (args.output/'outputs.hex').write_text(beats(y))
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/attention_weighted_v.sv','tests/weighted_v_tb.sv','tools/sim_weighted_v_repro.py']
    hashes={name:sha256(ROOT/name) for name in sources};logs=[];passed=False
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources[:4]]],
                    ['xelab','weighted_v_tb','-s','weighted_v_repro'],
                    ['xsim','weighted_v_repro','-runall','-testplusarg','CASES=20','-testplusarg','TOKENS=320']]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=args.output,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        logs.append(result.stdout);print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:break
        if command[0]=='xsim':passed='PASS:' in result.stdout
    (args.output/'run.log').write_text('\n'.join(logs))
    if hashes!={name:sha256(ROOT/name) for name in sources}:raise ValueError('Simulation sources changed')
    receipt=dict(passed=passed,sources=hashes,case_sha256=sha256(args.case),log_sha256=sha256(args.output/'run.log'),
                 scope='Unmodified CPU expectations for 20 captured attention heads; failure is a numerical regression witness')
    (args.output/'results.json').write_text(json.dumps(receipt,indent=2)+'\n')
    if not passed:raise SystemExit('Weighted-V differs from captured CPU expectation')


if __name__=='__main__':main()
