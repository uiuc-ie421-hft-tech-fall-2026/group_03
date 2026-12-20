"""Verify streaming RoPE heads with coefficients generated entirely in PL."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
from types import SimpleNamespace
import numpy as np
import torch
from tools.model_spec import ROOT,config
from tools.reference_oracle import definitions
from tools.fetch_model import sha256
from tools.numerical import bf16_bits


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference',type=Path,default=ROOT/'build/reference/layer0_norm')
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args();torch.set_num_threads(1)
    ns=definitions();rope=ns['BitNetRotaryEmbedding'](SimpleNamespace(**config()))
    rows=[];results=[];commands=[]
    def add(position,x,heads=None,corrupt=False):
        heads=len(x) if heads is None else heads
        base=len(rows);errors=1 if not 0<=position<4096 or not 1<=heads<=25 else 0
        if not errors:
            data=torch.from_numpy(x.copy()).view(torch.bfloat16)[None,:,None,:]
            cos,sin=rope(data,torch.tensor([[position]]))
            y,_=ns['apply_rotary_pos_emb'](data,data,cos,sin)
            # The hardware contract canonicalizes NaN payload/sign; finite
            # values and infinities remain bit-exact to the upstream result.
            bits=bf16_bits(y.float().numpy()).reshape(-1,8)
            rows.extend(x.reshape(-1,8));results.extend(bits)
            errors=(2 if corrupt else 0)|(4 if np.any((bits&0x7f80)==0x7f80) else 0)
        commands.append(position|(heads<<16)|(errors<<24)|(int(corrupt)<<27)|(base<<32))
    path=args.reference/'layer_vectors.npz'
    record=json.loads((args.reference/'results.json').read_text())
    if not record['passed'] or sha256(path)!=record['vectors_sha256']:
        raise ValueError('Reference provenance mismatch')
    with np.load(path) as trace:
        for t in range(5):
            for name in ('q','k'):
                add(t,trace['self_attn.'+name+'_proj.output'][0,t].reshape(-1,128))
    rng=np.random.default_rng(4096)
    for position,heads in [(4095,25),(4095,1),(2048,5),(1,20),(0,1)]:
        x=torch.from_numpy(rng.normal(size=(heads,128)).astype(np.float32)).to(torch.bfloat16).view(torch.uint16).numpy()
        add(position,x)
    add(0,np.zeros((1,128),np.uint16),corrupt=True)
    add(3,np.full((1,128),0x7f80,np.uint16))
    for position,heads in [(4096,1),(0,0),(0,26)]:add(position,np.empty((0,128),np.uint16),heads=heads)
    add(3,np.zeros((1,128),np.uint16))
    output=ROOT/'build/rope_head_sim';output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    (output/'commands.hex').write_text(''.join(f'{v:016x}\n' for v in commands))
    for name,data in [('operands.hex',rows),('expected.hex',results)]:
        (output/name).write_text(''.join(f'{int.from_bytes(np.asarray(v,dtype="<u2").tobytes(),"little"):032x}\n' for v in data))
    for name in ['rope_frequency.mem','rope_atan.mem']:shutil.copyfile(ROOT/'rtl'/name,output/name)
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/bitnet_rope_pkg.sv',
             'rtl/rope_coefficients.sv','rtl/bf16_rope_pair.sv','rtl/rope_head_engine.sv','tests/rope_head_tb.sv']
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources]],['xelab','rope_head_tb','-s','head_sim'],
                    ['xsim','head_sim','-runall','-testplusarg',f'COMMANDS={len(commands)}','-testplusarg',f'BEATS={len(rows)}']]:
        r=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(r.stdout,end='',flush=True)
        if r.returncode or 'Fatal:' in r.stdout or 'FATAL' in r.stdout:raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in r.stdout:raise SystemExit('Simulation incomplete')
    (output/'results.json').write_text(json.dumps(dict(passed=True,commands=len(commands),beats=len(rows),
        elements=len(rows)*8,reference_sha256=sha256(path),deployed=False),indent=2)+'\n')


if __name__=='__main__':main()
