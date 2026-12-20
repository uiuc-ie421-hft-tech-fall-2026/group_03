#!/usr/bin/env python3
"""Hardware fixtures for the vector engine, from the pinned layer-zero trace."""
import argparse
import json
from pathlib import Path
import struct
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT, config
from tools.numerical import bf16_bits, bf16_float, relu2, rms_norm
from tools.sim_vector import (NORMALIZATION_SITES, OP_ADD, OP_COPY, OP_MUL, OP_RELU2,
                              OP_RMSNORM, EPSILON, elementwise)


def generate(image, manifest_path, output, reference):
    manifest=json.loads(manifest_path.read_text())
    entries={tensor['name']:tensor for tensor in manifest['tensors']}
    record=json.loads((reference/'results.json').read_text())
    if (not record['passed'] or record['layer']!=0 or
            sha256(reference/'layer_vectors.npz')!=record['vectors_sha256']):
        raise ValueError('Reference trace provenance mismatch; regenerate the layer reference')
    settings=config()
    # Torch adds the Python scalar to an FP32 tensor, so the operand is the
    # FP32 rounding of the configured value.
    if int(np.float32(settings['rms_norm_eps']).view(np.uint32))!=EPSILON:
        raise ValueError('Checkpoint epsilon differs from the pinned contract')
    output.mkdir(parents=True,exist_ok=True)
    records=[]
    rng=np.random.default_rng(524287)

    def emit(name, operation, a, b, expected, epsilon=EPSILON, in_place=False, tensor=None,
             errors=0, token=None, site=None, position=0):
        a=np.asarray(a,dtype='<u2'); expected=np.asarray(expected,dtype='<u2')
        binary=operation in (OP_ADD,OP_MUL,OP_RMSNORM)
        if len(a)!=len(expected) or (binary and len(b)!=len(a)) or (not binary and b is not None):
            raise ValueError('Fixture geometry mismatch')
        payload=a.tobytes()+(np.asarray(b,dtype='<u2').tobytes() if binary else b'')
        path=output/(name+'.bin')
        path.write_bytes(struct.pack('<8s6I',b'BNTVEC1\0',operation,len(a),epsilon,
                                     int(in_place)|(int(tensor is not None)<<1),errors,position)+
                         payload+expected.tobytes())
        records.append(dict(file=path.name,op=operation,length=len(a),epsilon=epsilon,
                            in_place=in_place,tensor=tensor,errors=errors,reference_token=token,position=position,
                            site=site,bytes=path.stat().st_size,sha256=sha256(path)))

    with np.load(reference/'layer_vectors.npz',allow_pickle=False) as trace, image.open('rb') as packed:
        for site in NORMALIZATION_SITES:
            name='model.layers.0.'+site+'.weight'
            entry=entries[name]
            packed.seek(entry['offset'])
            weight=np.frombuffer(packed.read(entry['bytes']),dtype='<u2')
            rows=trace[site+'.input']
            rows=rows.reshape(-1,rows.shape[-1])
            want=trace[site+'.output'].reshape(rows.shape)
            if len(weight)!=rows.shape[1]:
                raise ValueError('Normalization weight length mismatch')
            for token,(row,expected) in enumerate(zip(rows,want)):
                if not np.array_equal(rms_norm(row,weight),expected):
                    raise ValueError(f'Independent RMSNorm differs from the pinned trace: {site}')
                emit(f'{site.replace(".","_")}_token{token}',OP_RMSNORM,row,weight,expected,
                     tensor=name,token=token,site=site,in_place=token%2==1)
        gate=trace['mlp.act_fn.input'].reshape(-1,6912)
        activated=trace['mlp.act_fn.output'].reshape(-1,6912)
        up=trace['mlp.up_proj.output'].reshape(-1,6912)
        gated=trace['mlp.ffn_sub_norm.input'].reshape(-1,6912)
        for token in range(len(gate)):
            if not np.array_equal(relu2(gate[token]),activated[token]):
                raise ValueError('Independent squared ReLU differs from the pinned trace')
            if not np.array_equal(elementwise(OP_MUL,activated[token],up[token]),gated[token]):
                raise ValueError('Independent gate product differs from the pinned trace')
            emit(f'mlp_act_fn_token{token}',OP_RELU2,gate[token],None,activated[token],
                 token=token,site='mlp.act_fn',in_place=token%2==0)
            emit(f'mlp_gate_times_up_token{token}',OP_MUL,activated[token],up[token],gated[token],
                 token=token,site='mlp.gate_times_up')
        residuals=[('attention',trace['input_layernorm.input'],trace['self_attn.o_proj.output'],
                    trace['post_attention_layernorm.input']),
                   ('mlp',trace['post_attention_layernorm.input'],trace['mlp.down_proj.output'],
                    trace['layer_output'])]
        for site,left,right,want in residuals:
            left=left.reshape(-1,2560); right=right.reshape(-1,2560); want=want.reshape(-1,2560)
            for token in range(len(left)):
                if not np.array_equal(elementwise(OP_ADD,left[token],right[token]),want[token]):
                    raise ValueError('Independent residual differs from the pinned trace')
                emit(f'residual_{site}_token{token}',OP_ADD,left[token],right[token],want[token],
                     token=token,site='residual.'+site,in_place=token%2==1)
    # Value classes and lengths the trace does not reach.
    for name,builder in [('zero',lambda n:np.zeros(n,dtype=np.uint16)),
                         ('subnormal',lambda n:rng.integers(1,0x80,n,dtype=np.uint16)),
                         ('mixed',lambda n:bf16_bits(rng.uniform(-8,8,n).astype(np.float32)))]:
        for length in [8,640,6912]:
            a=builder(length); b=bf16_bits(rng.uniform(-2,2,length).astype(np.float32))
            emit(f'{name}_copy_{length}',OP_COPY,a,None,elementwise(OP_COPY,a,b))
            emit(f'{name}_rmsnorm_{length}',OP_RMSNORM,a,b,rms_norm(a,b))
            emit(f'{name}_relu2_{length}',OP_RELU2,a,None,relu2(a))
    # A zero row leaves only the epsilon, and a zero epsilon makes it infinite.
    zeros=np.zeros(2560,dtype=np.uint16); unit=np.full(2560,0x3f80,dtype=np.uint16)
    emit('rmsnorm_zero_row',OP_RMSNORM,zeros,unit,rms_norm(zeros,unit))
    emit('rmsnorm_zero_epsilon',OP_RMSNORM,zeros,unit,rms_norm(zeros,unit,np.float32(0)),
         epsilon=0,errors=8)
    huge=np.full(128,0x7f00,dtype=np.uint16)
    emit('relu2_overflow',OP_RELU2,huge,None,relu2(huge),errors=8)
    import torch
    from types import SimpleNamespace
    from tools.reference_oracle import definitions
    ns=definitions();rope=ns['BitNetRotaryEmbedding'](SimpleNamespace(**settings))
    with np.load(reference/'layer_vectors.npz',allow_pickle=False) as trace:
        for position in [0,1,2,3,4,4095]:
            for site in ['q','k']:
                token=min(position,4)
                bits=trace['self_attn.'+site+'_proj.output'][0,token].reshape(-1)
                x=torch.from_numpy(bits.copy()).view(torch.bfloat16).reshape(1,-1,1,128)
                cos,sin=rope(x,torch.tensor([[position]]))
                y,_=ns['apply_rotary_pos_emb'](x,x,cos,sin)
                emit(f'rope_{site}_position{position}',5,bits,None,
                     bf16_bits(y.float().numpy()).reshape(-1),epsilon=0,
                     position=position,token=token,site='self_attn.'+site+'_proj',
                     in_place=position%2==1)
    result=dict(packed_image_sha256=manifest['image_sha256'],
                reference_vectors_sha256=record['vectors_sha256'],fixtures=records)
    (output/'manifest.json').write_text(json.dumps(result,indent=2)+'\n')
    print(f'PASS: {len(records)} vector fixtures, '
          f'{sum(r["length"] for r in records)} elements')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--image',type=Path,default=ROOT/'build/model/model.bin')
    parser.add_argument('--manifest',type=Path,default=ROOT/'build/model/manifest.json')
    parser.add_argument('--output',type=Path,default=ROOT/'build/vector_fixtures')
    parser.add_argument('--reference',type=Path,default=ROOT/'build/reference/layer0_norm')
    args=parser.parse_args()
    generate(args.image,args.manifest,args.output,args.reference)


if __name__=='__main__':
    main()
