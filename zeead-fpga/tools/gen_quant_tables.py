#!/usr/bin/env python3
"""Generate and exhaustively audit the BF16 activation-quantization ROMs."""
import argparse
import hashlib
import json
from pathlib import Path
import numpy as np
from tools.numerical import bf16,bf16_bits,bf16_float,shared_exponent

ROOT=Path(__file__).resolve().parents[1]
FLOOR=np.float32(1e-5)


def scale(maximum):
    return (np.float32(1)/np.maximum(np.float32(maximum),FLOOR))*np.float32(127)


def tables():
    fractions=np.arange(128,dtype=np.uint16)
    # Normal reciprocal exponents commute with binary scaling. The largest
    # two BF16 exponents need separate banks because the reciprocal is subnormal.
    scales=np.concatenate([scale(bf16_float(fractions+(e<<7))) for e in [127,253,254]]+
                          [np.array([scale(FLOOR)],dtype=np.float32)])
    q=np.arange(128,dtype=np.float32)
    coefficients=[]
    for s in np.concatenate([scales[:128],scales[384:]]):
        c,_=shared_exponent(bf16(q/s)); coefficients.append(c)
    return scales.view(np.uint32),np.asarray(coefficients,dtype=np.uint16)


def audit(scales,coefficients):
    q=np.arange(128,dtype=np.float32)
    values=0
    # All finite positive BF16 absmax encodings, including zero/subnormals.
    for bits in range(0x7f80):
        maximum=bf16_float(np.uint16(bits)); exponent=bits>>7; fraction=bits&127
        if maximum<FLOOR:
            selected=int(scales[384]); bank=128; shift=-31
        else:
            bank=fraction; shift=exponent-141
            if exponent>=253: selected=int(scales[128*(exponent-252)+fraction])
            else: selected=(int(scales[fraction])+(127-exponent)*(1<<23))&0xffffffff
        actual=scale(maximum)
        if selected!=int(actual.view(np.uint32)):
            raise ValueError(f'Scale mismatch at absmax {bits:04x}')
        expected=bf16_bits(q/actual)
        restored=bf16_bits(np.ldexp(coefficients[bank].astype(np.float32),shift))
        if not np.array_equal(expected,restored):
            raise ValueError(f'Dequantization mismatch at absmax {bits:04x}')
        values+=128
    return dict(absmax_encodings=0x7f80,dequantized_values=values,scale_mismatches=0,coefficient_mismatches=0)


def generate(check=False):
    scales,coefficients=tables()
    result=audit(scales,coefficients)
    contents={'rtl/quant_scale.mem':''.join(f'{int(v):08x}\n' for v in scales),
              'rtl/quant_coeff.mem':''.join(f'{int(v):04x}\n' for v in coefficients.flat)}
    result.update(scale_words=len(scales),coefficient_words=coefficients.size,
                  floor_maximum_threshold_bf16=0x3728,floor_shift=-31,
                  files={name:hashlib.sha256(data.encode()).hexdigest() for name,data in contents.items()})
    contents['model/quant_tables.json']=json.dumps(result,indent=2)+'\n'
    for name,data in contents.items():
        path=ROOT/name
        if path.exists() and path.read_text()==data: continue
        if check: raise ValueError(f'Stale/missing generated quantizer table: {name}')
        path.write_text(data)
    print(json.dumps(result,indent=2))


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check',action='store_true')
    generate(parser.parse_args().check)
