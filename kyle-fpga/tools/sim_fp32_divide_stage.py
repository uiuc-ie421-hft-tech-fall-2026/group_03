#!/usr/bin/env python3
"""Bounded exact divider regression with baseline/candidate latency checks."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import numpy as np
from tools.sim_fp32 import SPECIAL

ROOT=Path(__file__).resolve().parents[1]


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline-ref',default='f6e401c')
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get(
        'VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    output=ROOT/'build/divide_stage_sim'; output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    original=subprocess.check_output(['git','show',f'{args.baseline_ref}:rtl/fp32_divide.sv'],cwd=ROOT)
    baseline=output/'fp32_divide_baseline.sv'
    baseline.write_bytes(original.replace(b'module fp32_divide (',b'module fp32_divide_baseline ('))
    rng=np.random.default_rng(61007)
    pairs=[(np.repeat(SPECIAL,len(SPECIAL)),np.tile(SPECIAL,len(SPECIAL)))]
    for count,low,high in [(512,0,0xffffffff),(128,1,0x1000000),(64,0x7e000000,0x7f800000)]:
        pairs.append((rng.integers(low,high,count,dtype=np.uint32),
                      rng.integers(low,high,count,dtype=np.uint32)))
    left=np.concatenate([p[0] for p in pairs]); right=np.concatenate([p[1] for p in pairs])
    with np.errstate(all='ignore'):
        expected=np.divide(left.view(np.float32),right.view(np.float32)).view(np.uint32)
    expected=np.where((expected&0x7fffffff)>0x7f800000,0x7fc00000,expected)
    (output/'divide_vectors.hex').write_text(''.join(
        f'{int(a)|(int(b)<<32)|(int(w)<<64):024x}\n' for a,b,w in zip(left,right,expected)))
    sources=['rtl/bitnet_fp32_pkg.sv','rtl/fp32_divide.sv','tests/fp32_divide_stage_tb.sv']
    digest=lambda path:hashlib.sha256(path.read_bytes()).hexdigest()
    hashes={p:digest(ROOT/p) for p in sources+['tools/sim_fp32_divide_stage.py','tools/sim_fp32.py']}
    log=''
    for command in [
        ['xvlog','--sv',str(ROOT/sources[0]),str(baseline),str(ROOT/sources[1]),str(ROOT/sources[2])],
        ['xelab','fp32_divide_stage_tb','-s','divide_stage_sim'],
        ['xsim','divide_stage_sim','-runall','-testplusarg',f'CASES={len(left)}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True); log+=result.stdout
        (output/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')
    if any(digest(ROOT/p)!=h for p,h in hashes.items()): raise SystemExit('Sources changed during simulation')
    record=dict(passed=True,cases=len(left)+1,baseline_ref=args.baseline_ref,
                baseline_source_sha256=hashlib.sha256(original).hexdigest(),
                baseline_finite_latency=30,candidate_finite_latency=32,special_latency=0,
                sources=hashes,vectors_sha256=digest(output/'divide_vectors.hex'),
                log_sha256=digest(output/'simulation.log'),
                scope='NumPy binary32 edge/random division; baseline equivalence, input capture, latency, reset and output-valid pulse. No full-system timing or board validation.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
