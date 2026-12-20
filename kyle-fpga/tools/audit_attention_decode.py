"""Measure long-context attention differences before choosing RTL reductions.

This audit deliberately fails when the candidate is not bit-exact. It does not
relax the fixed-trace contract or claim a software fallback for PL inference.
"""
import argparse
import json
from pathlib import Path
from types import SimpleNamespace
import numpy as np
import torch
from tools.attention_reference import attention
from tools.numerical import bf16_bits,bf16_float,serial_sum
from tools.reference_oracle import definitions
from tools.model_spec import ROOT,config
from tools.fetch_model import sha256
from tools.weighted_v_contract import weighted_sum


def compare(actual,expected):
    a=np.asarray(actual,dtype=np.uint16);b=np.asarray(expected,dtype=np.uint16)
    return dict(elements=a.size,bit_mismatches=int(np.count_nonzero(a!=b)),
                max_abs=float(np.max(np.abs(bf16_float(a)-bf16_float(b)))))


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--lengths',type=int,nargs='+',default=[128,512,4096])
    parser.add_argument('--seed',type=int,default=409620)
    parser.add_argument('--output',type=Path,default=ROOT/'build/reference/attention_decode_audit.json')
    args=parser.parse_args()
    cfg=config();qh=cfg['num_attention_heads'];kh=cfg['num_key_value_heads'];dim=cfg['hidden_size']//qh
    if any(n<1 or n>cfg['max_position_embeddings'] for n in args.lengths):
        parser.error('Lengths must fit the model context')
    torch.set_num_threads(1);torch.set_flush_denormal(False)
    ns=definitions();rng=np.random.default_rng(args.seed);records=[]
    def tensor(a):return torch.from_numpy(a.copy()).view(torch.bfloat16)[None]
    def bits(a):return a.detach().view(torch.uint16).numpy()
    for n in args.lengths:
        q=bf16_bits(rng.normal(size=(qh,1,dim)))
        k=bf16_bits(rng.normal(size=(kh,n,dim)))
        v=bf16_bits(rng.normal(size=(kh,n,dim)))
        y,p=ns['eager_attention_forward'](SimpleNamespace(num_key_value_groups=qh//kh,training=False),
            tensor(q),tensor(k),tensor(v),None,dim**-0.5)
        got=attention(q,k,v,[n-1])
        # Isolate QK reduction and weighted-V accumulation from softmax errors.
        keys=np.repeat(k,qh//kh,axis=0)
        exact_backend_dot=torch.matmul(tensor(q),tensor(keys).transpose(2,3))
        candidate_dot=bf16_bits(serial_sum(bf16_float(keys)*bf16_float(q)))[:,None,:]
        backend_scores=bits(exact_backend_dot*(dim**-0.5))[0]
        candidate_v=np.empty((qh,1,dim),dtype=np.uint16)
        for h in range(qh):
            candidate_v[h,0]=weighted_sum(bits(p)[0,h,0],v[h//(qh//kh)])[0]
        records.append(dict(context=n,
            qk_dot=compare(candidate_dot,bits(exact_backend_dot)[0]),
            scaled_logits=compare(got['logits'],backend_scores),
            probabilities=compare(got['probabilities'],bits(p)[0]),
            weighted_v_with_reference_probabilities=compare(candidate_v.transpose(1,0,2),bits(y)[0]),
            output=compare(got['output'].transpose(1,0,2),bits(y)[0])))
    passed=all(not metric['bit_mismatches'] for row in records for key,metric in row.items() if key!='context')
    report=dict(passed=passed,seed=args.seed,torch=torch.__version__,cpu_capability=torch.backends.cpu.get_cpu_capability(),
        geometry=dict(query_heads=qh,kv_heads=kh,head_dim=dim),records=records,
        source_sha256={name:sha256(ROOT/name) for name in ['tools/attention_reference.py','tools/audit_attention_decode.py','tools/numerical.py','tools/weighted_v_contract.py','tools/softmax_contract.py','tools/exp_approximation.py','tools/sleef_exp_contract.py']},
        scope='Synthetic cached decode, last query position; no RoPE or end-to-end inference claim')
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report,indent=2))
    if not passed:raise SystemExit('Candidate attention is not bit-exact at every tested context')


if __name__=='__main__':main()
