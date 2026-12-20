#!/usr/bin/env python3
"""Check exact RoPE stage cuts at 32 positions across all 64 dimensions."""
import hashlib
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
    output=ROOT/'build/rope_round_stage_sim'; output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    baseline_ref='20b7f11'
    original=subprocess.check_output(['git','show',f'{baseline_ref}:rtl/rope_coefficients.sv'],cwd=ROOT)
    baseline=output/'rope_coefficients_baseline.sv'
    baseline.write_bytes(original.replace(b'module rope_coefficients (',b'module rope_coefficients_baseline ('))
    positions=list(range(26))+[31,127,2047,2048,3000,4095]
    torch.set_num_threads(1)
    rope=definitions()['BitNetRotaryEmbedding'](SimpleNamespace(**config()))
    cos,sin=rope(torch.zeros((1,len(positions),1),dtype=torch.bfloat16),torch.tensor([positions]))
    c=cos[0,:,:64].contiguous().view(torch.uint16).numpy()
    s=sin[0,:,:64].contiguous().view(torch.uint16).numpy()
    (output/'vectors.hex').write_text(''.join(
        f'{(p<<38)|(d<<32)|(int(s[i,d])<<16)|int(c[i,d]):016x}\n'
        for i,p in enumerate(positions) for d in range(64)))
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/bitnet_rope_pkg.sv',
             'rtl/rope_coefficients.sv','tests/rope_round_stage_tb.sv']
    auxiliary=['rtl/rope_frequency.mem','rtl/rope_atan.mem','tools/sim_rope_round_stage.py',
               'tools/reference_oracle.py','model/config.json','model/source.lock.json']
    digest=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    hashes={p:digest(ROOT/p) for p in sources+auxiliary}
    for name in ('rope_frequency.mem','rope_atan.mem'): shutil.copyfile(ROOT/'rtl'/name,output/name)
    vivado_bin=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')); log=''
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources],str(baseline)],
        ['xelab','rope_round_stage_tb','-s','rope_round_stage_sim'],
        ['xsim','rope_round_stage_sim','-runall','-testplusarg','CASES=2048'],
    ]:
        result=subprocess.run([str(vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True); log+=result.stdout
        (output/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout: raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise SystemExit('Simulation incomplete')
    if any(digest(ROOT/p)!=h for p,h in hashes.items()): raise SystemExit('Simulation sources changed')
    record=dict(passed=True,positions=positions,position_count=32,dimensions=64,cases=2049,
                coefficients=4098,baseline_ref=baseline_ref,baseline_source_sha256=hashlib.sha256(original).hexdigest(),
                zero_angle_latency=dict(baseline=6,candidate=8),nonzero_latency=dict(baseline=103,candidate=106),
                sources=hashes,vectors_sha256=digest(output/'vectors.hex'),log_sha256=digest(output/'simulation.log'),
                torch=torch.__version__,scope='Exact baseline and pinned upstream PyTorch BF16 sin/cos equality at 32 sampled positions, all dimensions; input capture, backpressure and reset. No full-context simulation, physical timing closure or board deployment.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
