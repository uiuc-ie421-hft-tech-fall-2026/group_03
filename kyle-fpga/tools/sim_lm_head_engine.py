"""Check cached vocabulary-row sequencing, logit flow and exact argmax."""
import argparse
import json
from pathlib import Path
import re
import subprocess

import numpy as np

from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint
from tools.lm_head_audit import exact_dot
from tools.model_spec import ROOT
from tools.numerical import bf16_float


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference-root',type=Path)
    args=parser.parse_args()
    out=ROOT/'build/lm_head_engine_sim'; out.mkdir(parents=True,exist_ok=True)
    (out/'results.json').unlink(missing_ok=True)
    cases=[]
    def add(first,x,w,hbad=0,wbad=0):
        logits=[]; errors=2 if hbad or wbad else 0
        for row in w:
            ae=(x>>7)&255; be=(row>>7)&255
            bad=np.any(ae==255) or np.any(((row&0x7fff)!=0)&((be<97)|(be>130)))
            if bad: errors|=4
            logits.append(0x7fc0 if bad else exact_dot(x,row)[0])
        winner=int(np.argmax(bf16_float(np.array(logits,dtype=np.uint16)))) if not errors else 0
        cases.append((first,len(w),errors,0xffffffff if errors else first+winner,
                      0 if errors else logits[winner],hbad,wbad,x,w,logits))
    unit=np.full(2560,0x3f80,dtype=np.uint16)
    def constant(values): return np.array([np.full(2560,v,dtype=np.uint16) for v in values])
    add(0,unit,constant([0xbf80,0x3f80,0x3f80,0])) # repeated maximum, signed ordering
    add(128255,unit,constant([0xbf80]))
    add(11,unit,constant([0xc000,0xbf80,0xbf80])) # all negative
    add(17,np.full(2560,0x7f7f,dtype=np.uint16),constant([0xbf80,0x3f80,0x3f80]))
    boundary_hidden=np.full(2560,0x507f,dtype=np.uint16) # exponent 160: shifts 159/160
    boundary_weights=np.zeros((4,2560),dtype=np.uint16)
    boundary_weights[0,:]=0x30ff # exponent 97, repeated split across bins 4/5
    boundary_weights[1,:]=0x317f # exponent 98, exact bin boundary
    boundary_weights[3,::2]=0x30ff
    boundary_weights[3,1::2]=0xb0ff # opposite signs cancel in the same bins
    add(101,boundary_hidden,boundary_weights) # zero row tests stale-bin masking
    upper_hidden=np.full(2560,0x7f7f,dtype=np.uint16) # largest finite exponent
    upper_weights=np.zeros((3,2560),dtype=np.uint16)
    upper_weights[0,::2]=0x417f # maximum legal weight exponent; bins 8/9
    upper_weights[0,1::2]=0xc17f
    upper_weights[2,:]=0x417f
    add(107,upper_hidden,upper_weights)
    tiny=np.zeros(2560,dtype=np.uint16); tiny[0]=1
    add(33,tiny,constant([0xb080,0x3080,0])) # -0 and +0 are equal
    add(7,unit,constant([0x3f80,0x4000]),hbad=1)
    add(7,unit,constant([0x3f80,0x4000]),wbad=1)
    bad=constant([0x3f80,0x4000]); bad[0,-1]=0x7fc0; add(7,unit,bad)
    bad_x=unit.copy(); bad_x[19]=0x7f80; add(7,bad_x,constant([0,0x3f80]))
    rng=np.random.default_rng(128256)
    for first,n in [(0,8),(128240,16),(123,7)]:
        x=rng.integers(0,0xff00,2560,dtype=np.uint16)
        x=np.where((x&0x7f80)==0x7f80,0,x).astype(np.uint16)
        w=((rng.integers(97,131,(n,2560),dtype=np.uint16)<<7) |
           rng.integers(0,128,(n,2560),dtype=np.uint16) |
           (rng.integers(0,2,(n,2560),dtype=np.uint16)<<15))
        add(first,x,w)
    provenance={}; model_commands=0
    if args.reference_root:
        base=args.reference_root.resolve(); directory=base/'build/reference/full_model'
        reference=json.loads((directory/'results.json').read_text())
        checkpoint=base/'.cache/model/model.safetensors'
        if not reference['passed'] or sha256(checkpoint)!=reference['checkpoint_sha256'] or \
                sha256(directory/'model_vectors.npz')!=reference['vectors_sha256']:
            raise ValueError('Stale full-model reference')
        for p,h in reference['sources'].items():
            if sha256(base/p)!=h: raise ValueError('Reference source changed')
        table=Checkpoint(checkpoint).raw('model.embed_tokens.weight')
        with np.load(directory/'model_vectors.npz') as data:
            for pos,x in enumerate(data['final_norm.streamed'][0]):
                first=[0,11,358,2268,128252][pos]
                add(first,x,np.array(table[first:first+4],dtype=np.uint16)); model_commands+=1
        provenance=dict(reference_sha256=reference['vectors_sha256'],checkpoint_sha256=reference['checkpoint_sha256'])
    for first,n in [(0,0),(128256,1),(128255,2),(0,128257),(0xffffffff,2),(1,0xffffffff)]:
        cases.append((first,n,1,0xffffffff,0,0,0,None,None,None))
    def write_vector(f,x):
        for beat in x.reshape(-1,8): f.write(f'{int.from_bytes(beat.astype("<u2").tobytes(),"little"):032x}\n')
    with (out/'vectors.txt').open('w') as f:
        f.write(f'{len(cases)}\n')
        for first,n,errors,winner,best,hbad,wbad,x,w,logits in cases:
            f.write(f'{first:08x} {n} {errors} {winner:08x} {best:04x} {hbad} {wbad}\n')
            if errors&1: continue
            write_vector(f,x)
            for row,value in zip(w,logits): f.write(f'{value:04x}\n'); write_vector(f,row)
    sources=['rtl/bitnet_model_pkg.sv','rtl/lm_head_round.sv','rtl/lm_head_dot.sv','rtl/lm_head_stream_dot.sv','rtl/lm_head_engine.sv',
             'tests/lm_head_engine_tb.sv','tools/sim_lm_head_engine.py','tools/lm_head_audit.py']
    hashes={p:sha256(ROOT/p) for p in sources}; match=None
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources[:6]]],
                    ['xelab','lm_head_engine_tb','-s','head_engine_sim','--timescale','1ns/1ps'],
                    ['xsim','head_engine_sim','-runall']]:
        r=subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0],*command[1:]],cwd=out,
                         stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(r.stdout,end='',flush=True)
        if r.returncode or 'Fatal:' in r.stdout or 'FATAL' in r.stdout: raise SystemExit('Engine simulation failed')
        if command[0]=='xsim': match=re.search(r'PASS: (\d+) cached LM-head engine commands',r.stdout)
    if not match or int(match[1])!=len(cases) or any(sha256(ROOT/p)!=h for p,h in hashes.items()):
        raise SystemExit('Incomplete simulation or source drift')
    result=dict(passed=True,commands=len(cases),model_commands=model_commands,
                logit_rows=sum(c[1] for c in cases if not c[2]&1),sources=hashes,provenance=provenance,
                vectors_sha256=sha256(out/'vectors.txt'),
                scope='Cached hidden vector, contiguous weight stream, exact logits and lowest-index argmax; '
                      'sampled ranges, stalls, markers, faults, descriptor boundaries and reset. No AXI or full vocabulary execution.')
    (out/'results.json').write_text(json.dumps(result,indent=2)+'\n')


if __name__=='__main__': main()
