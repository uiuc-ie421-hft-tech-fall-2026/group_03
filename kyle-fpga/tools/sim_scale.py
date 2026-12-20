#!/usr/bin/env python3
"""Verify BF16 projection scaling and multiplication against NumPy/CPU traces."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.pack_model import read_header
from tools.numerical import bf16, bf16_bits, bf16_float

ROOT=Path(__file__).resolve().parents[1]


def generate(output, multiply=False, reference=None, checkpoint=None, quick=False):
    rng=np.random.default_rng(26016)
    if multiply:
        # Every encoding against zero, subnormal/normal boundaries, mantissa
        # edges, signs and nonfinite operands, plus randomized pairs.
        scales=np.array([0,0x8000,1,127,128,129,0x3f00,0x3f7f,0x3f80,0x3f81,
                         0x3fff,0x4000,0x7f00,0x7f7f,0x7f80,0x7fc0,0xffff,
                         0x8001,0x807f,0x8080,0xbf80,0xff7f,0xff80],dtype=np.uint16)
        if quick:
            # Bounded deterministic cross-product covers encoding classes,
            # signed zero, subnormal/normal edges, infinities and NaNs.
            a=np.repeat(scales,len(scales))
            b=np.tile(scales,len(scales))
            random_count=4096
        else:
            a=np.repeat(np.arange(65536,dtype=np.uint16),len(scales))
            b=np.tile(scales,65536)
            random_count=200000
        a=np.concatenate([a,rng.integers(0,65536,random_count,dtype=np.uint16)])
        b=np.concatenate([b,rng.integers(0,65536,random_count,dtype=np.uint16)])
        shifts=np.zeros(len(a),dtype=np.int32)
        with np.errstate(all='ignore'):
            expected=bf16_bits(bf16_float(a)*bf16_float(b))
        input_values=a.astype(np.uint32)
        special=((a&0x7f80)==0x7f80)|((b&0x7f80)==0x7f80)
    else:
        edges=[0,1,-1,32767,-32768,226492416,-226492416,2147483647,-2147483648]
        # Values immediately around BF16 midpoints at magnitudes where FP32
        # integer conversion itself rounds. Both signs and mantissa parities.
        leading_values=range(24,31) if not quick else [24,26,28,30]
        mantissa_values=range(128,256) if not quick else [128,129,159,191,223,254,255]
        delta_values=[-2,-1,0,1,2] if not quick else [-1,0,1]
        for leading in leading_values:
            for mantissa in mantissa_values:
                for delta in delta_values:
                    v=(mantissa<<(leading-7))+(1<<(leading-8))+delta
                    if v<2**31: edges.extend([v,-v])
        shifts_used=np.array([-256,-180,-164,-150,-149,-141,-140,-134,-133,-127,-126,-125,
                              -32,-14,0,32,97,113,127,128,255],dtype=np.int32)
        if quick:
            shifts_used=shifts_used[[0,2,4,7,9,11,12,14,16,18,20]]
        sums=np.repeat(np.array(edges,dtype=np.int32),len(shifts_used))
        shifts=np.tile(shifts_used,len(edges))
        random_count=4096 if quick else 200000
        sums=np.concatenate([sums,rng.integers(-2**31,2**31,random_count,dtype=np.int32)])
        shifts=np.concatenate([shifts,rng.integers(-256,256,random_count,dtype=np.int32)])
        b=rng.integers(0,65536,len(sums),dtype=np.uint16)
        b[:len(edges)*len(shifts_used)]=0x3f80
        with np.errstate(all='ignore'):
            linear=bf16(np.ldexp(sums.astype(np.float32),shifts))
            expected=bf16_bits(linear*bf16_float(b))
        special=~np.isfinite(linear)|((b&0x7f80)==0x7f80)
        input_values=sums.view(np.uint32)
    count=len(input_values)
    last=(np.arange(count)%37)==0
    incoming_error=(np.arange(count)%997)==0
    errors=special|((expected&0x7f80)==0x7f80)|incoming_error
    output.mkdir(parents=True,exist_ok=True)
    reference_count=0
    with (output/'scale_vectors.hex').open('w') as f:
        def emit(value,shift,scale,last,error,expected,expected_error):
            packed=(int(value)&0xffffffff)|((int(shift)&511)<<32)|(int(scale)<<41)|\
                   (int(last)<<57)|(int(error)<<58)|(int(expected)<<59)|\
                   (int(last)<<75)|(int(expected_error)<<76)
            f.write(f'{packed:020x}\n')
        for row in zip(input_values,shifts,b,last,incoming_error,expected,errors): emit(*row)
        if reference is not None and not multiply:
            record=json.loads((reference/'results.json').read_text())
            lock=json.loads((ROOT/'model/source.lock.json').read_text())
            locked=next(e for e in lock['files'] if e['name']=='model.safetensors')
            if (not record['passed'] or record['checkpoint_sha256']!=locked['sha256'] or
                sha256(reference/'layer_vectors.npz')!=record['vectors_sha256'] or
                checkpoint.stat().st_size!=locked['bytes'] or sha256(checkpoint)!=locked['sha256']):
                raise ValueError('Reference/checkpoint provenance mismatch')
            header,start=read_header(checkpoint)
            with np.load(reference/'layer_vectors.npz') as trace,checkpoint.open('rb') as source:
                for projection in record['projections']:
                    module=projection['projection']; token=projection['token']
                    name=f'model.layers.{record["layer"]}.{module}.weight_scale'
                    source.seek(start+header[name]['data_offsets'][0])
                    scale=int.from_bytes(source.read(2),'little')
                    key=f'{module}.token{token}'
                    sums=trace[key+'.accumulators']; shift=int(trace[key+'.shift'])
                    expected=trace[module+'.output'].reshape(-1,len(sums))[token]
                    for index,(value,want) in enumerate(zip(sums,expected)):
                        emit(value,shift,scale,index==len(sums)-1,False,want,False)
                    reference_count+=len(sums)
    metadata=dict(cases=count+reference_count,reference_outputs=reference_count,multiply_only=multiply,
                  quick=quick)
    (output/'vectors.json').write_text(json.dumps(metadata,indent=2)+'\n')
    return metadata


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--multiply',action='store_true')
    parser.add_argument('--quick',action='store_true',help='Run a deterministic bounded directed/random subset')
    parser.add_argument('--reference',type=Path)
    parser.add_argument('--checkpoint',type=Path,default=ROOT/'.cache/model/model.safetensors')
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    if args.quick and args.reference:
        parser.error('--reference is not supported with --quick; reference mode is intended for full projection traces')
    output=ROOT/('build/bf16_mul_sim' if args.multiply else 'build/projection_scale_sim')
    metadata=generate(output,args.multiply,args.reference,args.checkpoint,args.quick)
    print(json.dumps(metadata),flush=True)
    sources=['rtl/bitnet_float_pkg.sv','rtl/bf16_mul.sv','rtl/bf16_projection_scale.sv','tests/bf16_scale_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/source) for source in sources]],
        ['xelab','bf16_scale_tb','-generic_top',f'MULTIPLY={int(args.multiply)}','-s','scale_sim'],
        ['xsim','scale_sim','-runall','-testplusarg',f'CASES={metadata["cases"]}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')


if __name__=='__main__': main()
