#!/usr/bin/env python3
"""Exact pack helper equivalence; arithmetic records are not sequence tokens."""
import hashlib
import json
import os
from pathlib import Path
import subprocess

ROOT=Path(__file__).resolve().parents[1]
BASE='0386374'


def main():
    output=ROOT/'build/fp32_pack_round_sim'
    output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    original=subprocess.check_output(['git','show',f'{BASE}:rtl/bitnet_fp32_pkg.sv'],cwd=ROOT,text=True)
    baseline=output/'bitnet_fp32_baseline_pkg.sv'
    baseline.write_text(original.replace('package bitnet_fp32_pkg;','package bitnet_fp32_baseline_pkg;'))
    # Also preserve the actual package for the separately serialized OOC.
    (output/'bitnet_fp32_original_pkg.sv').write_text(original)
    sources=['rtl/bitnet_fp32_pkg.sv','tests/fp32_pack_round_tb.sv']
    digest=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    hashes={p:digest(ROOT/p) for p in sources+['tools/sim_fp32_pack_round.py','tests/fp32_pack_round_probe.sv','tools/probe_fp32_pack_round.tcl']}
    vivado=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin'))
    log=''
    for command in [['xvlog','--sv',str(baseline),*[str(ROOT/p) for p in sources]],
                    ['xelab','fp32_pack_round_tb','-s','fp32_pack_round_sim'],
                    ['xsim','fp32_pack_round_sim','-runall']]:
        result=subprocess.run([str(vivado/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        log+=result.stdout; (output/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS: 2101248 exact' not in result.stdout:
            raise SystemExit('Simulation incomplete')
    if any(digest(ROOT/p)!=h for p,h in hashes.items()):
        raise SystemExit('Sources changed during simulation')
    record=dict(passed=True,base_commit=BASE,cases=2101248,exponent_encodings=8192,
                exhaustive_cases=8192*16*16,random_full_records=4096,sources=hashes,
                original_package_sha256=hashlib.sha256(original.encode()).hexdigest(),
                simulation_log_sha256=digest(output/'simulation.log'),
                scope='Actual original fp32_pack_round compared bit-for-bit with candidate; all exponent encodings crossed with 16 retained edges and all increment/sign/special/subnormal combinations, plus seeded random complete records. No sequence inputs or cycle changes.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
