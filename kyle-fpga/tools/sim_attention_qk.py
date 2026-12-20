"""Exercise query reuse, cached K streaming, and causal score framing in RTL."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
import torch
from tools.attention_reference import rotate
from tools.qk_contract import qk_sum
from tools.numerical import bf16_bits, bf16_float, lane_sum
from tools.exp_approximation import approximate
from tools.softmax_contract import normalize_exponentials
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--max-tokens',type=int,default=4096,help='Largest fixture context (1..4096)')
    parser.add_argument('--softmax',action='store_true',help='Test the combined QK/probability engine')
    parser.add_argument('--reference',type=Path,default=ROOT/'build/reference/layer0_norm')
    parser.add_argument('--no-reference',action='store_true',help='Use bounded synthetic cases without a model trace')
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    if not 1 <= args.max_tokens <= 4096: parser.error('--max-tokens must be 1..4096')
    torch.set_num_threads(1)
    rng=np.random.default_rng(4096128)
    cases=[]
    for length,position,flags in [(1,0,0),(5,0,0),(17,8,0),(128,127,0),
                                  (4096,4095,0),(4096,0,0),
                                  (5,4,1),(5,4,2),(5,4,4),(5,4,8),(32,31,0)]:
        if length>args.max_tokens: continue
        q=bf16_bits(rng.normal(size=128).astype(np.float32))
        k=bf16_bits(rng.normal(size=(length,128)).astype(np.float32))
        cases.append((q,k,position,flags,False))
    q=np.full(128,0x3f80,dtype=np.uint16); q[7]=0x7fc1
    cases.append((q,np.full((2,128),0x3f80,dtype=np.uint16),0,0,False))
    q=np.full(128,0x3f80,dtype=np.uint16)
    k=np.full((2,128),0x3f80,dtype=np.uint16); k[1,0]=0x7fc1
    cases.append((q,k,0,0,False)) # A masked non-finite key still raises the QK error.
    source=args.reference/'layer_vectors.npz'
    if not args.no_reference:
        record=json.loads((args.reference/'results.json').read_text())
        if not record['passed'] or sha256(source)!=record['vectors_sha256']:
            raise ValueError('Reference trace provenance mismatch')
        with np.load(source) as trace:
            def heads(name):
                x=trace['self_attn.'+name+'_proj.output'][0]
                return x.reshape(len(x),-1,128).transpose(1,0,2)
            q=rotate(heads('q'),trace['rope_cos'][0],trace['rope_sin'][0])
            k=rotate(heads('k'),trace['rope_cos'][0],trace['rope_sin'][0])
        for h in (0,7,19):
            for position in (0,4): cases.append((q[h,position],k[h//4],position,0,True))
    # Paired rows, odd tails and the weighted-V block boundary must preserve
    # score ordering even when the QK implementation interleaves independent dots.
    for length in (2,3,4,6,7,8,11,12,13,31,511,512,513):
        if length>args.max_tokens: continue
        query=bf16_bits(rng.normal(size=128).astype(np.float32))
        keys=bf16_bits(rng.normal(size=(length,128)).astype(np.float32))
        cases.append((query,keys,length-1,0,False))
    cases=[case for case in cases if len(case[1])<=args.max_tokens]
    out=ROOT/('build/attention_probability_sim' if args.softmax else 'build/attention_qk_sim')
    out.mkdir(parents=True,exist_ok=True)
    commands=[]; q_beats=[]; k_beats=[]; scores=[]; metadata=[]
    def pack(bits):
        return [sum(int(v)<<(16*j) for j,v in enumerate(row)) for row in bits.reshape(-1,8)]
    for q,k,position,flags,checkpoint in cases:
        qf,kf=bf16_float(q),bf16_float(k)
        total,nonfinite=qk_sum(q,k)
        with np.errstate(all='ignore'):
            dot=bf16_bits(total)
            result=bf16_bits(bf16_float(dot)*np.float32(128**-0.5))
        nonfinite|=bool(np.any((result&0x7f80)==0x7f80))
        if checkpoint:
            expected=(torch.from_numpy(qf).to(torch.bfloat16) @
                      torch.from_numpy(kf).to(torch.bfloat16).T)*(128**-0.5)
            if not np.array_equal(result,expected.view(torch.uint16).numpy()):
                raise ValueError('Checkpoint score arithmetic mismatch')
        result[np.arange(len(k))>position]=0xff7f
        if args.softmax:
            logits=bf16_float(result)
            if not np.isfinite(logits).all(): result=np.full(len(k),0x7fc0,dtype=np.uint16)
            else:
                with np.errstate(all='ignore'): shifted=(logits-logits.max()).astype(np.float32)
                exps=np.array([approximate(v)[0] for v in shifted.view(np.uint32)],dtype=np.uint32).view(np.float32)
                result=normalize_exponentials(exps)
                oracle=torch.softmax(torch.from_numpy(logits),dim=-1).to(torch.bfloat16).view(torch.uint16).numpy()
                if not np.array_equal(result,oracle): raise ValueError('Combined probability oracle mismatch')
        errors=(2 if flags else 0)|(4 if nonfinite else 0)
        commands.append(len(k)|(position<<13)|(flags<<26)|(errors<<30))
        q_beats.extend(pack(q)); k_beats.extend(pack(k)); scores.extend(result)
        metadata.append(dict(tokens=len(k),position=position,marker_faults=flags,
                             expected_errors=errors,checkpoint=checkpoint))
    for name,values,width in [('commands',commands,9),('q',q_beats,32),('k',k_beats,32),('scores',scores,4)]:
        (out/(name+'.hex')).write_text(''.join(f'{int(value):0{width}x}\n' for value in values))
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv',
             'rtl/bf16_attention_score.sv','rtl/attention_qk_engine.sv','tests/attention_qk_tb.sv']
    if args.softmax:
        sources[2:2]=['rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv','rtl/fp32_divide.sv',
                      'rtl/softmax_row_engine.sv','rtl/attention_probability_engine.sv']
    for command in [
        ['xvlog','--sv',*(['--define','SOFTMAX_PIPELINE'] if args.softmax else []),*[str(ROOT/p) for p in sources]],
        ['xelab','attention_qk_tb','-s','attention_qk_sim'],
        ['xsim','attention_qk_sim','-runall','-testplusarg',f'CASES={len(cases)}',
         '-testplusarg',f'TOKENS={len(scores)}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=out,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')
    record=dict(passed=True,commands=len(cases),scores=len(scores),records=metadata,
                output_kind='probabilities' if args.softmax else 'scores',
                reference_sha256=None if args.no_reference else sha256(source),
                sources={p:sha256(ROOT/p) for p in sources+['tools/sim_attention_qk.py',
                         'tools/qk_contract.py','tools/sim_exp_negative.py','tools/exp_approximation.py','tools/sleef_exp_contract.py','tools/softmax_contract.py','tools/numerical.py']})
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
