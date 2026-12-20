"""Verify resident LM-head AXI reads, optional packed logits and fault draining."""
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
from tools.numerical import bf16_bits,bf16_float


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference-root',type=Path)
    args=parser.parse_args()
    out=ROOT/'build/lm_head_parallel_dma_sim'; out.mkdir(parents=True,exist_ok=True)
    (out/'results.json').unlink(missing_ok=True)
    cases=[]; rng=np.random.default_rng(128256)
    def add(first,x,w,capture=1,inplace=0,fault=0,target=0):
        logits=[]; error=2 if fault in [1,3,4,5] else 4 if fault==2 else 0
        for row in w:
            ae=(x>>7)&255; be=(row>>7)&255
            bad=np.any(ae==255) or np.any(((row&0x7fff)!=0)&((be<97)|(be>130)))
            if bad: error|=8
            logits.append(0x7fc0 if bad else exact_dot(x,row)[0])
        winner=int(np.argmax(bf16_float(np.array(logits,dtype=np.uint16)))) if not error else 0
        cases.append((first,x,w,capture,inplace,fault,target,error,0xffffffff if error else first+winner,
                      0 if error else logits[winner],logits))
    for n in [1,7,8,9,16,17,19,25,33]:
        x=bf16_bits(rng.uniform(-3,3,2560).astype(np.float32))
        w=((rng.integers(115,129,(n,2560),dtype=np.uint16)<<7) |
           rng.integers(0,128,(n,2560),dtype=np.uint16) |
           (rng.integers(0,2,(n,2560),dtype=np.uint16)<<15))
        add(0,x,w); add(0,x,w,capture=0); add(0,x,w,inplace=1)
    unit=np.full(2560,0x3f80,dtype=np.uint16); weights=np.tile(unit,(9,1))
    for fault in [1,2,3]:
        for target in [0,1]:
            add(0,unit,weights,fault=fault,target=target)
            add(0,unit,weights,capture=0)
    bad=weights.copy(); bad[0,-1]=0x7fc0; add(0,unit,bad)
    bad=weights.copy(); bad[-1,-1]=0x7fc0; add(0,unit,bad)
    add(128255,unit,weights[:1])
    provenance={}; model_cases=0
    if args.reference_root:
        base=args.reference_root.resolve(); directory=base/'build/reference/full_model'
        r=json.loads((directory/'results.json').read_text()); checkpoint=base/'.cache/model/model.safetensors'
        if not r['passed'] or sha256(checkpoint)!=r['checkpoint_sha256'] or sha256(directory/'model_vectors.npz')!=r['vectors_sha256']:
            raise ValueError('Stale reference')
        for p,h in r['sources'].items():
            if sha256(base/p)!=h: raise ValueError('Changed reference source')
        table=Checkpoint(checkpoint).raw('model.embed_tokens.weight')
        with np.load(directory/'model_vectors.npz') as data:
            for pos,x in enumerate(data['final_norm.streamed'][0]):
                first=[0,11,358,2268,128239][pos]
                add(first,x,np.array(table[first:first+17],dtype=np.uint16)); model_cases+=1
        provenance=dict(reference_sha256=r['vectors_sha256'],checkpoint_sha256=r['checkpoint_sha256'])
    def write_vector(f,x):
        for beat in x.reshape(-1,8): f.write(f'{int.from_bytes(beat.astype("<u2").tobytes(),"little"):032x}\n')
    # The queued memory aliases by its low 22 byte-address bits. Ensure the
    # fixture mapping cannot accidentally overlay weights with hidden/output.
    mask=(1<<22)-1; xaddr=(0x859121000+0x10ff0)&mask; yaddr=(0x859121000+0x30ff0)&mask
    with (out/'vectors.txt').open('w') as f:
        f.write(f'{len(cases)}\n')
        for first,x,w,capture,inplace,fault,target,error,winner,best,logits in cases:
            n=len(w); waddr=(0x800000000+4096+first*5120)&mask
            assert waddr+n*5120<=mask+1
            assert not(waddr<xaddr+5120 and xaddr-16<waddr+n*5120)
            assert not(waddr<yaddr+256 and yaddr-16<waddr+n*5120)
            f.write(f'{first:08x} {n} {capture} {inplace} {fault} {target} {error} {winner:08x} {best:04x}\n')
            write_vector(f,x); write_vector(f,w.reshape(-1))
            padded=np.pad(np.array(logits,dtype=np.uint16),(0,(-n)%8))
            write_vector(f,padded)
    rtl=['rtl/bitnet_board_pkg.sv','rtl/bitnet_model_pkg.sv','rtl/bitnet_layer_pkg.sv',
         'rtl/axi_read_stream.sv','rtl/axi_write_stream.sv','rtl/lm_head_round.sv',
         'rtl/lm_head_dot.sv','rtl/lm_head_stream_dot.sv','rtl/lm_head_engine.sv','rtl/lm_head_dma.sv',
         'rtl/lm_head_partition_controller.sv','rtl/lm_head_parallel_dma.sv',
         'tests/axi_test_memory.sv','tests/lm_head_parallel_dma_tb.sv']
    sources=rtl+['tools/sim_lm_head_parallel_dma.py','tools/lm_head_audit.py']
    hashes={p:sha256(ROOT/p) for p in sources}; match=None
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in rtl]],
                    ['xelab','lm_head_parallel_dma_tb','-s','parallel_dma_sim','--timescale','1ns/1ps'],
                    ['xsim','parallel_dma_sim','-runall']]:
        p=subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0],*command[1:]],cwd=out,
                         stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(p.stdout,end='',flush=True)
        if p.returncode or 'Fatal:' in p.stdout or 'FATAL' in p.stdout: raise SystemExit('Parallel DMA simulation failed')
        if command[0]=='xsim': match=re.search(r'PASS: (\d+) parallel LM-head DMA commands',p.stdout)
    if not match or int(match[1])!=len(cases)+11 or any(sha256(ROOT/p)!=h for p,h in hashes.items()):
        raise SystemExit('Incomplete simulation or source drift')
    result=dict(passed=True,commands=int(match[1]),model_cases=model_cases,sources=hashes,provenance=provenance,
                vectors_sha256=sha256(out/'vectors.txt'),scope='Two actual LM-head datapaths with independent '
                'queued AXI memory replicas; exact captured logits and argmax, partition write isolation, '
                'in-place single-child fallback, per-port faults/drain, invalid descriptors and joint reset. '
                'Not public control integration, routed timing or physical parallel-head evidence.')
    (out/'results.json').write_text(json.dumps(result,indent=2)+'\n')


if __name__=='__main__': main()
