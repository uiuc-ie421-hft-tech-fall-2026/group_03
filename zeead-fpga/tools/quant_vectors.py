"""Whole-vector quantizer checks, independent of ROM addressing/replay logic."""
import json
import numpy as np
from tools.fetch_model import sha256
from tools.numerical import bf16,bf16_bits,bf16_float,activation_quant


def generate(output,reference=None):
    rng=np.random.default_rng(2606912)
    vectors=[]
    def add(name,bits,last_fault=False): vectors.append((name,np.asarray(bits,dtype=np.uint16),last_fault))
    for length in [64,6912]:
        for exponent in [-120,-20,-10,0,20,120]:
            add(f'random_{length}_{exponent}',bf16_bits(np.ldexp(rng.normal(size=length).astype(np.float32),exponent)))
    add('zeros',np.tile(np.array([0,0x8000],dtype=np.uint16),32))
    add('tiny',np.arange(64,dtype=np.uint16))
    add('floor_boundary',np.tile(np.array([0x3727,0xb727,0x3728,0xb728],dtype=np.uint16),16))
    add('largest',np.tile(np.array([0x7f7f,0xff7f,0x7e81,0x0080],dtype=np.uint16),16))
    add('nonfinite',np.tile(np.array([0x7f80,0xff80,0x7fc1,0x3f80],dtype=np.uint16),16))
    add('all_nonfinite',np.full(64,0x7fc0,dtype=np.uint16))
    add('last_marker',np.full(64,0x3f80,dtype=np.uint16),True)
    reference_count=0
    if reference is not None:
        record=json.loads((reference/'results.json').read_text())
        if not record['passed'] or sha256(reference/'layer_vectors.npz')!=record['vectors_sha256']:
            raise ValueError('Reference trace provenance mismatch')
        with np.load(reference/'layer_vectors.npz') as trace:
            for p in record['projections']:
                add(f'{p["projection"]}/{p["token"]}',trace[p['projection']+'.input'][0,p['token']])
                reference_count+=1
    output.mkdir(parents=True,exist_ok=True)
    records=[]
    with (output/'quant_cases.txt').open('w') as cases,(output/'quant_input.hex').open('w') as inputs,\
         (output/'quant_expected.hex').open('w') as results:
        for name,bits,last_fault in vectors:
            values=bf16_float(bits); invalid=~np.isfinite(values)
            finite=np.where(invalid,np.float32(0),values)
            maximum=np.max(np.abs(finite))
            shift=-31 if maximum<np.float32(1e-5) else (int(bf16_bits(maximum))>>7)-141
            _,_,dequantized=activation_quant(finite)
            coefficient=np.ldexp(dequantized,-shift).astype('<i2')
            error=(4 if invalid.any() else 0)|(2 if last_fault else 0)
            cases.write(f'{len(bits)} {shift} {error} {int(last_fault)}\n')
            for offset in range(0,len(bits),8):
                inputs.write(f'{int.from_bytes(bits[offset:offset+8].astype("<u2").tobytes(),"little"):032x}\n')
                results.write(f'{int.from_bytes(coefficient[offset:offset+8].tobytes(),"little"):032x}\n')
            records.append(dict(name=name,columns=len(bits),shift=shift,errors=error))
    metadata=dict(cases=len(vectors),reference_vectors=reference_count,elements=sum(len(v[1]) for v in vectors),vectors=records)
    (output/'vectors.json').write_text(json.dumps(metadata,indent=2)+'\n')
    return metadata
