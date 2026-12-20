"""Verify PL attention scores against explicit FP32 arithmetic and pinned Q/K."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
import torch
from tools.attention_reference import rotate
from tools.numerical import bf16_bits, bf16_float
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference',type=Path,default=ROOT/'build/reference/layer0_norm')
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    torch.set_num_threads(1)
    rng=np.random.default_rng(12820)
    arbitrary=rng.integers(0,65536,(512,128,2),dtype=np.uint16)
    finite=bf16_bits(rng.normal(size=(512,128,2)).astype(np.float32))
    rows=np.concatenate((finite,arbitrary))
    # Exact zeros, cancellation, subnormal, overflow and non-finite rows.
    boundary=np.zeros((16,128,2),dtype=np.uint16)
    for i,value in enumerate([0,0x8000,1,0x8001,0x007f,0x0080,0x3f80,0xbf80,
                              0x7f7f,0xff7f,0x7f80,0xff80,0x7fc1,0x7f81,0x3f01,0xbf01]):
        boundary[i,:,0]=value; boundary[i,:,1]=0x3f80
    rows=np.concatenate((rows,boundary))
    reference_start=len(rows)
    path=args.reference/'layer_vectors.npz'
    record=json.loads((args.reference/'results.json').read_text())
    if not record['passed'] or sha256(path)!=record['vectors_sha256']:
        raise ValueError('Reference trace provenance mismatch')
    with np.load(path) as trace:
        def heads(name):
            x=trace['self_attn.'+name+'_proj.output'][0]
            return x.reshape(len(x),-1,128).transpose(1,0,2)
        q=rotate(heads('q'),trace['rope_cos'][0],trace['rope_sin'][0])
        k=rotate(heads('k'),trace['rope_cos'][0],trace['rope_sin'][0])
    grouped=np.repeat(k,4,axis=0)
    reference=np.stack(np.broadcast_arrays(q[:,:,None,:],grouped[:,None,:,:]),axis=-1)
    rows=np.concatenate((rows,reference.reshape(-1,128,2)))
    values=bf16_float(rows)
    total=np.zeros(len(rows),dtype=np.float32)
    nonfinite=np.any(~np.isfinite(values),axis=(1,2))
    with np.errstate(all='ignore'):
        for column in range(128):
            product=values[:,column,0]*values[:,column,1]
            total=(total+product).astype(np.float32)
            nonfinite|=~np.isfinite(product)|~np.isfinite(total)
        dot=bf16_bits(total)
        scale=np.float32(128**-0.5)
        assert scale.view(np.uint32)==0x3db504f3
        score=bf16_bits(bf16_float(dot)*scale)
    nonfinite|=((dot&0x7f80)==0x7f80)|((score&0x7f80)==0x7f80)
    tq=torch.from_numpy(bf16_float(q)).to(torch.bfloat16)
    tk=torch.from_numpy(bf16_float(grouped)).to(torch.bfloat16)
    oracle_dot=tq@tk.transpose(-1,-2)
    oracle_score=oracle_dot*(128**-0.5)
    expected_dot=oracle_dot.view(torch.uint16).numpy().reshape(-1)
    expected_score=oracle_score.view(torch.uint16).numpy().reshape(-1)
    if not (np.array_equal(dot[reference_start:],expected_dot) and
            np.array_equal(score[reference_start:],expected_score)):
        raise ValueError('Serial QK schedule differs from pinned checkpoint matmul')
    output=ROOT/'build/attention_score_sim'; output.mkdir(parents=True,exist_ok=True)
    with (output/'pairs.hex').open('w') as pairs, (output/'scores.hex').open('w') as scores:
        for i,row in enumerate(rows):
            marker_case=i%17
            malformed=marker_case in (0,1)
            for j,(a,b) in enumerate(row):
                last=(j in (126,127) if marker_case==0 else
                      False if marker_case==1 else j==127)
                pairs.write(f'{int(a)|(int(b)<<16)|(int(last)<<32):09x}\n')
            errors=int(malformed)|(int(nonfinite[i])<<1)
            scores.write(f'{int(dot[i])|(int(score[i])<<16)|(errors<<32):09x}\n')
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv',
             'rtl/bf16_attention_score.sv','tests/bf16_attention_score_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],
        ['xelab','bf16_attention_score_tb','-s','attention_score_sim'],
        ['xsim','attention_score_sim','-runall','-testplusarg',f'CASES={len(rows)}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')
    metadata=dict(passed=True,heads=len(rows),pairs=len(rows)*128,
                  finite_result_heads=int(np.count_nonzero(~nonfinite)),
                  checkpoint_heads=len(expected_dot),reference_sha256=sha256(path),
                  torch=torch.__version__,cpu_capability=torch.backends.cpu.get_cpu_capability(),
                  sources={p:sha256(ROOT/p) for p in sources+['tools/sim_attention_score.py']})
    (output/'results.json').write_text(json.dumps(metadata,indent=2)+'\n')


if __name__=='__main__': main()
