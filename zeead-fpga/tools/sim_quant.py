#!/usr/bin/env python3
"""Check quantizer parameter/element streams against independent FP32 arithmetic."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.gen_quant_tables import FLOOR,scale
from tools.numerical import bf16,bf16_bits,bf16_float

ROOT=Path(__file__).resolve().parents[1]


def generate(output,params=False,reference=None):
    output.mkdir(parents=True,exist_ok=True)
    count=0; reference_count=0
    with (output/'quant_vectors.hex').open('w') as file:
        def emit(inputs,expected):
            nonlocal count
            file.write(f'{(int(inputs)|(int(expected)<<58)):027x}\n'); count+=1
        if params:
            for maximum in range(32768):
                invalid=maximum>=0x7f80
                floor=maximum<0x3728 or invalid
                m=FLOOR if floor else bf16_float(np.uint16(maximum))
                s=int(scale(m).view(np.uint32)); shift=-31 if floor else (maximum>>7)-141
                bank=128 if floor else maximum&127
                emit(maximum,s|((shift&511)<<32)|(bank<<41)|(int(invalid)<<49))
        else:
            def batch(values,maximum,reference_q=None):
                s=scale(maximum); floor=maximum<FLOOR
                bank=128 if floor else int(bf16_bits(maximum))&127
                shift=-31 if floor else (int(bf16_bits(maximum))>>7)-141
                a=bf16_float(values)
                q=np.clip(np.rint(a*s),-128,127).astype(np.int16)
                if reference_q is not None and not np.array_equal(q,reference_q):
                    raise ValueError('Quantized levels differ from reference trace')
                coefficients=np.ldexp(bf16(q.astype(np.float32)/s),-shift).astype(np.int32)
                scale_bits=int(s.view(np.uint32))
                for value,level,coefficient in zip(values,q,coefficients):
                    last=count%37==0; error=count%997==0
                    inputs=int(value)|(scale_bits<<16)|(bank<<48)|(int(last)<<56)|(int(error)<<57)
                    expected=0 if error else (int(coefficient)&65535)|((int(level)&255)<<16)
                    emit(inputs,expected|(int(last)<<24)|(int(error)<<25))
            # Every pair of mantissas at exponent distances 0..9. Beyond nine
            # the scaled magnitude is below 0.5, hence the level is zero.
            for exponent in [110,111,127,200,252,253,254]:
                for fraction in range(128):
                    maximum=bf16_float(np.uint16((exponent<<7)|fraction))
                    bits=np.concatenate([np.arange(128,dtype=np.uint16)+((exponent-distance)<<7) for distance in range(10)])
                    bits=bits[bf16_float(bits)<=maximum]
                    batch(np.concatenate([bits,bits|0x8000]),maximum)
            # Floor regime, including every signed zero/subnormal encoding.
            bits=np.arange(0x3728,dtype=np.uint16)
            batch(np.concatenate([bits,bits|0x8000]),bf16_float(np.uint16(0x3727)))
            if reference is not None:
                record=json.loads((reference/'results.json').read_text())
                if not record['passed'] or sha256(reference/'layer_vectors.npz')!=record['vectors_sha256']:
                    raise ValueError('Reference trace checksum/status mismatch')
                with np.load(reference/'layer_vectors.npz') as trace:
                    for projection in record['projections']:
                        module=projection['projection']; token=projection['token']
                        values=trace[module+'.input'][0,token]
                        batch(values,np.max(np.abs(bf16_float(values))),trace[f'{module}.token{token}.q'])
                        reference_count+=len(values)
            # Explicitly invalid scalar interface operands are rejected, not
            # used to address the ROM or emit an apparently valid coefficient.
            for value,s,bank in [(0x7f80,0x3f800000,0),(0xff80,0x3f800000,0),(0x7fc1,0x3f800000,0),
                                 (0x3f80,0,0),(0x3f80,0xbf800000,0),(0x3f80,0x7f800000,0),
                                 (0x3f80,0x3f800000,129),(0x4300,0x3f800000,0)]:
                emit(value|(s<<16)|(bank<<48)|(1<<56),(1<<24)|(1<<25))
    for name in ['quant_scale.mem','quant_coeff.mem']: shutil.copyfile(ROOT/'rtl'/name,output/name)
    metadata=dict(cases=count,parameters_only=params,reference_elements=reference_count)
    (output/'vectors.json').write_text(json.dumps(metadata,indent=2)+'\n')
    return metadata


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--params',action='store_true')
    parser.add_argument('--vector',action='store_true')
    parser.add_argument('--reference',type=Path)
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    if args.params and args.vector: parser.error('--params and --vector are mutually exclusive')
    output=ROOT/('build/quant_vector_sim' if args.vector else 'build/quant_params_sim' if args.params else 'build/quant_element_sim')
    if args.vector:
        from tools.quant_vectors import generate as generate_vectors
        metadata=generate_vectors(output,args.reference)
        for name in ['quant_scale.mem','quant_coeff.mem']: shutil.copyfile(ROOT/'rtl'/name,output/name)
    else: metadata=generate(output,args.params,args.reference)
    print(json.dumps({k:v for k,v in metadata.items() if k!='vectors'}),flush=True)
    sources=['rtl/bitnet_float_pkg.sv','rtl/bf16_quant_params.sv','rtl/bf16_quant_element.sv','tests/bf16_quant_tb.sv']
    if args.vector: sources+=['rtl/bf16_quantizer.sv','tests/bf16_quantizer_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/source) for source in sources]],
        ['xelab',*(['bf16_quantizer_tb'] if args.vector else ['bf16_quant_tb','-generic_top',f'PARAMS={int(args.params)}']),'-s','quant_sim'],
        ['xsim','quant_sim','-runall','-testplusarg',f'CASES={metadata["cases"]}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise SystemExit('Simulation did not complete')


if __name__=='__main__': main()
