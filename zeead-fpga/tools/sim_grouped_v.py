"""Validate exact grouped weighted-V outputs and one shared V input stream."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.numerical import bf16_bits
from tools.weighted_v_contract import weighted_sum


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference-root',type=Path,required=True)
    parser.add_argument('--weighted-dimensions',type=int,choices=(4,8),default=4)
    args=parser.parse_args();reference=args.reference_root/'build/reference/layer0_norm'
    receipt=json.loads((reference/'results.json').read_text())
    if not receipt['passed'] or sha256(reference/'layer_vectors.npz')!=receipt['vectors_sha256']:raise ValueError('Stale reference')
    with np.load(reference/'layer_vectors.npz') as trace:
        real_p=trace['attention_probabilities'][0].copy()
        real_v=trace['self_attn.v_proj.output'][0].reshape(5,5,128).transpose(1,0,2).copy()
        real_y=trace['self_attn.attn_sub_norm.input'][0].reshape(5,20,128).copy()
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/attention_weighted_v.sv','rtl/attention_group_v.sv','tests/attention_group_v_tb.sv']
    tracked=sources+['tools/sim_grouped_v.py','tools/weighted_v_contract.py','tools/numerical.py']
    hashes={p:sha256(ROOT/p) for p in tracked}
    for group in (2,4):
        rng=np.random.default_rng(24256);cases=[]
        for n in (1,2,3,5,17,128,511,512,513,1024,4096):
            p=bf16_bits(rng.uniform(0,1/n,size=(group,n)).astype(np.float32));v=bf16_bits(rng.normal(size=(n,128)).astype(np.float32))
            cases.append((p,v,0,'synthetic',None))
        for flag in (1,2):cases.append((np.full((group,5),0x3e80,dtype=np.uint16),np.full((5,128),0x3f80,dtype=np.uint16),flag,'marker',None))
        for operand in ('p','v'):
            p=np.full((group,2),0x3f00,dtype=np.uint16);v=np.full((2,128),0x3f80,dtype=np.uint16)
            if operand=='p':p[-1,-1]=0x7fc1
            else:v[-1,7]=0x7fc1
            cases.append((p,v,0,'nonfinite',None))
        for kv in range(5):
            for first in range(kv*4,kv*4+4,group):
                for pos in (0,4):
                    cases.append((real_p[first:first+group,pos],real_v[kv],0,'checkpoint',real_y[pos,first:first+group]))
        out=ROOT/'build'/(f'grouped-v-{group}'+('-wv8' if args.weighted_dimensions==8 else ''));out.mkdir(parents=True,exist_ok=True);(out/'results.json').unlink(missing_ok=True);meta=[]
        with (out/'vectors.txt').open('w') as f:
            f.write(f'{len(cases)}\n')
            for probabilities,values,flags,kind,oracle in cases:
                outputs=[];bad=False
                for p in probabilities:
                    y,err=weighted_sum(p,values);outputs.append(y);bad|=err
                outputs=np.array(outputs)
                if oracle is not None and not np.array_equal(outputs,oracle):raise ValueError('Checkpoint oracle mismatch')
                errors=(2 if flags else 0)|(4 if bad else 0)
                f.write(f'{len(values)} 0 {flags} {errors}\n')
                for p in probabilities.T.flat:f.write(f'{int(p):04x}\n')
                for data in (values,outputs):
                    for beat in data.reshape(-1,8):f.write(f'{int.from_bytes(beat.astype("<u2").tobytes(),"little"):032x}\n')
                meta.append(dict(tokens=len(values),kind=kind,errors=errors))
        fixture_hash=sha256(out/'vectors.txt');logs=[]
        for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources]],['xelab','attention_group_v_tb','-generic_top',f'HEADS={group}','-generic_top',f'WEIGHTED_DIMENSIONS={args.weighted_dimensions}','-s','group_sim'],['xsim','group_sim','-runall']]:
            result=subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0],*command[1:]],cwd=out,capture_output=True,text=True)
            log=result.stdout+result.stderr;logs.append(log);print(log,end='',flush=True);(out/'run.log').write_text(''.join(logs))
            if result.returncode or 'Fatal:' in log or 'FATAL' in log:raise RuntimeError(f'{command[0]} failed')
            if command[0]=='xsim' and f'PASS: {len(cases)} grouped V commands at {group} heads' not in log:raise RuntimeError('Incomplete simulation')
        if any(sha256(ROOT/p)!=h for p,h in hashes.items()) or sha256(out/'vectors.txt')!=fixture_hash:raise ValueError('Source/fixture drift')
        profiles=[dict(zip(['case','heads','tokens','cycles','probabilities','v_beats','output_beats'],map(int,m))) for m in re.findall(r'PROFILE case=(\d+) heads=(\d+) tokens=(\d+) cycles=(\d+) probabilities=(\d+) v_beats=(\d+) output_beats=(\d+)',''.join(logs))]
        if len(profiles)!=len(cases):raise ValueError('Missing profiles')
        (out/'results.json').write_text(json.dumps(dict(passed=True,heads=group,commands=len(cases),records=meta,profiles=profiles,sources=hashes,fixture_sha256=fixture_hash,reference_sha256=receipt['vectors_sha256'],scope='Grouped weighted-V outputs and shared input stream only; no grouped softmax integration, AXI DDR, routed timing or chatbot speedup.'),indent=2)+'\n')


if __name__=='__main__':main()
