#!/usr/bin/env python3
"""Exhaustive BF16 encoding/exponent-window checks for the coefficient converter."""
import argparse
import json
import math
import os
from pathlib import Path
import subprocess

ROOT=Path(__file__).resolve().parents[1]


def vectors(path):
    count=0
    with path.open('w') as output:
        for bits in range(65536):
            exponent=(bits>>7)&255
            fraction=bits&127
            magnitude=math.ldexp(fraction if exponent==0 else 128+fraction,
                                 -133 if exponent==0 else exponent-134)
            value=-magnitude if bits&32768 else magnitude
            for distance in range(-1,9):
                maximum=max(0,min(255,exponent+distance))
                error=maximum==255 or (bits&32767)!=0 and (exponent in [0,255] or not 0<=maximum-exponent<=7)
                expected=0 if error else int(math.ldexp(value,141-maximum))
                if not -32768<=expected<=32767:
                    raise ValueError('Reference coefficient overflow')
                vector=bits|(maximum<<16)|((expected&65535)<<24)|(int(error)<<40)
                output.write(f'{vector:011x}\n')
                count+=1
    return count


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    work=ROOT/'build/shared_sim'; work.mkdir(parents=True,exist_ok=True)
    count=vectors(work/'shared_vectors.hex')
    (work/'vectors.json').write_text(json.dumps(dict(vectors=count))+'\n')
    for command in [
        ['xvlog','--sv',str(ROOT/'rtl/bf16_to_shared.sv'),str(ROOT/'tests/bf16_to_shared_tb.sv')],
        ['xelab','bf16_to_shared_tb','-s','shared_sim'],
        ['xsim','shared_sim','-runall','-testplusarg',f'VECTORS={count}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=work,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')


if __name__=='__main__':
    main()
