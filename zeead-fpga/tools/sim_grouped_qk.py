"""Validate shared K transfers and exact per-query QK scores for two/four heads."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import numpy as np
from tools.attention_reference import rotate
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.numerical import bf16_bits,bf16_float
from tools.qk_contract import qk_sum


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference-root',type=Path,required=True)
    parser.add_argument('--max-tokens',type=int,default=4096)
    args=parser.parse_args()
    if not 1 <= args.max_tokens <= 4096: parser.error('--max-tokens must be 1..4096')
    reference=args.reference_root/'build/reference/layer0_norm'
    receipt=json.loads((reference/'results.json').read_text())
    if not receipt['passed'] or sha256(reference/'layer_vectors.npz')!=receipt['vectors_sha256']:
        raise ValueError('Stale reference')
    with np.load(reference/'layer_vectors.npz') as trace:
        def heads(name):return trace['self_attn.'+name+'_proj.output'][0].reshape(5,-1,128).transpose(1,0,2)
        real_q=rotate(heads('q'),trace['rope_cos'][0],trace['rope_sin'][0])
        real_k=rotate(heads('k'),trace['rope_cos'][0],trace['rope_sin'][0])
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/attention_qk_engine.sv','rtl/attention_group_qk.sv','tests/attention_group_qk_tb.sv']
    tracked=sources+['tools/sim_grouped_qk.py','tools/qk_contract.py','tools/numerical.py','tools/attention_reference.py']
    hashes={p:sha256(ROOT/p) for p in tracked}
    for group in (2,4):
        rng=np.random.default_rng(24096);cases=[]
        for n in (1,2,3,5,6,7,8,11,12,13,17,31,32,128,511,512,513,4096):
            if n>args.max_tokens: continue
            q=bf16_bits(rng.normal(size=(group,128)).astype(np.float32));k=bf16_bits(rng.normal(size=(n,128)).astype(np.float32))
            cases.append((q,k,n-1,0,'synthetic'))
            if n in (17,4096):cases.append((q,k,0,0,'causal'))
        for flag in (1,2):
            if args.max_tokens<5: continue
            cases.append((np.full((group,128),0x3f80,dtype=np.uint16),np.full((5,128),0x3f80,dtype=np.uint16),4,flag,'marker'))
        for operand in ('q','k'):
            q=np.full((group,128),0x3f80,dtype=np.uint16);k=np.full((2,128),0x3f80,dtype=np.uint16)
            if operand=='q':q[-1,7]=0x7fc1
            else:k[-1,7]=0x7fc1
            cases.append((q,k,0,0,'nonfinite'))
        for kv in range(5):
            if args.max_tokens<5: continue
            for first in range(kv*4,kv*4+4,group):
                for pos in (0,4):cases.append((real_q[first:first+group,pos],real_k[kv],pos,0,'checkpoint'))
        out=ROOT/f'build/grouped-qk-{group}';out.mkdir(parents=True,exist_ok=True)
        (out/'results.json').unlink(missing_ok=True);meta=[]
        with (out/'vectors.txt').open('w') as f:
            f.write(f'{len(cases)}\n')
            for q,k,pos,flags,kind in cases:
                scores=[];bad=False
                for query in q:
                    total,err=qk_sum(query,k)
                    with np.errstate(all='ignore'):
                        values=bf16_bits(bf16_float(bf16_bits(total))*np.float32(128**-0.5))
                    bad|=err or bool(np.any((values&0x7f80)==0x7f80));values[np.arange(len(k))>pos]=0xff7f;scores.append(values)
                errors=(2 if flags else 0)|(4 if bad else 0)
                f.write(f'{len(k)} {pos} {flags} {errors}\n')
                for data in (q,k):
                    for beat in data.reshape(-1,8):f.write(f'{int.from_bytes(beat.astype("<u2").tobytes(),"little"):032x}\n')
                for score in np.array(scores).T.flat:f.write(f'{int(score):04x}\n')
                meta.append(dict(tokens=len(k),position=pos,kind=kind,errors=errors))
        fixture_hash=sha256(out/'vectors.txt');logs=[]
        for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources]],['xelab','attention_group_qk_tb','-generic_top',f'HEADS={group}','-s','group_sim'],['xsim','group_sim','-runall']]:
            result=subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0],*command[1:]],cwd=out,capture_output=True,text=True)
            log=result.stdout+result.stderr;logs.append(log);print(log,end='',flush=True);(out/'run.log').write_text(''.join(logs))
            if result.returncode or 'Fatal:' in log or 'FATAL' in log:raise RuntimeError(f'{command[0]} failed')
            if command[0]=='xsim' and f'PASS: {len(cases)} grouped QK commands at {group} heads' not in log:raise RuntimeError('Incomplete simulation')
        if any(sha256(ROOT/p)!=h for p,h in hashes.items()) or sha256(out/'vectors.txt')!=fixture_hash:raise ValueError('Source/fixture drift')
        profiles=[dict(zip(['case','heads','tokens','cycles','q_beats','k_beats','scores'],map(int,m))) for m in re.findall(r'PROFILE case=(\d+) heads=(\d+) tokens=(\d+) cycles=(\d+) q_beats=(\d+) k_beats=(\d+) scores=(\d+)',''.join(logs))]
        if len(profiles)!=len(cases):raise ValueError('Missing profiles')
        (out/'results.json').write_text(json.dumps(dict(passed=True,heads=group,commands=len(cases),records=meta,profiles=profiles,sources=hashes,fixture_sha256=fixture_hash,reference_sha256=receipt['vectors_sha256'],scope='Grouped QK scores and input stream reuse only; no softmax, weighted V, AXI DDR, routed timing or chatbot speedup.'),indent=2)+'\n')


if __name__=='__main__':main()
