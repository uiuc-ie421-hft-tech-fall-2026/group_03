#!/usr/bin/env python3
"""Bounded original/candidate fused and exponential arithmetic comparison."""
import ctypes
import ctypes.util
import hashlib
import json
import os
from pathlib import Path
import subprocess
import numpy as np
from tools import sleef_exp_contract as contract
from tools.exp_approximation import approximate

ROOT=Path(__file__).resolve().parents[1]
BASE='3c07e90'


def main():
    output=ROOT/'build/fp32_fma_stage_sim'; output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    native=ctypes.CDLL(ctypes.util.find_library('m')).fmaf
    native.argtypes=[ctypes.c_float]*3; native.restype=ctypes.c_float
    rng=np.random.default_rng(6172514)
    special=[0,0x80000000,1,0x80000001,0x007fffff,0x00800000,0x3f800000,
             0xbf800000,0x7f7fffff,0xff7fffff,0x7f800000,0xff800000,0x7fc00000]
    cases=[(a,b,c) for a in special for b in special for c in special]
    random=rng.integers(0,1<<32,size=(512,3),dtype=np.uint32).tolist()
    cases.extend(random)
    for a,b,_ in random[:128]:
        rounded=contract.mul(a,b)
        if (rounded&0x7f800000)!=0x7f800000: cases.append((a,b,rounded^0x80000000))
    exp_inputs=list(rng.uniform(-103.999,0,128).astype(np.float32).view(np.uint32))
    exp_inputs.extend((rng.integers(0,0x80000000,64,dtype=np.uint32)|np.uint32(0x80000000)).tolist())
    for x in (-104.,-103.999,-100.,-87.,-1.,-0.6931471805599453,-0.001):
        word=contract.bits(x); exp_inputs.extend([word-1,word,word+1])
    exp_inputs.extend([0,0x80000000,1,0x80000001,0x3f800000,0x7f800000,0xff800000,0x7fc00000,0xffc00000])
    original=contract.fma
    def capture(a,b,c):
        cases.append((a,b,c)); return original(a,b,c)
    contract.fma=capture
    try:
        for x in exp_inputs[:16]: contract.approximate(int(x))
    finally: contract.fma=original
    with (output/'fma-vectors.hex').open('w') as handle:
        for a,b,c in cases:
            expected=contract.bits(native(contract.value(a),contract.value(b),contract.value(c)))
            if (expected&0x7fffffff)>0x7f800000: expected=0x7fc00000
            handle.write(f'{a:08x}{b:08x}{c:08x}{expected:08x}\n')
    (output/'exp-vectors.hex').write_text(''.join(f'{int(x)|(int(y)<<32)|(int(error)<<64):017x}\n' for x in exp_inputs for y,error in [approximate(int(x))]))
    baseline_hashes={}
    for name in ['fp32_fma','fp32_exp_negative']:
        original=subprocess.check_output(['git','show',f'{BASE}:rtl/{name}.sv'],cwd=ROOT)
        baseline_hashes[name]=hashlib.sha256(original).hexdigest()
        baseline=original.replace(f'module {name} ('.encode(),f'module {name}_baseline ('.encode())
        if name=='fp32_exp_negative': baseline=baseline.replace(b'fp32_fma fused (',b'fp32_fma_baseline fused (')
        (output/f'{name}_baseline.sv').write_bytes(baseline)
    sources=['rtl/bitnet_fp32_pkg.sv','rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv','tests/fp32_fma_stage_tb.sv']
    digest=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    hashes={p:digest(ROOT/p) for p in sources+['tools/sim_fp32_fma_stage.py','tools/sleef_exp_contract.py','tools/exp_approximation.py']}
    vivado=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')); log=''
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources],str(output/'fp32_fma_baseline.sv'),str(output/'fp32_exp_negative_baseline.sv')],
                    ['xelab','fp32_fma_stage_tb','-s','fp32_fma_stage_sim'],
                    ['xsim','fp32_fma_stage_sim','-runall','-testplusarg',f'FMAS={len(cases)}','-testplusarg',f'EXPS={len(exp_inputs)}']]:
        run=subprocess.run([str(vivado/command[0]),*command[1:]],cwd=output,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(run.stdout,end='',flush=True);log+=run.stdout;(output/'simulation.log').write_text(log)
        if run.returncode or 'Fatal:' in run.stdout or 'FATAL' in run.stdout: raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in run.stdout: raise SystemExit('Simulation incomplete')
    if any(digest(ROOT/p)!=h for p,h in hashes.items()): raise SystemExit('Sources changed during simulation')
    record=dict(passed=True,base_commit=BASE,fma_cases=len(cases),exp_cases=len(exp_inputs),sources=hashes,
                baseline_source_sha256=baseline_hashes,latency=[json.loads(x) for x in (output/'latency.jsonl').read_text().splitlines()],
                artifact_sha256={name:digest(output/name) for name in ['fma-vectors.hex','exp-vectors.hex','latency.jsonl','simulation.log']},
                scope='Standalone bounded fused arithmetic and exponential comparison to actual original RTL plus native fmaf/SLEEF host contract. Special/subnormal/cancellation/random inputs, poisoned live operands after handshake, output stalls and active reset. Arithmetic records are not sequence tokens.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
