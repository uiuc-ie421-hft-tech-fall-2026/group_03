"""Verify eight-lane exact BF16 head products, accumulation and rounding."""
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
    out=ROOT/'build/lm_head_dot_sim'; out.mkdir(parents=True,exist_ok=True)
    (out/'results.json').unlink(missing_ok=True)
    cases=[]
    def add(x,w,errors=0,corrupt=0,length=None):
        n=len(x) if length is None else length
        value=0x7fc0 if errors else exact_dot(x,w)[0]
        cases.append((n,errors,value,corrupt,np.asarray(x,dtype=np.uint16),np.asarray(w,dtype=np.uint16)))
    rng=np.random.default_rng(3152560)
    for n in [8,16,24,40,128,640,2560]:
        for trial in range(12):
            x=rng.integers(0,0xff00,n,dtype=np.uint16)
            x=np.where((x&0x7f80)==0x7f80,0,x).astype(np.uint16)
            w=((rng.integers(97,131,n,dtype=np.uint16)<<7) |
                rng.integers(0,128,n,dtype=np.uint16) |
                (rng.integers(0,2,n,dtype=np.uint16)<<15))
            add(x,w)
        unit=np.full(n,0x3f80,dtype=np.uint16)
        for x in [np.zeros(n,dtype=np.uint16),np.full(n,0x7f7f,dtype=np.uint16),
                  np.full(n,1,dtype=np.uint16),np.tile([0x7f7f,0xff7f],n//2).astype(np.uint16)]:
            add(x,unit)
        add(np.full(n,0x7f7f,dtype=np.uint16),np.full(n,0x8000,dtype=np.uint16))
        for sign in [0,0x8000]:
            add(np.full(n,0x7f7f|sign,dtype=np.uint16),np.full(n,0x417f,dtype=np.uint16))
        add(unit,unit,errors=2,corrupt=1)
    for a,b in [(0x7f80,0x3f80),(0x7fc0,0),(0x3f80,0x7f80),
                (0x3f80,96<<7),(0x3f80,131<<7),(0x3f80,1)]:
        x=np.full(2560,0x3f80,dtype=np.uint16); w=x.copy(); x[-1]=a; w[-1]=b
        add(x,w,errors=4)
    for n in [0,12,2568,65535]: add(np.zeros(8,dtype=np.uint16),np.zeros(8,dtype=np.uint16),errors=1,length=n)
    provenance={}; model_cases=0
    if args.reference_root:
        base=args.reference_root.resolve()
        checkpoint=base/'.cache/model/model.safetensors'
        reference=base/'build/reference/full_model'
        record=json.loads((reference/'results.json').read_text())
        if not record['passed'] or sha256(checkpoint)!=record['checkpoint_sha256'] or \
                sha256(reference/'model_vectors.npz')!=record['vectors_sha256']:
            raise ValueError('Stale model reference')
        for p,h in record['sources'].items():
            if sha256(base/p)!=h: raise ValueError('Changed CPU reference source')
        table=Checkpoint(checkpoint).raw('model.embed_tokens.weight')
        paths=[reference/'model_vectors.npz',base/'build/lm_head_decode_audit/vectors.npz']
        decode=json.loads((paths[1].parent/'results.json').read_text())
        if not decode['all_choices_match'] or sha256(paths[1])!=decode['vectors_sha256']:
            raise ValueError('Stale autoregressive audit')
        for path in paths:
            provenance[str(path.relative_to(base))]=sha256(path)
            with np.load(path) as data:
                hidden=data['hidden'] if 'hidden' in data else data['final_norm.streamed'][0]
                logits=data['cpu_logits'] if 'cpu_logits' in data else data['logits.streamed'][0]
                for x,y in zip(hidden,logits):
                    f=bf16_float(y)
                    selected=np.unique(np.concatenate([np.argsort(-f,kind='stable')[:8],
                        np.argsort(np.abs(f),kind='stable')[:8],np.linspace(0,len(table)-1,16,dtype=int)]))
                    for row in selected:
                        add(x,np.array(table[row],dtype=np.uint16)); model_cases+=1
        provenance['checkpoint_sha256']=record['checkpoint_sha256']
    with (out/'vectors.txt').open('w') as f:
        f.write(f'{len(cases)}\n')
        for n,errors,value,corrupt,x,w in cases:
            f.write(f'{n} {errors} {value:04x} {corrupt}\n')
            if errors&1: continue
            for a,b in zip(x.reshape(-1,8),w.reshape(-1,8)):
                f.write(f'{int.from_bytes(a.astype("<u2").tobytes(),"little"):032x} '
                        f'{int.from_bytes(b.astype("<u2").tobytes(),"little"):032x}\n')
    sources=['rtl/lm_head_round.sv','rtl/lm_head_dot.sv','tests/lm_head_dot_tb.sv',
             'tools/sim_lm_head_dot.py','tools/lm_head_audit.py']
    hashes={p:sha256(ROOT/p) for p in sources}; match=None
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources[:3]]],
                    ['xelab','lm_head_dot_tb','-s','head_dot_sim'],['xsim','head_dot_sim','-runall']]:
        r=subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0],*command[1:]],cwd=out,
                         stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(r.stdout,end='',flush=True)
        if r.returncode or 'Fatal:' in r.stdout or 'FATAL' in r.stdout: raise SystemExit('Dot simulation failed')
        if command[0]=='xsim': match=re.search(r'PASS: (\d+) exact LM-head dots; no-stall 2560-element command (\d+) cycles',r.stdout)
    if not match or int(match[1])!=len(cases) or any(sha256(ROOT/p)!=h for p,h in hashes.items()):
        raise SystemExit('Incomplete simulation or source drift')
    result=dict(passed=True,commands=len(cases),model_cases=model_cases,full_row_cycles=int(match[2]),
                sources=hashes,provenance=provenance,vectors_sha256=sha256(out/'vectors.txt'),
                scope='Eight-lane exact dot arithmetic and command/stream/reset checks; sampled model rows '
                      'and finite-range synthetic inputs. No DDR, whole-vocabulary sequencing or deployment.')
    (out/'results.json').write_text(json.dumps(result,indent=2)+'\n')


if __name__=='__main__': main()
