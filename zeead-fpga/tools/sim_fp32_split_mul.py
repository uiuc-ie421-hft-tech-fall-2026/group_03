#!/usr/bin/env python3
"""Bounded complete-partial and independent rounded split-multiply checks."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import numpy as np
from tools.sim_fp32 import SPECIAL

ROOT=Path(__file__).resolve().parents[1]


def main():
    output=ROOT/'build/fp32_split_mul_sim'; output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    rng=np.random.default_rng(61724)
    pairs=[(np.repeat(SPECIAL,len(SPECIAL)),np.tile(SPECIAL,len(SPECIAL)))]
    for count,low,high in [(512,0,0xffffffff),(128,1,0x1000000),(64,0x7e000000,0x7f800000)]:
        pairs.append((rng.integers(low,high,count,dtype=np.uint32),rng.integers(low,high,count,dtype=np.uint32)))
    # Both sides of the 17-bit split and the largest significand exercise carries.
    edges=np.array([0x3f800000,0x3f81ffff,0x3f820000,0x3fffffff,0x007fffff],dtype=np.uint32)
    pairs.append((np.repeat(edges,len(edges)),np.tile(edges,len(edges))))
    left=np.concatenate([p[0] for p in pairs]); right=np.concatenate([p[1] for p in pairs])
    with np.errstate(all='ignore'): expected=np.multiply(left.view(np.float32),right.view(np.float32)).view(np.uint32)
    expected=np.where((expected&0x7fffffff)>0x7f800000,0x7fc00000,expected)
    (output/'vectors.hex').write_text(''.join(f'{int(a)|(int(b)<<32)|(int(w)<<64):024x}\n' for a,b,w in zip(left,right,expected)))
    sources=['rtl/bitnet_fp32_pkg.sv','tests/fp32_split_mul_tb.sv']
    digest=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    hashes={p:digest(ROOT/p) for p in sources+['tools/sim_fp32_split_mul.py','tools/sim_fp32.py']}
    vivado_bin=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')); log=''
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources]],
                    ['xelab','fp32_split_mul_tb','-s','fp32_split_mul_sim'],
                    ['xsim','fp32_split_mul_sim','-runall','-testplusarg',f'CASES={len(left)}']]:
        result=subprocess.run([str(vivado_bin/command[0]),*command[1:]],cwd=output,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True); log+=result.stdout; (output/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout: raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise SystemExit('Simulation incomplete')
    if any(digest(ROOT/p)!=h for p,h in hashes.items()): raise SystemExit('Sources changed during simulation')
    record=dict(passed=True,cases=len(left),sources=hashes,vectors_sha256=digest(output/'vectors.hex'),
                log_sha256=digest(output/'simulation.log'),numpy=np.__version__,
                scope='Complete packed fp32_partial_t equality to original fp32_mul_partial across edges/random NaN/inf/zero/subnormal/finite inputs and split-boundary carry cases; registered terms, input poisoning and NumPy rounded output equality. Arithmetic unit operands, no sequence tokens.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
