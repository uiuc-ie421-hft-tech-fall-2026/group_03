#!/usr/bin/env python3
"""Verify the FP32 add/multiply/divide/square-root primitives against NumPy."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import numpy as np

ROOT=Path(__file__).resolve().parents[1]
ADD,MUL,DIV,SQRT=0,1,2,3
# Zero, subnormal and normal boundaries, exponent extremes, mantissa edges,
# signed zeros, infinities and a quiet NaN.
SPECIAL=np.array([0x00000000,0x80000000,0x00000001,0x80000001,0x007fffff,0x00800000,
                  0x00800001,0x3f800000,0x3f800001,0x3fffffff,0x40000000,0x40800000,
                  0x00000002,0x33800000,0x34000000,0x4b000000,0x4b800000,0x7f7fffff,
                  0x7f800000,0xff800000,0x7fc00000,0xffc00000,0xbf800000,0x80000002,
                  0x45200000,0x3e800000,0x00000003,0x7f000000,0x01000000,0x00400000],
                 dtype=np.uint32)


def cases(rng,scale):
    """Structured operand pairs plus randomized coverage for each operation."""
    a=np.repeat(SPECIAL,len(SPECIAL))
    b=np.tile(SPECIAL,len(SPECIAL))
    # Nearby magnitudes exercise cancellation; wide gaps exercise the sticky bit.
    base=rng.integers(0,0xff800000,8*scale,dtype=np.uint32)
    offset=rng.integers(-40,41,8*scale,dtype=np.int64)
    near=(base.astype(np.int64)+(offset<<23)).astype(np.int64)
    near=np.where((near<0)|(near>0xffffffff),base,near).astype(np.uint32)
    pairs=[(a,b),
           (base,near),
           (rng.integers(0,0x7f800000,8*scale,dtype=np.uint32),
            rng.integers(0,0xff800000,8*scale,dtype=np.uint32)),
           # Dense subnormal and overflow neighbourhoods.
           (rng.integers(0,0x01000000,2*scale,dtype=np.uint32),
            rng.integers(0,0x01000000,2*scale,dtype=np.uint32)),
           (rng.integers(0x7e000000,0x7f800000,2*scale,dtype=np.uint32),
            rng.integers(0x7e000000,0x7f800000,2*scale,dtype=np.uint32))]
    left=np.concatenate([p[0] for p in pairs])
    right=np.concatenate([p[1] for p in pairs])
    rows=[]
    for operation in (ADD,MUL,DIV,SQRT):
        rows.append((left,right,np.full(len(left),operation,dtype=np.uint8)))
    left=np.concatenate([r[0] for r in rows])
    right=np.concatenate([r[1] for r in rows])
    operations=np.concatenate([r[2] for r in rows])
    return left,right,operations


def expected_values(left,right,operations):
    a=left.view(np.float32); b=right.view(np.float32)
    result=np.empty(len(left),dtype=np.float32)
    with np.errstate(all='ignore'):
        result=np.where(operations==ADD,a+b,result)
        result=np.where(operations==MUL,a*b,result)
        result=np.where(operations==DIV,np.divide(a,b),result)
        result=np.where(operations==SQRT,np.sqrt(a),result)
    bits=result.view(np.uint32).copy()
    # NumPy propagates operand NaN payloads; the hardware canonicalizes them.
    bits=np.where((bits&0x7fffffff)>0x7f800000,0x7fc00000,bits)
    return bits


def generate(output,scale):
    rng=np.random.default_rng(15015)
    left,right,operations=cases(rng,scale)
    expected=expected_values(left,right,operations)
    output.mkdir(parents=True,exist_ok=True)
    with (output/'fp32_vectors.hex').open('w') as handle:
        for a,b,want,operation in zip(left,right,expected,operations):
            packed=int(a)|(int(b)<<32)|(int(want)<<64)|(int(operation)<<96)
            handle.write(f'{packed:032x}\n')
    metadata=dict(cases=int(len(left)),
                  add=int(np.count_nonzero(operations==ADD)),
                  multiply=int(np.count_nonzero(operations==MUL)),
                  divide=int(np.count_nonzero(operations==DIV)),
                  square_root=int(np.count_nonzero(operations==SQRT)))
    (output/'vectors.json').write_text(json.dumps(metadata,indent=2)+'\n')
    return metadata


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scale',type=int,default=2000,help='randomized cases per family')
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    output=ROOT/'build/fp32_sim'
    metadata=generate(output,args.scale)
    (output/'results.json').unlink(missing_ok=True)
    print(json.dumps(metadata),flush=True)
    sources=['rtl/bitnet_fp32_pkg.sv','rtl/fp32_divide.sv','rtl/fp32_sqrt.sv','tests/fp32_ops_tb.sv']
    digest=lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
    hashes={name:digest(ROOT/name) for name in sources+['tools/sim_fp32.py']}
    log=''
    for command in [
        ['xvlog','--sv',*[str(ROOT/source) for source in sources]],
        ['xelab','fp32_ops_tb','-s','fp32_sim'],
        ['xsim','fp32_sim','-runall','-testplusarg',f'CASES={metadata["cases"]}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        log+=result.stdout
        (output/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')

    if any(digest(ROOT/name)!=value for name,value in hashes.items()): raise SystemExit('Sources changed during simulation')
    (output/'results.json').write_text(json.dumps(dict(passed=True,**metadata,sources=hashes,vectors_sha256=digest(output/'fp32_vectors.hex'),log_sha256=digest(output/'simulation.log'),scope='NumPy FP32 references; staged and original add/multiply rounding, division and square root'),indent=2)+'\n')

if __name__=='__main__': main()
