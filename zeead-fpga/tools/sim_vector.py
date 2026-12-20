#!/usr/bin/env python3
"""Verify the BF16 vector core against the numerical contract and layer trace."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
from tools.numerical import bf16_bits, bf16_float, relu2, rms_norm
from tools.fetch_model import sha256

ROOT=Path(__file__).resolve().parents[1]
OP_COPY,OP_ADD,OP_MUL,OP_RELU2,OP_RMSNORM=0,1,2,3,4
EPSILON=int(np.float32(1e-5).view(np.uint32))
NORMALIZATION_SITES=['input_layernorm','self_attn.attn_sub_norm',
                     'post_attention_layernorm','mlp.ffn_sub_norm']


class Corpus:
    """Collects operand and expected beats, de-duplicating repeated vectors."""

    def __init__(self):
        self.operands=[]
        self.expected=[]
        self.commands=[]
        self.cache={}

    def store(self, vector):
        vector=np.asarray(vector,dtype=np.uint16)
        key=vector.tobytes()
        if key not in self.cache:
            self.cache[key]=len(self.operands)
            self.operands.extend(vector.reshape(-1,8))
        return self.cache[key]

    def add(self, operation, a, b=None, expected=None, epsilon=EPSILON,
            delay_mode=0, corrupt_a_last=False, corrupt_b_last=False,
            length=None, error_override=None):
        a=np.asarray(a,dtype=np.uint16)
        a_base=self.store(a)
        b_base=self.store(b) if b is not None else 0
        if expected is None:
            errors=1
            y_base=0
        else:
            expected=np.asarray(expected,dtype=np.uint16)
            y_base=len(self.expected)
            self.expected.extend(expected.reshape(-1,8))
            errors=8 if np.any((expected&0x7f80)==0x7f80) else 0
            if corrupt_a_last: errors|=2
            if corrupt_b_last: errors|=4
        if error_override is not None: errors=error_override
        self.commands.append(dict(op=operation,length=len(a) if length is None else length,
                                  epsilon=epsilon,a_base=a_base,b_base=b_base,y_base=y_base,
                                  errors=errors,delay_mode=delay_mode,
                                  corrupt_a_last=corrupt_a_last,corrupt_b_last=corrupt_b_last))

    def descriptor_words(self):
        for command in self.commands:
            yield (command['op'] | (command['length']<<16) | (command['epsilon']<<32) |
                   (command['a_base']<<64) | (command['b_base']<<80) | (command['y_base']<<96) |
                   (command['errors']<<112) | (command['delay_mode']<<116) |
                   (int(command['corrupt_a_last'])<<120) | (int(command['corrupt_b_last'])<<121))


def elementwise(operation, a, b=None):
    a32=bf16_float(a)
    with np.errstate(all='ignore'):
        if operation==OP_COPY: return np.asarray(a,dtype=np.uint16)
        if operation==OP_ADD: return bf16_bits(a32+bf16_float(b))
        if operation==OP_MUL: return bf16_bits(a32*bf16_float(b))
        if operation==OP_RELU2: return relu2(a)
    raise ValueError('Unsupported operation')


def synthetic(corpus, rng):
    """Lengths, value classes and failure modes independent of the checkpoint."""
    patterns={
        'zero':lambda n:np.zeros(n,dtype=np.uint16),
        'negative_zero':lambda n:np.full(n,0x8000,dtype=np.uint16),
        'subnormal':lambda n:rng.integers(1,0x80,n,dtype=np.uint16),
        'tiny':lambda n:rng.integers(0x0080,0x0400,n,dtype=np.uint16),
        'huge':lambda n:rng.integers(0x7e00,0x7f80,n,dtype=np.uint16),
        'mixed':lambda n:(rng.integers(0,0x7f80,n,dtype=np.uint16)|
                          (rng.integers(0,2,n,dtype=np.uint16)<<15)),
        'unit':lambda n:np.full(n,0x3f80,dtype=np.uint16),
    }
    # One shared partner and one shared weight per length keeps the operand and
    # expected corpora inside 16-bit beat indices. Short rows carry the full
    # operation cross product; the checkpoint trace covers the wide rows.
    for length in [8,16,24,40,128,504,512,520,640,2560,6912]:
        b=patterns['mixed'](length)
        weight=patterns['mixed'](length)
        delay=1 if length<=128 else 0
        wide=length>=2560
        for name,builder in patterns.items():
            a=builder(length)
            for operation in ([OP_RELU2] if wide else [OP_COPY,OP_ADD,OP_MUL,OP_RELU2]):
                corpus.add(operation,a,b if operation in (OP_ADD,OP_MUL) else None,
                           elementwise(operation,a,b),delay_mode=delay)
            corpus.add(OP_RMSNORM,a,weight,rms_norm(a,weight),delay_mode=delay)
    # Reduction corner cases: a zero row uses the epsilon alone, and a zero
    # epsilon makes the inverse infinite.
    zeros=np.zeros(2560,dtype=np.uint16); unit=np.full(2560,0x3f80,dtype=np.uint16)
    corpus.add(OP_RMSNORM,zeros,unit,rms_norm(zeros,unit))
    corpus.add(OP_RMSNORM,zeros,unit,rms_norm(zeros,unit,np.float32(0)),epsilon=0)
    corpus.add(OP_RMSNORM,unit,unit,rms_norm(unit,unit,np.float32(0)),epsilon=0)
    large=np.full(128,0x7f00,dtype=np.uint16)
    corpus.add(OP_RMSNORM,large,unit[:128],rms_norm(large,unit[:128]))
    corpus.add(OP_RELU2,large,None,relu2(large))
    # Deliberate stream-marker corruption on both operand streams.
    row=patterns['mixed'](128); weight=patterns['mixed'](128)
    corpus.add(OP_RMSNORM,row,weight,rms_norm(row,weight),corrupt_a_last=True)
    corpus.add(OP_RMSNORM,row,weight,rms_norm(row,weight),corrupt_b_last=True)
    corpus.add(OP_ADD,row,weight,elementwise(OP_ADD,row,weight),
               corrupt_a_last=True,corrupt_b_last=True)
    # Rejected descriptors: empty, oversized, unaligned length, unknown opcode.
    for length,operation in [(0,OP_ADD),(6920,OP_ADD),(12,OP_ADD),(2560,5),(2560,7)]:
        corpus.add(operation,np.zeros(8,dtype=np.uint16),np.zeros(8,dtype=np.uint16),
                   None,length=length)


def synthetic_quick(corpus, rng):
    """Bounded smoke corpus: small stalled cases and one pass over wide rows."""
    patterns=[np.zeros(24,dtype=np.uint16),
              np.full(24,0x3f80,dtype=np.uint16),
              rng.integers(0,0x7f80,24,dtype=np.uint16)]
    for index,a in enumerate(patterns):
        b=np.roll(a,1)
        for operation in [OP_COPY,OP_ADD,OP_MUL,OP_RELU2]:
            corpus.add(operation,a,b if operation in (OP_ADD,OP_MUL) else None,
                       elementwise(operation,a,b),delay_mode=index%2)
        corpus.add(OP_RMSNORM,a,np.full(24,0x3f80,dtype=np.uint16),
                   rms_norm(a,np.full(24,0x3f80,dtype=np.uint16)),delay_mode=index%2)
    # Exercise the two regular model widths and the intermediate 2048 width
    # once per operation. This keeps quick mode independent of sequence length.
    for length in [2048,2560,6912]:
        a=rng.integers(0,0x7f80,length,dtype=np.uint16)
        b=rng.integers(0,0x7f80,length,dtype=np.uint16)
        weight=np.full(length,0x3f80,dtype=np.uint16)
        for operation in [OP_COPY,OP_ADD,OP_MUL,OP_RELU2]:
            corpus.add(operation,a,b if operation in (OP_ADD,OP_MUL) else None,
                       elementwise(operation,a,b),delay_mode=0)
        corpus.add(OP_RMSNORM,a,weight,rms_norm(a,weight),delay_mode=1)
    # Verify last-marker errors, rejected descriptors, and active reset handling.
    a=patterns[-1]
    corpus.add(OP_ADD,a,a,elementwise(OP_ADD,a,a),corrupt_a_last=True,
               corrupt_b_last=True,delay_mode=1)
    for length,operation in [(0,OP_ADD),(32,5)]:
        corpus.add(operation,np.zeros(8,dtype=np.uint16),np.zeros(8,dtype=np.uint16),
                   None,length=length)


def from_reference(corpus, trace, weights, layer=0, max_contexts=None):
    """Every captured normalization, activation, gating and residual vector."""
    counts={}
    for site in NORMALIZATION_SITES:
        rows=trace[site+'.input']
        rows=rows.reshape(-1,rows.shape[-1])
        want=trace[site+'.output'].reshape(rows.shape)
        if max_contexts is not None:
            rows=rows[:max_contexts]; want=want[:max_contexts]
        weight=weights[f'model.layers.{layer}.'+site+'.weight']
        for index,(row,expected) in enumerate(zip(rows,want)):
            corpus.add(OP_RMSNORM,row,weight,expected,delay_mode=index%2)
            counts[site]=counts.get(site,0)+len(row)
    gate=trace['mlp.act_fn.input'].reshape(-1,6912)
    activated=trace['mlp.act_fn.output'].reshape(-1,6912)
    up=trace['mlp.up_proj.output'].reshape(-1,6912)
    gated=trace['mlp.ffn_sub_norm.input'].reshape(-1,6912)
    if max_contexts is not None:
        gate=gate[:max_contexts]; activated=activated[:max_contexts]
        up=up[:max_contexts]; gated=gated[:max_contexts]
    for index in range(len(gate)):
        corpus.add(OP_RELU2,gate[index],None,activated[index],delay_mode=index%2)
        corpus.add(OP_MUL,activated[index],up[index],gated[index],delay_mode=index%2)
        counts['mlp.act_fn']=counts.get('mlp.act_fn',0)+6912
        counts['mlp.gate_times_up']=counts.get('mlp.gate_times_up',0)+6912
    residuals=[('attention',trace['input_layernorm.input'],trace['self_attn.o_proj.output'],
                trace['post_attention_layernorm.input']),
               ('mlp',trace['post_attention_layernorm.input'],trace['mlp.down_proj.output'],
                trace['layer_output'])]
    for name,left,right,want in residuals:
        left=left.reshape(-1,2560); right=right.reshape(-1,2560); want=want.reshape(-1,2560)
        if max_contexts is not None:
            left=left[:max_contexts]; right=right[:max_contexts]; want=want[:max_contexts]
        for index in range(len(left)):
            corpus.add(OP_ADD,left[index],right[index],want[index],delay_mode=index%2)
            counts['residual.'+name]=counts.get('residual.'+name,0)+2560
    return counts


def load_weights(manifest, image, layer=0):
    entries={tensor['name']:tensor for tensor in json.loads(manifest.read_text())['tensors']}
    wanted={}
    with image.open('rb') as handle:
        for site in NORMALIZATION_SITES:
            name=f'model.layers.{layer}.'+site+'.weight'
            entry=entries[name]
            handle.seek(entry['offset'])
            payload=handle.read(entry['bytes'])
            if len(payload)!=entry['bytes']:
                raise ValueError('Short read from the packed image')
            wanted[name]=np.frombuffer(payload,dtype='<u2')
    return wanted


def generate(output, reference, manifest, image, layer=0, quick=False):
    rng=np.random.default_rng(69120)
    corpus=Corpus()
    (synthetic_quick if quick else synthetic)(corpus,rng)
    counts={}
    if reference is not None:
        record=json.loads((reference/'results.json').read_text())
        if not record['passed'] or sha256(reference/'layer_vectors.npz')!=record['vectors_sha256']:
            raise ValueError('Reference trace provenance mismatch')
        with np.load(reference/'layer_vectors.npz') as trace:
            counts=from_reference(corpus,trace,load_weights(manifest,image,layer),layer,
                                  max_contexts=32 if quick else None)
    output.mkdir(parents=True,exist_ok=True)
    (output/'descriptors.hex').write_text(
        ''.join(f'{word:032x}\n' for word in corpus.descriptor_words()))
    for name,rows in [('operands.hex',corpus.operands),('expected.hex',corpus.expected)]:
        with (output/name).open('w') as handle:
            for beat in rows:
                handle.write(f'{int.from_bytes(np.asarray(beat,dtype="<u2").tobytes(),"little"):032x}\n')
    metadata=dict(commands=len(corpus.commands),operand_beats=len(corpus.operands),
                  expected_beats=len(corpus.expected),
                  elements=sum(c['length'] for c in corpus.commands if (c['errors']&1)==0),
                  reference_elements=counts,
                  rejected=sum(1 for c in corpus.commands if c['errors']&1))
    (output/'vectors.json').write_text(json.dumps(metadata,indent=2)+'\n')
    return metadata


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference',type=Path)
    parser.add_argument('--manifest',type=Path,default=ROOT/'build/model/manifest.json')
    parser.add_argument('--image',type=Path,default=ROOT/'build/model/model.bin')
    parser.add_argument('--no-reference',action='store_true')
    parser.add_argument('--quick',action='store_true',
                        help='Use bounded synthetic vectors and at most 32 reference contexts')
    parser.add_argument('--layer',type=int,default=0,choices=range(30))
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    parser.add_argument('--lanes',type=int,choices=(1,2,4,8),
                        help='Check bf16_vector_core_wide with this many lanes instead')
    args=parser.parse_args()
    output=ROOT/('build/vector_sim'+(f'_lanes{args.lanes}' if args.lanes else ''))
    (output/'results.json').unlink(missing_ok=True)
    reference=None if args.no_reference or (args.quick and args.reference is None) else (
        args.reference or ROOT/'build/reference/layer0_norm')
    metadata=generate(output,reference,args.manifest,args.image,args.layer,quick=args.quick)
    print(json.dumps(metadata,indent=2),flush=True)
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/fp32_divide.sv',
             'rtl/fp32_sqrt.sv','rtl/fp32_cascade_sum.sv','rtl/bf16_vector_core.sv','tests/bf16_vector_tb.sv']
    if args.lanes:
        sources[-1:-1]=['rtl/fp32_cascade_sum_wide.sv','rtl/bf16_vector_core_wide.sv']
    hashes={p:sha256(ROOT/p) for p in sources+['tools/sim_vector.py','tools/numerical.py']}
    for command in [
        ['xvlog','--sv',*[str(ROOT/source) for source in sources]],
        ['xelab','bf16_vector_tb',*(['-generic_top',f'LANES={args.lanes}'] if args.lanes else []),'-s','vector_sim'],
        ['xsim','vector_sim','-runall','-testplusarg',f'COMMANDS={metadata["commands"]}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')
    if any(sha256(ROOT/p)!=h for p,h in hashes.items()):
        raise SystemExit('Sources changed during simulation')
    record=dict(passed=True,**metadata,sources=hashes,layer=args.layer,
                reference_sha256=None if reference is None else sha256(reference/'layer_vectors.npz'),
                scope='Vector core arithmetic and stream protocol; synthetic cases and independent CPU layer vectors. No DMA or deployment.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
