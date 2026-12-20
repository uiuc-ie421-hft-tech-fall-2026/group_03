#!/usr/bin/env python3
"""Verify the vector DMA end to end against reserved-DDR reference vectors."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import shutil
import numpy as np
from tools.numerical import bf16_bits, bf16_float, relu2, rms_norm
from tools.sim_vector import (NORMALIZATION_SITES, OP_ADD, OP_COPY, OP_MUL, OP_RELU2,
                              OP_RMSNORM, EPSILON, elementwise, load_weights)
from tools.fetch_model import sha256

ROOT=Path(__file__).resolve().parents[1]


def cases(reference, manifest, image, rng, quick=False):
    """One command per row: operation, operands and the expected result."""
    entries=[]

    def add(operation, a, b, expected, epsilon=EPSILON, in_place=False, position=0):
        a=np.asarray(a,dtype=np.uint16); expected=np.asarray(expected,dtype=np.uint16)
        b=np.zeros(len(a),dtype=np.uint16) if b is None else np.asarray(b,dtype=np.uint16)
        entries.append((operation,len(a),epsilon,in_place,a,b,expected,position))

    # Moderate magnitudes: this test covers the AXI plumbing, and the core test
    # already pins overflow, subnormal and NaN behaviour.
    lengths=[8,128,6912] if quick else [8,24,40,128,520,640,2560,6912]
    for length in lengths:
        a=bf16_bits(rng.uniform(-4,4,length).astype(np.float32))
        b=bf16_bits(rng.uniform(-4,4,length).astype(np.float32))
        for operation in [OP_COPY,OP_ADD,OP_MUL,OP_RELU2]:
            add(operation,a,b,elementwise(operation,a,b))
        add(OP_RMSNORM,a,b,rms_norm(a,b))
        # In place: the result overwrites the cached first operand.
        add(OP_RMSNORM,a,b,rms_norm(a,b),in_place=True)
        add(OP_ADD,a,b,elementwise(OP_ADD,a,b),in_place=True)
    if reference is not None:
        record=json.loads((reference/'results.json').read_text())
        if not record['passed'] or sha256(reference/'layer_vectors.npz')!=record['vectors_sha256']:
            raise ValueError('Reference trace provenance mismatch')
        with np.load(reference/'layer_vectors.npz') as trace:
            weights=load_weights(manifest,image)
            for site in NORMALIZATION_SITES:
                rows=trace[site+'.input']
                rows=rows.reshape(-1,rows.shape[-1])
                want=trace[site+'.output'].reshape(rows.shape)
                weight=weights['model.layers.0.'+site+'.weight']
                add(OP_RMSNORM,rows[0],weight,want[0])
                add(OP_RMSNORM,rows[-1],weight,want[-1],in_place=True)
            gate=trace['mlp.act_fn.input'].reshape(-1,6912)
            activated=trace['mlp.act_fn.output'].reshape(-1,6912)
            up=trace['mlp.up_proj.output'].reshape(-1,6912)
            gated=trace['mlp.ffn_sub_norm.input'].reshape(-1,6912)
            add(OP_RELU2,gate[0],None,activated[0])
            add(OP_MUL,activated[0],up[0],gated[0])
            left=trace['post_attention_layernorm.input'].reshape(-1,2560)
            right=trace['mlp.down_proj.output'].reshape(-1,2560)
            output=trace['layer_output'].reshape(-1,2560)
            add(OP_ADD,left[0],right[0],output[0])
            add(OP_ADD,left[1],right[1],output[1],in_place=True)
    # Real position-driven RoPE, with no coefficient operands supplied to PL.
    import torch
    from types import SimpleNamespace
    from tools.reference_oracle import definitions
    from tools.model_spec import config
    ns=definitions(); rotary=ns['BitNetRotaryEmbedding'](SimpleNamespace(**config()))
    def rope_case(position, bits, in_place=False):
        x=torch.from_numpy(bits.copy()).view(torch.bfloat16).reshape(1,-1,1,128)
        cos,sin=rotary(x,torch.tensor([[position]]))
        y,_=ns['apply_rotary_pos_emb'](x,x,cos,sin)
        add(5,bits.reshape(-1),None,bf16_bits(y.float().numpy()).reshape(-1),
            in_place=in_place,position=position)
    rope_cases=[(0,1),(1,5),(31,20)] if quick else [
        (0,1),(1,20),(1,5),(4095,25),(4095,1),(2048,5)]
    for position,heads in rope_cases:
        bits=bf16_bits(rng.uniform(-4,4,(heads,128)).astype(np.float32))
        rope_case(position,bits,in_place=False)
        rope_case(position,bits,in_place=True)
    if reference is not None:
        with np.load(reference/'layer_vectors.npz') as trace:
            for position in [0,4]:
                for name in ['q','k']:
                    rope_case(position,trace['self_attn.'+name+'_proj.output'][0,position],True)
    return entries


def generate(output, reference, manifest, image, quick=False):
    rng=np.random.default_rng(3141)
    entries=cases(reference,manifest,image,rng,quick=quick)
    output.mkdir(parents=True,exist_ok=True)
    lines=[]
    payload={'a':[],'b':[],'y':[]}
    for operation,length,epsilon,in_place,a,b,expected,position in entries:
        lines.append(f'{operation} {length} {epsilon:08x} {int(in_place)} {position}')
        for name,vector in (('a',a),('b',b),('y',expected)):
            for beat in np.asarray(vector,dtype='<u2').reshape(-1,8):
                payload[name].append(f'{int.from_bytes(beat.tobytes(),"little"):032x}')
    (output/'vector_dma_cases.txt').write_text('\n'.join(lines)+'\n')
    for name in payload:
        (output/f'vector_dma_{name}.hex').write_text('\n'.join(payload[name])+'\n')
    metadata=dict(cases=len(entries),elements=sum(entry[1] for entry in entries),
                  in_place=sum(1 for entry in entries if entry[3]),quick=quick)
    (output/'cases.json').write_text(json.dumps(metadata,indent=2)+'\n')
    return metadata


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--quick',action='store_true',help='Run synthetic 8/128/6912-length and short-position RoPE cases only')
    parser.add_argument('--reference',type=Path,help='Layer reference trace (default in full mode)')
    parser.add_argument('--manifest',type=Path,default=ROOT/'build/model/manifest.json')
    parser.add_argument('--image',type=Path,default=ROOT/'build/model/model.bin')
    parser.add_argument('--no-reference',action='store_true')
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    if args.quick and args.reference:
        parser.error('--reference is not supported with --quick; quick mode uses synthetic cases only')
    output=ROOT/'build/vector_dma_sim'
    reference=args.reference
    if reference is None and not args.quick and not args.no_reference:
        reference=ROOT/'build/reference/layer0_norm'
    if args.no_reference:
        reference=None
    metadata=generate(output,reference,args.manifest,args.image,args.quick)
    print(json.dumps(metadata),flush=True)
    # bitnet_float_pkg carries the timescale directive the other packages inherit.
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_board_pkg.sv','rtl/bitnet_fp32_pkg.sv',
             'rtl/fp32_divide.sv','rtl/fp32_sqrt.sv','rtl/fp32_cascade_sum.sv','rtl/bf16_vector_core.sv',
             'rtl/axi_read_stream.sv','rtl/axi_write_stream.sv','rtl/bitnet_rope_pkg.sv','rtl/rope_coefficients.sv','rtl/bf16_rope_pair.sv','rtl/rope_head_engine.sv','rtl/vector_dma.sv',
             'tests/axi_test_memory.sv','tests/vector_dma_tb.sv']
    for name in ['rope_frequency.mem','rope_atan.mem']:
        shutil.copyfile(ROOT/'rtl'/name,output/name)
    for command in [
        ['xvlog','--sv',*[str(ROOT/source) for source in sources]],
        ['xelab','vector_dma_tb','-s','vector_dma_sim'],
        ['xsim','vector_dma_sim','-runall','-testplusarg',f'CASES={metadata["cases"]}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')


if __name__=='__main__': main()
