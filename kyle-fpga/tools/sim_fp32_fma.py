"""Compare the fused RTL operator with independent native fmaf, including cancellation."""
import argparse
import ctypes
import ctypes.util
import json
from pathlib import Path
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools import sleef_exp_contract as candidate


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path,default=ROOT/'build/fp32_fma_sim')
    parser.add_argument('--vivado-bin',type=Path,default=Path('/tools/Xilinx/2025.2/Vivado/bin'))
    args=parser.parse_args()
    native=ctypes.CDLL(ctypes.util.find_library('m')).fmaf
    native.argtypes=[ctypes.c_float]*3; native.restype=ctypes.c_float
    rng=np.random.default_rng(20260912)
    cases=rng.integers(0,1 << 32,size=(20000,3),dtype=np.uint32).tolist()
    special=[0,0x80000000,1,0x80000001,0x007fffff,0x00800000,0x3f800000,
             0xbf800000,0x7f7fffff,0xff7fffff,0x7f800000,0xff800000,0x7fc00000]
    cases.extend((a,b,c) for a in special for b in special for c in special)
    for a,b,_ in cases[:10000]:
        if (a & 0x7f800000)==0x7f800000 or (b & 0x7f800000)==0x7f800000:
            continue
        rounded=candidate.mul(a,b)
        if (rounded & 0x7f800000)!=0x7f800000:
            cases.append((a,b,rounded ^ 0x80000000))
    original=candidate.fma
    def capture(a,b,c):
        cases.append((a,b,c))
        return original(a,b,c)
    candidate.fma=capture
    try:
        for x in rng.uniform(-104,0,2000):
            candidate.approximate(candidate.bits(x))
    finally:
        candidate.fma=original
    args.output.mkdir(parents=True,exist_ok=True)
    with (args.output/'vectors.hex').open('w') as out:
        for a,b,c in cases:
            expected=candidate.bits(native(candidate.value(a),candidate.value(b),candidate.value(c)))
            if (expected & 0x7fffffff)>0x7f800000:
                expected=0x7fc00000
            out.write(f'{a:08x}{b:08x}{c:08x}{expected:08x}\n')
    names=['rtl/bitnet_fp32_pkg.sv','rtl/fp32_fma.sv','tests/fp32_fma_tb.sv',
           'tools/sim_fp32_fma.py','tools/sleef_exp_contract.py']
    sources={p:sha256(ROOT/p) for p in names}
    logs=[]; passed=False
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in names if p.endswith('.sv')]],
        ['xelab','fp32_fma_tb','-s','fp32_fma_sim'],
        ['xsim','fp32_fma_sim','-runall','-testplusarg',f'CASES={len(cases)}'],
    ]:
        run=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=args.output,
                           text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
        logs.append(run.stdout); print(run.stdout,end='',flush=True)
        passed=not run.returncode and 'Fatal:' not in run.stdout and 'FATAL' not in run.stdout
        if command[0]=='xsim': passed=passed and 'PASS:' in run.stdout
        if not passed: break
    if sources!={p:sha256(ROOT/p) for p in names}:
        raise ValueError('Sources changed during simulation')
    (args.output/'run.log').write_text(''.join(logs))
    result=dict(passed=passed,cases=len(cases),sources=sources,
                vectors_sha256=sha256(args.output/'vectors.hex'),log_sha256=sha256(args.output/'run.log'),
                scope='Standalone fused operator vs native fmaf; not integrated exponential')
    (args.output/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    if not passed: raise SystemExit('Fused operator regression failed')


if __name__=='__main__':
    main()
