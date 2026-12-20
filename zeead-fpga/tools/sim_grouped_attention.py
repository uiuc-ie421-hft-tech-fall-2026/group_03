"""Validate complete grouped QK, shared softmax and grouped weighted V."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import numpy as np
from tools.attention_reference import rotate
from tools.exp_approximation import approximate
from tools.softmax_contract import normalize_exponentials
from tools.weighted_v_contract import weighted_sum
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.numerical import bf16_bits,bf16_float
from tools.qk_contract import qk_sum


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference-root',type=Path)
    parser.add_argument('--weighted-dimensions',type=int,choices=(4,8),default=4)
    parser.add_argument('--groups',default='2,4',help='Comma-separated group sizes to run')
    parser.add_argument('--tokens',default='',help='Extra synthetic cases at these comma-separated token counts (decode at a given context)')
    parser.add_argument('--quick',action='store_true',help='Bound synthetic fixtures to 32 tokens, without model trace')
    args=parser.parse_args()
    if not args.quick:
        if args.reference_root is None: parser.error('--reference-root is required without --quick')
        reference=args.reference_root/'build/reference/layer0_norm'
        receipt=json.loads((reference/'results.json').read_text())
        if not receipt['passed'] or sha256(reference/'layer_vectors.npz')!=receipt['vectors_sha256']:raise ValueError('Stale reference')
        with np.load(reference/'layer_vectors.npz') as trace:
            def heads(name):return trace['self_attn.'+name+'_proj.output'][0].reshape(5,-1,128).transpose(1,0,2)
            rq=rotate(heads('q'),trace['rope_cos'][0],trace['rope_sin'][0]);rk=rotate(heads('k'),trace['rope_cos'][0],trace['rope_sin'][0]);rv=heads('v').copy()
            rp=trace['attention_probabilities'][0].copy();ry=trace['self_attn.attn_sub_norm.input'][0].reshape(5,20,128).copy()
    sources=['rtl/'+s+'.sv' for s in ['bitnet_float_pkg','bitnet_fp32_pkg','fp32_fma','fp32_exp_negative','fp32_divide','softmax_row_engine','attention_qk_engine','attention_group_qk','attention_weighted_v','attention_group_v','attention_group_head']]+['tests/attention_group_head_tb.sv']
    tracked=sources+['tools/sim_grouped_attention.py','tools/qk_contract.py','tools/weighted_v_contract.py','tools/softmax_contract.py','tools/exp_approximation.py','tools/sleef_exp_contract.py','tools/numerical.py','tools/attention_reference.py']
    hashes={p:sha256(ROOT/p) for p in tracked}
    for group in map(int,args.groups.split(',')):
        rng=np.random.default_rng(242042);cases=[]
        for n in ((1,2,3,5,17,31,32) if args.quick else (1,2,3,5,17,128,511,512,513,4096)):
            q=bf16_bits(rng.normal(size=(group,128)).astype(np.float32));k=bf16_bits(rng.normal(size=(n,128)).astype(np.float32));v=bf16_bits(rng.normal(size=(n,128)).astype(np.float32))
            cases.append((q,k,v,n-1,0,'synthetic',None,None))
            if n in ((17,32) if args.quick else (17,4096)):cases.append((q,k,v,0,0,'causal',None,None))
        for n in map(int,filter(None,args.tokens.split(','))):
            q=bf16_bits(rng.normal(size=(group,128)).astype(np.float32));k=bf16_bits(rng.normal(size=(n,128)).astype(np.float32));v=bf16_bits(rng.normal(size=(n,128)).astype(np.float32))
            cases.append((q,k,v,n-1,0,'synthetic',None,None))
        for flag in (1,2,3):cases.append((np.full((group,128),0x3f80,dtype=np.uint16),np.full((5,128),0x3f80,dtype=np.uint16),np.full((5,128),0x3f80,dtype=np.uint16),4,flag,'marker',None,None))
        for operand in ('q','k','v'):
            q=np.full((group,128),0x3f80,dtype=np.uint16);k=np.full((2,128),0x3f80,dtype=np.uint16);v=k.copy()
            if operand=='q':q[-1,7]=0x7fc1
            elif operand=='k':k[-1,7]=0x7fc1
            else:v[-1,7]=0x7fc1
            cases.append((q,k,v,0,0,'nonfinite',None,None))
        if not args.quick:
            for kv in range(5):
                for first in range(kv*4,kv*4+4,group):
                    for pos in (0,4):cases.append((rq[first:first+group,pos],rk[kv],rv[kv],pos,0,'checkpoint',rp[first:first+group,pos],ry[pos,first:first+group]))
        out=ROOT/'build'/(f'grouped-attention-{group}'+('-wv8' if args.weighted_dimensions==8 else ''));out.mkdir(parents=True,exist_ok=True);(out/'results.json').unlink(missing_ok=True);meta=[]
        with (out/'vectors.txt').open('w') as f:
            f.write(f'{len(cases)}\n')
            for q,k,v,pos,flags,kind,expected_p,expected_y in cases:
                probabilities=[];outputs=[];bad=False
                for query in q:
                    total,err=qk_sum(query,k);bad|=err
                    with np.errstate(all='ignore'):scores=bf16_bits(bf16_float(bf16_bits(total))*np.float32(128**-0.5))
                    bad|=bool(np.any((scores&0x7f80)==0x7f80));scores[np.arange(len(k))>pos]=0xff7f
                    logits=bf16_float(scores)
                    if not np.isfinite(logits).all():p=np.full(len(k),0x7fc0,dtype=np.uint16)
                    else:
                        shifted=(logits-logits.max()).astype(np.float32)
                        exps=np.array([approximate(value)[0] for value in shifted.view(np.uint32)],dtype=np.uint32).view(np.float32)
                        p=normalize_exponentials(exps)
                    y,err=weighted_sum(p,v);bad|=err;probabilities.append(p);outputs.append(y)
                probabilities=np.array(probabilities);outputs=np.array(outputs)
                if expected_p is not None and (not np.array_equal(probabilities,expected_p) or not np.array_equal(outputs,expected_y)):raise ValueError('Checkpoint arithmetic mismatch')
                errors=(2 if flags else 0)|(4 if bad else 0);f.write(f'{len(k)} {pos} {flags} {errors}\n')
                for data in (q,k,v):
                    for beat in data.reshape(-1,8):f.write(f'{int.from_bytes(beat.astype("<u2").tobytes(),"little"):032x}\n')
                for p in probabilities.T.flat:f.write(f'{int(p):04x}\n')
                for beat in outputs.reshape(-1,8):f.write(f'{int.from_bytes(beat.astype("<u2").tobytes(),"little"):032x}\n')
                meta.append(dict(tokens=len(k),position=pos,kind=kind,errors=errors))
        fixture_hash=sha256(out/'vectors.txt');logs=[]
        for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources]],['xelab','attention_group_head_tb','-generic_top',f'HEADS={group}','-generic_top',f'WEIGHTED_DIMENSIONS={args.weighted_dimensions}','-s','group_sim'],['xsim','group_sim','-runall']]:
            result=subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0],*command[1:]],cwd=out,capture_output=True,text=True)
            log=result.stdout+result.stderr;logs.append(log);print(log,end='',flush=True);(out/'run.log').write_text(''.join(logs))
            if result.returncode or 'Fatal:' in log or 'FATAL' in log:raise RuntimeError(f'{command[0]} failed')
            if command[0]=='xsim' and f'PASS: {len(cases)} grouped attention commands at {group} heads' not in log:raise RuntimeError('Incomplete simulation')
        if any(sha256(ROOT/p)!=h for p,h in hashes.items()) or sha256(out/'vectors.txt')!=fixture_hash:raise ValueError('Source/fixture drift')
        profiles=[dict(zip(['case','heads','tokens','cycles','q_beats','k_beats','v_beats','probabilities','output_beats'],map(int,m))) for m in re.findall(r'PROFILE case=(\d+) heads=(\d+) tokens=(\d+) cycles=(\d+) q_beats=(\d+) k_beats=(\d+) v_beats=(\d+) probabilities=(\d+) output_beats=(\d+)',''.join(logs))]
        if len(profiles)!=len(cases):raise ValueError('Missing profiles')
        (out/'results.json').write_text(json.dumps(dict(passed=True,heads=group,commands=len(cases),records=meta,profiles=profiles,sources=hashes,fixture_sha256=fixture_hash,reference_sha256=None if args.quick else receipt['vectors_sha256'],scope='Bounded synthetic grouped attention with at most 32 tokens.' if args.quick else 'Complete grouped attention stream with exact per-query probabilities and BF16 vectors, and one K/V stream per group; no AXI DDR, routed timing, layer or physical chatbot acceptance.'),indent=2)+'\n')


if __name__=='__main__':main()
