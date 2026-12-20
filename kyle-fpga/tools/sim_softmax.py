"""Validate complete softmax rows, including the SLEEF exponential RTL."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
import torch
from tools.exp_approximation import approximate
from tools.softmax_contract import normalize_exponentials
from tools.numerical import bf16_bits,bf16_float,lane_sum
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    torch.set_num_threads(1)
    rows=[]
    for n in (1,2,7,8,15,16,17,127,128,129,4095,4096):
        rows.append((np.zeros(n,dtype=np.uint16),0,'equal'))
    rows.extend([
        (np.array([0x7f7f,0xff7f,0],dtype=np.uint16),0,'extreme_finite'),
        (np.full(17,0xff7f,dtype=np.uint16),0,'equal_minimum'),
        (np.full(17,0x8000,dtype=np.uint16),0,'negative_zero'),
        (np.arange(17,dtype=np.uint16),0,'subnormal'),
        (bf16_bits(np.arange(17,dtype=np.float32)),1,'early_marker'),
        (bf16_bits(np.arange(17,dtype=np.float32)),2,'missing_marker'),
    ])
    for bad in (0x7f80,0xff80,0x7fc1,0xff81):
        rows.append((np.array([0x3f80,bad,0],dtype=np.uint16),0,'nonfinite'))
    reference=ROOT/'build/reference/layer0_norm'
    source=reference/'layer_vectors.npz'
    receipt=json.loads((reference/'results.json').read_text())
    if not receipt['passed'] or sha256(source)!=receipt['vectors_sha256']:
        raise ValueError('Reference provenance mismatch')
    attention_dir=ROOT/'build/reference/attention'
    attention_receipt=json.loads((attention_dir/'results.json').read_text())
    if not attention_receipt['passed'] or attention_receipt['reference_sha256']!=sha256(source):
        raise ValueError('Attention provenance mismatch')
    with np.load(attention_dir/'attention_vectors.npz') as attention:
        checkpoint=attention['logits'].reshape(-1,5)
    with np.load(source) as trace:
        checkpoint_expected=trace['attention_probabilities'][0].reshape(-1,5)
    for row in checkpoint: rows.append((row,0,'checkpoint'))
    rng=np.random.default_rng(409620)
    for n in (128,512,4096):
        q=bf16_float(bf16_bits(rng.normal(size=(20,1,128))))
        k=bf16_float(bf16_bits(rng.normal(size=(5,n,128))))
        rng.normal(size=(5,n,128))
        tq=torch.from_numpy(q).to(torch.bfloat16)
        tk=torch.from_numpy(np.repeat(k,4,axis=0)).to(torch.bfloat16)
        scores=((tq@tk.transpose(-1,-2))*(128**-0.5)).view(torch.uint16).numpy()
        rows.extend((row,0,'decode') for row in scores.reshape(-1,n))
    captured_expected={}
    regression=ROOT/'docs/results/softmax-normalization-2026-09-12/softmax-case.npz'
    provenance=json.loads(regression.with_name('fixture-provenance.json').read_text())
    if sha256(regression)!=provenance['fixture_sha256']:
        raise ValueError('Captured softmax fixture changed')
    with np.load(regression) as data:
        for layer in (28,3):
            for row,expected in zip(data[f'layer{layer}_logits'],data[f'layer{layer}_probabilities']):
                captured_expected[len(rows)]=expected.copy()
                rows.append((row.copy(),0,'captured_regression'))
    commands=[]; inputs=[]; outputs=[]; records=[]; checkpoint_index=0
    for row_index,(row,flags,kind) in enumerate(rows):
        x=bf16_float(row)
        nonfinite=not np.isfinite(x).all()
        if nonfinite: result=np.full(len(row),0x7fc0,dtype=np.uint16)
        else:
            with np.errstate(all='ignore'): shifted=(x-x.max()).astype(np.float32)
            exponentials=np.array([approximate(v)[0] for v in shifted.view(np.uint32)],dtype=np.uint32).view(np.float32)
            result=normalize_exponentials(exponentials)
            oracle=torch.softmax(torch.from_numpy(x),dim=-1).to(torch.bfloat16).view(torch.uint16).numpy()
            if not np.array_equal(result,oracle): raise ValueError(f'CPU probability mismatch: {kind}, length {len(row)}')
        if row_index in captured_expected and not np.array_equal(result,captured_expected[row_index]):
            raise ValueError('Captured CPU softmax probabilities differ')
        if kind=='checkpoint':
            if not np.array_equal(result,checkpoint_expected[checkpoint_index]):
                raise ValueError('Captured checkpoint probabilities differ')
            checkpoint_index+=1
        errors=(2 if flags else 0)|(4 if nonfinite else 0)
        commands.append(len(row)|(flags<<13)|(errors<<15))
        inputs.extend(row); outputs.extend(result)
        records.append(dict(length=len(row),kind=kind,marker_fault=flags,expected_errors=errors))
    out=ROOT/'build/softmax_sim'; out.mkdir(parents=True,exist_ok=True)
    for name,values,width in [('commands',commands,5),('inputs',inputs,4),('outputs',outputs,4)]:
        (out/(name+'.hex')).write_text(''.join(f'{int(value):0{width}x}\n' for value in values))
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv',
             'rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv','rtl/fp32_divide.sv','rtl/softmax_row_engine.sv','tests/softmax_row_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],
        ['xelab','softmax_row_tb','-s','softmax_sim'],
        ['xsim','softmax_sim','-runall','-testplusarg',f'CASES={len(rows)}',
         '-testplusarg',f'ELEMENTS={len(inputs)}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=out,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')
    record=dict(passed=True,rows=len(rows),probabilities=len(outputs),records=records,
                checkpoint_rows=checkpoint_index,regression_sha256=sha256(regression),reference_sha256=sha256(source),
                attention_vectors_sha256=sha256(attention_dir/'attention_vectors.npz'),
                torch=torch.__version__,cpu_capability=torch.backends.cpu.get_cpu_capability(),
                sources={p:sha256(ROOT/p) for p in sources+['tools/sim_softmax.py','tools/sim_exp_negative.py','tools/exp_approximation.py','tools/sleef_exp_contract.py','tools/softmax_contract.py',
                         'tools/numerical.py']})
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
