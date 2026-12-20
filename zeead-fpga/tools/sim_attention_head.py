"""Verify the complete single-head attention stream and its probability boundary."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
import torch
from tools.attention_reference import rotate
from tools.exp_approximation import approximate
from tools.softmax_contract import normalize_exponentials
from tools.numerical import bf16_bits,bf16_float,lane_sum
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.weighted_v_contract import weighted_sum
from tools.qk_contract import qk_sum


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--generate-only',action='store_true',help='Generate checked fixtures without running XSim')
    parser.add_argument('--weighted-dimensions',type=int,choices=(4,8),default=4)
    parser.add_argument('--output',type=Path,default=ROOT/'build/attention_head_sim')
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args(); torch.set_num_threads(1)
    rng=np.random.default_rng(201284096); cases=[]
    for n,pos,flags in [(1,0,0),(17,8,0),(4096,4095,0),(4096,0,0),
                        *[(5,4,1<<i) for i in range(6)]]:
        q=bf16_bits(rng.normal(size=128)); k=bf16_bits(rng.normal(size=(n,128))); v=bf16_bits(rng.normal(size=(n,128)))
        cases.append((q,k,v,pos,flags,'synthetic',None,None))
    for operand in ('q','k','v'):
        q=np.full(128,0x3f80,dtype=np.uint16); k=np.full((2,128),0x3f80,dtype=np.uint16); v=k.copy()
        if operand=='q':q[7]=0x7fc1
        elif operand=='k':k[1,7]=0x7fc1
        else:v[1,7]=0x7fc1
        cases.append((q,k,v,0,0,'nonfinite',None,None))
    source=ROOT/'build/reference/layer0_norm/layer_vectors.npz'
    receipt=json.loads(source.with_name('results.json').read_text())
    if not receipt['passed'] or sha256(source)!=receipt['vectors_sha256']: raise ValueError('Reference provenance mismatch')
    with np.load(source) as trace:
        def heads(name):return trace['self_attn.'+name+'_proj.output'][0].reshape(5,-1,128).transpose(1,0,2)
        q=rotate(heads('q'),trace['rope_cos'][0],trace['rope_sin'][0])
        k=rotate(heads('k'),trace['rope_cos'][0],trace['rope_sin'][0]); v=heads('v')
        expected=trace['self_attn.attn_sub_norm.input'][0].reshape(5,20,128)
        probabilities=trace['attention_probabilities'][0]
        for h in range(20):
            for t in range(5):cases.append((q[h,t],k[h//4],v[h//4],t,0,'checkpoint',probabilities[h,t],expected[t,h]))
        # A real append-only cache contains only the processed prefix. Compare
        # that shorter descriptor against the same causally masked full trace.
        for h in range(20):
            for t in range(5):
                cases.append((q[h,t],k[h//4,:t+1],v[h//4,:t+1],t,0,
                              'checkpoint_prefix',probabilities[h,t,:t+1],expected[t,h]))
    captured_case=ROOT/'docs/results/context-kv-2026-09-12/weighted-v-case.npz'
    with np.load(captured_case) as data:
        for h in range(20):
            cases.append((data['q'][h,0],data['k'][h//4],data['v'][h//4],15,0,
                          'checkpoint_regression',data['probabilities'][h,0],data['cpu'][h,0]))
    for layer in (28,3):
        regression=ROOT/f'docs/results/softmax-normalization-2026-09-12/layer{layer}-attention.npz'
        with np.load(regression) as data:
            for h in range(20):
                cases.append((data['q'][h,0],data['k'][h//4],data['v'][h//4],data['k'].shape[1]-1,0,
                              'checkpoint_softmax_regression',data['probabilities'][h,0],data['cpu'][h,0]))
    capture_dir=ROOT/'docs/results/qk-sleef-2026-09-12/attention_trace_qk_final'
    capture_report=json.loads((capture_dir/'results.json').read_text())
    captured_sources={}
    for item in capture_report['failures']:
        path=capture_dir/'failures'/Path(item['file']).name
        if sha256(path)!=item['sha256']:
            raise ValueError('Captured SLEEF failure changed')
        captured_sources[str(path.relative_to(ROOT))]=item['sha256']
        with np.load(path) as data:
            for h in range(20):
                cases.append((data['q'][h,0],data['k'][h//4],data['v'][h//4],data['k'].shape[1]-1,0,
                              'checkpoint_sleef_regression',data['cpu_probabilities'][h,0],data['cpu_output'][h,0]))
    # Physical-DMA-compatible pairs and odd tails around the 512-token
    # weighted-V block boundary, appended to preserve existing fixture IDs.
    for n in (2,3,4,7,511,512,513):
        q=bf16_bits(rng.normal(size=128))
        k=bf16_bits(rng.normal(size=(n,128)))
        v=bf16_bits(rng.normal(size=(n,128)))
        cases.append((q,k,v,n-1,0,'synthetic',None,None))
    out=args.output.resolve(); out.mkdir(parents=True,exist_ok=True)
    records=[]; tokens=0; checkpoint_mismatches=0
    def packed(bits):return ''.join(f'{sum(int(v)<<(16*j) for j,v in enumerate(row)):032x}\n' for row in bits.reshape(-1,8))
    with (out/'commands.hex').open('w') as cf,(out/'q.hex').open('w') as qfile,\
         (out/'k.hex').open('w') as kfile,(out/'v.hex').open('w') as vfile,\
         (out/'probabilities.hex').open('w') as pfile,(out/'outputs.hex').open('w') as yfile:
        for q,k,v,pos,flags,kind,p_expected,y_expected in cases:
            qf,kf,vf=bf16_float(q),bf16_float(k),bf16_float(v)
            bad=not np.isfinite(qf).all() or not np.isfinite(kf).all() or not np.isfinite(vf).all()
            total,qk_bad=qk_sum(q,k); bad|=qk_bad
            with np.errstate(all='ignore'):
                dot=bf16_bits(total); scores=bf16_bits(bf16_float(dot)*np.float32(128**-0.5))
                bad|=bool(np.any((scores&0x7f80)==0x7f80))
                scores[np.arange(len(k))>pos]=0xff7f
                x=bf16_float(scores)
                if not np.isfinite(x).all():p=np.full(len(k),0x7fc0,dtype=np.uint16)
                else:
                    shifted=(x-x.max()).astype(np.float32)
                    exps=np.array([approximate(a)[0] for a in shifted.view(np.uint32)],dtype=np.uint32).view(np.float32)
                    p=normalize_exponentials(exps)
                y,weighted_bad=weighted_sum(p,v); bad|=weighted_bad
            if kind.startswith('checkpoint'):
                mismatch=int(np.count_nonzero(y!=y_expected))+int(np.count_nonzero(p!=p_expected))
                checkpoint_mismatches+=mismatch
            else:mismatch=None
            cpu_differences=None
            if kind=='synthetic':
                tensor=lambda a:torch.from_numpy(a.copy()).to(torch.bfloat16)
                cpu_scores=(tensor(qf)[None]@tensor(kf).T)*(128**-0.5)
                cpu_scores[:,pos+1:]=bf16_float(np.uint16(0xff7f)).item()
                cpu_p=torch.softmax(cpu_scores,dim=-1,dtype=torch.float32).to(torch.bfloat16)
                cpu_y=(cpu_p@tensor(vf)).view(torch.uint16).numpy()[0]
                cpu_differences=int(np.count_nonzero(y!=cpu_y))
            error=(2 if flags else 0)|(4 if bad else 0)
            cf.write(f'{len(k)|(pos<<13)|(flags<<26)|(error<<32):09x}\n')
            qfile.write(packed(q)); kfile.write(packed(k)); vfile.write(packed(v)); yfile.write(packed(y))
            pfile.write(''.join(f'{int(a):04x}\n' for a in p))
            records.append(dict(tokens=len(k),position=pos,kind=kind,marker_fault=flags,expected_errors=error,
                                checkpoint_mismatches=mismatch,synthetic_cpu_output_mismatches=cpu_differences))
            tokens+=len(k)
    if checkpoint_mismatches: raise ValueError('Complete attention differs from captured checkpoint')
    fixture_record=dict(captured_sources=captured_sources,commands=len(cases),probabilities=tokens,records=records,
                        reference_sha256=sha256(source),checkpoint_mismatches=checkpoint_mismatches,
                        files={name:sha256(out/name) for name in ['commands.hex','q.hex','k.hex','v.hex','probabilities.hex','outputs.hex']})
    (out/'fixtures.json').write_text(json.dumps(fixture_record,indent=2)+'\n')
    if args.generate_only:
        print(f'PASS: generated {len(cases)} checked attention-head fixtures')
        return
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv',
             'rtl/fp32_divide.sv','rtl/bf16_attention_score.sv','rtl/attention_qk_engine.sv','rtl/softmax_row_engine.sv',
             'rtl/attention_probability_engine.sv','rtl/attention_weighted_v.sv','rtl/attention_head_engine.sv','tests/attention_head_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],
        ['xelab','attention_head_tb','-generic_top',f'WEIGHTED_DIMENSIONS={args.weighted_dimensions}','-s','attention_head_sim'],
        ['xsim','attention_head_sim','-runall','-testplusarg',f'CASES={len(cases)}','-testplusarg',f'TOKENS={tokens}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=out,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout: raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise SystemExit('Simulation did not complete')
    phase_path=out/'phase-profile.jsonl'
    phases=[json.loads(line) for line in phase_path.read_text().splitlines()]
    if len(phases)!=len(records) or any(
        p['case']!=i or p['tokens']!=r['tokens'] or p['position']!=r['position'] or
        p['weighted_dimensions_per_issue'] != args.weighted_dimensions or
        p['weighted_issue_cycles']*p['weighted_dimensions_per_issue']!=128*r['tokens'] or
        not 0<p['last_score_cycle']<p['first_probability_cycle']<p['observed_cycles']
        for i,(p,r) in enumerate(zip(phases,records))):
        raise ValueError('Attention phase profile does not match completed fixtures')
    record=dict(captured_sources=captured_sources,passed=True,weighted_dimensions=args.weighted_dimensions,commands=len(cases),probabilities=tokens,output_elements=len(cases)*128,
                phase_profile_sha256=sha256(phase_path),
                phase_profile_scope='Simulation active-driver window with randomized stream stalls; overlapping counters, not physical DDR or full-model utilization',
                checkpoint_mismatches=checkpoint_mismatches,records=records,reference_sha256=sha256(source),
                scope='Single-head QK/softmax/weighted-V streams; no DDR or multi-head sequencing',
                sources={p:sha256(ROOT/p) for p in sources+['tools/sim_attention_head.py','tools/sim_exp_negative.py','tools/exp_approximation.py','tools/sleef_exp_contract.py','tools/softmax_contract.py',
                         'tools/numerical.py','tools/qk_contract.py','tools/attention_reference.py','tools/weighted_v_contract.py']})
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
