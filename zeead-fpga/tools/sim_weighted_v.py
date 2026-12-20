"""Verify weighted-V RTL against the block/pair contract and independent CPU cases."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
import torch
from tools.numerical import bf16_bits,bf16_float
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.weighted_v_contract import weighted_sum


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args(); torch.set_num_threads(1)
    rng=np.random.default_rng(1284095); cases=[]
    for n,flags in [(1,0),(2,0),(17,0),(129,0),(4095,0),(5,1),(5,2),(5,4),(5,8)]:
        p=bf16_bits(np.full(n,1/n,dtype=np.float32)); v=bf16_bits(rng.normal(size=(n,128)))
        cases.append((p,v,flags,'synthetic',None))
    for bad in (0x7f80,0x7fc1):
        p=np.array([0x3f80,bad],dtype=np.uint16); v=np.full((2,128),0x3f80,dtype=np.uint16)
        cases.append((p,v,0,'nonfinite',None))
    v=np.full((2,128),0x3f80,dtype=np.uint16)
    v[1,[7,63,127]]=[0x7f80,0x7fc1,0xff80]
    cases.append((np.array([0x3f80,0],dtype=np.uint16),v,0,'zero_times_nonfinite',None))
    cases.append((np.array([0x3f00,0x3f01],dtype=np.uint16),
                  np.full((2,128),0x7f7f,dtype=np.uint16),0,'bf16_output_overflow',None))
    cases.append((np.zeros(2,dtype=np.uint16),np.full((2,128),0x8000,dtype=np.uint16),0,'signed_zero',None))
    boundary_rng=np.random.default_rng(512513)
    for n in (511,512,513,1023,1024,1025):
        cases.append((bf16_bits(np.full(n,1/n,dtype=np.float32)),
                      bf16_bits(boundary_rng.normal(size=(n,128))),0,'block_boundary',None))
    captured_case=ROOT/'docs/results/context-kv-2026-09-12/weighted-v-case.npz'
    with np.load(captured_case) as trace:
        for h in range(20):
            cases.append((trace['probabilities'][h,0],trace['v'][h//4],0,'regression',trace['cpu'][h,0]))
    source=ROOT/'build/reference/layer0_norm/layer_vectors.npz'
    receipt=json.loads(source.with_name('results.json').read_text())
    if not receipt['passed'] or sha256(source)!=receipt['vectors_sha256']:
        raise ValueError('Checkpoint provenance mismatch')
    with np.load(source) as trace:
        p=trace['attention_probabilities'][0]
        v=trace['self_attn.v_proj.output'][0].reshape(5,5,128).transpose(1,0,2)
        expected=trace['self_attn.attn_sub_norm.input'][0].reshape(5,20,128)
        for h in range(20):
            for t in range(5): cases.append((p[h,t],v[h//4],0,'checkpoint',expected[t,h]))
    rng=np.random.default_rng(409620)
    for n in (128,512,4096):
        q=bf16_bits(rng.normal(size=(20,1,128))); k=bf16_bits(rng.normal(size=(5,n,128)))
        v=bf16_bits(rng.normal(size=(5,n,128)))
        tensor=lambda a: torch.from_numpy(bf16_float(a)).to(torch.bfloat16)
        scores=(tensor(q)@tensor(np.repeat(k,4,axis=0)).transpose(-1,-2))*(128**-0.5)
        p=torch.softmax(scores,dim=-1,dtype=torch.float32).to(torch.bfloat16)
        expected=(p@tensor(np.repeat(v,4,axis=0))).view(torch.uint16).numpy()
        for h in range(20): cases.append((p.view(torch.uint16).numpy()[h,0],v[h//4],0,'decode',expected[h,0]))
    for bank in range(4):
        values=np.full((2,128),0x3f80,dtype=np.uint16)
        values[1,bank]=0x7fc1
        cases.append((np.array([0x3f80,0],dtype=np.uint16),values,0,'bank_nonfinite',None))
    out=ROOT/'build/weighted_v_sim'; out.mkdir(parents=True,exist_ok=True)
    records=[]; total_tokens=0; checkpoint_mismatches=0
    def beats(bits):
        return ''.join(f'{sum(int(x)<<(16*j) for j,x in enumerate(row)):032x}\n' for row in bits.reshape(-1,8))
    with (out/'commands.hex').open('w') as commands,(out/'p.hex').open('w') as pf,\
         (out/'v.hex').open('w') as vf,(out/'outputs.hex').open('w') as yf:
        for p,v,flags,kind,oracle in cases:
            output,nonfinite=weighted_sum(p,v)
            mismatches=None if oracle is None else int(np.count_nonzero(output!=oracle))
            if kind in ('checkpoint','regression'): checkpoint_mismatches+=mismatches
            errors=(2 if flags else 0)|(4 if nonfinite else 0)
            commands.write(f'{len(p)|(flags<<13)|(errors<<17):05x}\n')
            pf.write(''.join(f'{int(x):04x}\n' for x in p)); vf.write(beats(v)); yf.write(beats(output))
            records.append(dict(tokens=len(p),kind=kind,marker_fault=flags,expected_errors=errors,
                                cpu_bit_mismatches=mismatches,
                                cpu_max_abs=None if oracle is None else float(np.max(np.abs(bf16_float(output)-bf16_float(oracle))))))
            total_tokens+=len(p)
    if checkpoint_mismatches: raise ValueError('Weighted-V differs from the required checkpoint trace')
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/attention_weighted_v.sv','tests/weighted_v_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],
        ['xelab','weighted_v_tb','-s','weighted_v_sim'],
        ['xsim','weighted_v_sim','-runall','-testplusarg',f'CASES={len(cases)}','-testplusarg',f'TOKENS={total_tokens}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=out,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout: raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise SystemExit('Simulation did not complete')
    decode_mismatches=sum(r['cpu_bit_mismatches'] for r in records if r['kind']=='decode')
    record=dict(passed=decode_mismatches==0,scope='RTL vs reversed-pair FP32 blocks; unchanged captured and CPU expectations',
                cpu_decode_exact=decode_mismatches==0,cpu_decode_bit_mismatches=decode_mismatches,
                commands=len(cases),tokens=total_tokens,outputs=len(cases)*128,checkpoint_mismatches=checkpoint_mismatches,
                records=records,reference_sha256=sha256(source),torch=torch.__version__,
                sources={p:sha256(ROOT/p) for p in sources+['tools/sim_weighted_v.py','tools/numerical.py','tools/weighted_v_contract.py']})
    record['captured_case_sha256']=sha256(captured_case)
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')
    if decode_mismatches: raise SystemExit('CPU weighted-V contract mismatch')


if __name__=='__main__': main()
