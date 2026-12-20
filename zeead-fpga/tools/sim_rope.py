"""Simulate half-split BF16 RoPE pairs against independent rounded arithmetic."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import numpy as np
from tools.attention_reference import rotate
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference',type=Path,default=ROOT/'build/reference/layer0_norm')
    parser.add_argument('--quick',action='store_true',
                        help='Run 512 synthetic pairs with stalls and reset, without model trace')
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    rng=np.random.default_rng(12864)
    synthetic_pairs=512 if args.quick else 20000
    rows=[rng.integers(0,65536,(synthetic_pairs,4),dtype=np.uint16)]
    path=args.reference/'layer_vectors.npz'
    if not args.quick:
        record=json.loads((args.reference/'results.json').read_text())
        if not record['passed'] or sha256(path)!=record['vectors_sha256']:
            raise ValueError('Reference trace provenance mismatch')
        with np.load(path) as trace:
            cos,sin=trace['rope_cos'][0],trace['rope_sin'][0]
            for name in ('q','k'):
                x=trace['self_attn.'+name+'_proj.output'][0].reshape(len(cos),-1,128)
                for t in range(len(cos)):
                    for head in x[t]:
                        rows.append(np.stack((head[:64],head[64:],cos[t,:64],sin[t,:64]),axis=-1))
    rows=np.concatenate(rows)
    with np.errstate(all='ignore'):
        y=rotate(rows[:,:2],np.repeat(rows[:,2:3],2,axis=1),np.repeat(rows[:,3:4],2,axis=1))
    output=ROOT/'build/rope_sim'; output.mkdir(parents=True,exist_ok=True)
    with (output/'rope_vectors.hex').open('w') as f:
        for i,(operands,result) in enumerate(zip(rows,y)):
            last=int(i%64==63)
            error=int(np.any((result&0x7f80)==0x7f80))
            value=sum(int(v)<<(16*j) for j,v in enumerate(operands)) | (last<<64)
            expected=int(result[0]) | (int(result[1])<<16) | (last<<32) | (error<<33)
            f.write(f'{value | (expected<<65):025x}\n')
    metadata=dict(pairs=len(rows),synthetic_pairs=synthetic_pairs,reference_pairs=len(rows)-synthetic_pairs,
                  reference_sha256=None if args.quick else sha256(path))
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/bf16_rope_pair.sv','tests/bf16_rope_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],
        ['xelab','bf16_rope_tb','-s','rope_sim'],
        ['xsim','rope_sim','-runall','-testplusarg',f'CASES={len(rows)}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')
    metadata['passed']=True
    (output/'results.json').write_text(json.dumps(metadata,indent=2)+'\n')


if __name__=='__main__':
    main()
