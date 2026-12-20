"""Exhaustively verify PL RoPE coefficient generation against pinned PyTorch."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
from types import SimpleNamespace
import torch
from tools.model_spec import ROOT,config
from tools.reference_oracle import definitions


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vivado-bin',type=Path,
                        default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    parser.add_argument('--max-position',type=int,default=4095,
                        help='Highest position to test (inclusive; use 31 for a short check)')
    args=parser.parse_args()
    if not 0<=args.max_position<=4095:
        parser.error('--max-position must be between 0 and 4095')
    positions=args.max_position+1
    output=ROOT/('build/rope_coefficients_sim' if positions==4096
                 else f'build/rope_coefficients_sim_{positions}')
    output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    torch.set_num_threads(1)
    rope=definitions()['BitNetRotaryEmbedding'](SimpleNamespace(**config()))
    cos,sin=rope(torch.zeros((1,positions,1),dtype=torch.bfloat16),
                 torch.arange(positions)[None])
    c=cos[0,:,:64].contiguous().view(torch.uint16).numpy().reshape(-1)
    s=sin[0,:,:64].contiguous().view(torch.uint16).numpy().reshape(-1)
    (output/'coefficients.hex').write_text(''.join(f'{int(y):04x}{int(x):04x}\n' for x,y in zip(c,s)))
    for name in ['rope_frequency.mem','rope_atan.mem']:
        shutil.copyfile(ROOT/'rtl'/name,output/name)
    testbench=ROOT/'tests/rope_coefficients_tb.sv'
    if positions!=4096:
        quick_testbench=output/'rope_coefficients_quick_tb.sv'
        quick_testbench.write_text(testbench.read_text().replace('262144',str(positions*64)))
        testbench=quick_testbench
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/bitnet_rope_pkg.sv',
             'rtl/rope_coefficients.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources],str(testbench)],
        ['xelab','rope_coefficients_tb','-s','coefficients_sim'],
        ['xsim','coefficients_sim','-runall'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')
    (output/'results.json').write_text(json.dumps(dict(passed=True,positions=positions,dimensions=64,
        coefficients=positions*128,torch=torch.__version__,deployed=False),indent=2)+'\n')


if __name__=='__main__':
    main()
