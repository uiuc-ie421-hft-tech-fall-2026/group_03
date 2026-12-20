"""Audit the SLEEF-sequence negative exponential and simulate its RTL."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
import torch
from tools.numerical import bf16_bits,bf16_float,lane_sum
from tools.fetch_model import sha256
from tools.model_spec import ROOT

from tools.exp_approximation import approximate
from tools.softmax_contract import normalize_exponentials


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    torch.set_num_threads(1)
    rng=np.random.default_rng(1448)
    uniform=rng.uniform(-104,0,20000).astype(np.float32).view(np.uint32)
    arbitrary=rng.integers(0,0x80000000,20000,dtype=np.uint32)|np.uint32(0x80000000)
    bf16=np.arange(0x8000,0x10000,dtype=np.uint32)<<16
    boundaries=(-np.arange(151)*np.log(2.)).astype(np.float32).view(np.uint32)
    nearby=np.concatenate([np.clip(boundaries.astype(np.int64)+offset,0,0xffffffff).astype(np.uint32)
                           for offset in range(-4,5)])
    special=np.array([0,0x80000000,1,0x80000001,0x3f800000,0x7f800000,0xff800000,
                      0x7fc00000,0xffc00000,0xc2d00000,0xc2cfffff,0xc2d00001],dtype=np.uint32)
    reference=ROOT/'build/reference/layer0_norm'
    source=reference/'layer_vectors.npz'
    record=json.loads((reference/'results.json').read_text())
    if not record['passed'] or sha256(source)!=record['vectors_sha256']:
        raise ValueError('Reference trace provenance mismatch')
    # Read the independently reconstructed and validated attention scores.
    attention_dir=ROOT/'build/reference/attention'
    attention_record=json.loads((attention_dir/'results.json').read_text())
    if not attention_record['passed'] or attention_record['reference_sha256']!=sha256(source):
        raise ValueError('Attention reference provenance mismatch')
    with np.load(attention_dir/'attention_vectors.npz') as values:
        logits=bf16_float(values['logits'])
    shifted=(logits-logits.max(axis=-1,keepdims=True)).astype(np.float32)
    decode=[]; decode_rng=np.random.default_rng(409620)
    for length in (128,512,4096):
        q=bf16_float(bf16_bits(decode_rng.normal(size=(20,1,128))))
        k=bf16_float(bf16_bits(decode_rng.normal(size=(5,length,128))))
        decode_rng.normal(size=(5,length,128)) # Preserve the existing decode audit's Q/K/V seed order.
        tq=torch.from_numpy(q).to(torch.bfloat16)
        tk=torch.from_numpy(np.repeat(k,4,axis=0)).to(torch.bfloat16)
        scores=(tq@tk.transpose(-1,-2))*(128**-0.5)
        logits_long=scores.float().numpy()
        shifted_long=(logits_long-logits_long.max(axis=-1,keepdims=True)).astype(np.float32)
        expected_long=torch.softmax(scores,dim=-1,dtype=torch.float32).to(torch.bfloat16).view(torch.uint16).numpy()
        decode.append((shifted_long,expected_long))
    prefix=np.concatenate((uniform,arbitrary,bf16,nearby,special))
    inputs=np.concatenate((prefix,*[x.view(np.uint32).ravel() for x,_ in decode],shifted.view(np.uint32).ravel()))
    outputs=np.array([approximate(x) for x in inputs],dtype=np.uint32)
    valid=outputs[:,1]==0
    with np.errstate(all='ignore'):
        reference_exp=np.exp(inputs.view(np.float32).astype(np.float64)).astype(np.float32).view(np.uint32)
    ulps=np.abs(outputs[valid,0].astype(np.int64)-reference_exp[valid].astype(np.int64))
    if ulps.max()>1: raise ValueError(f'Approximation exceeds one FP32 ULP: {ulps.max()}')
    exp=outputs[-shifted.size:,0].view(np.float32).reshape(shifted.shape)
    probabilities=normalize_exponentials(exp)
    with np.load(source) as trace:
        expected=trace['attention_probabilities'][0]
    mismatches=int(np.count_nonzero(probabilities!=expected))
    if mismatches: raise ValueError(f'Polynomial changes {mismatches} checkpoint probabilities')
    decode_records=[]; offset=len(prefix)
    for x,expected_long in decode:
        values=outputs[offset:offset+x.size,0].view(np.float32).reshape(x.shape)
        probabilities_long=normalize_exponentials(values)
        decode_records.append(dict(context=x.shape[-1],probabilities=x.size,
                                   mismatches=int(np.count_nonzero(probabilities_long!=expected_long))))
        offset+=x.size
    out=ROOT/'build/exp_negative_sim'; out.mkdir(parents=True,exist_ok=True)
    (out/'vectors.hex').write_text(''.join(f'{int(x)|(int(y)<<32)|(int(error)<<64):017x}\n'
                                          for x,(y,error) in zip(inputs,outputs)))
    sources=['rtl/bitnet_fp32_pkg.sv','rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv',
             'tests/fp32_exp_negative_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],
        ['xelab','fp32_exp_negative_tb','-s','exp_negative_sim'],
        ['xsim','exp_negative_sim','-runall','-testplusarg',f'CASES={len(inputs)}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=out,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')
    record=dict(passed=not any(r['mismatches'] for r in decode_records),simulation_passed=True,
                cases=len(inputs),valid_cases=int(valid.sum()),
                max_observed_fp32_ulp=int(ulps.max()),fp32_reference_differences=int(np.count_nonzero(ulps)),
                checkpoint_probabilities=int(expected.size),checkpoint_probability_mismatches=mismatches,
                decode_probabilities=decode_records,
                reference_sha256=sha256(source),
                attention_vectors_sha256=sha256(attention_dir/'attention_vectors.npz'),
                torch=torch.__version__,cpu_capability=torch.backends.cpu.get_cpu_capability(),
                sources={p:sha256(ROOT/p) for p in sources+['tools/exp_approximation.py','tools/sleef_exp_contract.py','tools/softmax_contract.py',
                         'tools/sim_exp_negative.py','tools/numerical.py']})
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')
    if any(r['mismatches'] for r in decode_records):
        raise SystemExit('Long-context softmax probability audit differs; see results.json')


if __name__=='__main__': main()
