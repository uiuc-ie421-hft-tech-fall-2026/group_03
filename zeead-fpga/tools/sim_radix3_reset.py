#!/usr/bin/env python3
"""Bounded exact valid-qualified radix decoder reset/read-enable comparison."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess

ROOT=Path(__file__).resolve().parents[1]
BASE='0c4b128'


def main():
    output=ROOT/'build/radix3_reset_sim';output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    original=subprocess.check_output(['git','show',f'{BASE}:rtl/radix3_decode.sv'],cwd=ROOT)
    baseline=output/'radix3_decode_baseline.sv'
    baseline.write_bytes(original.replace(b'module radix3_decode (',b'module radix3_decode_baseline ('))
    sources=['rtl/radix3_decode.sv','tests/radix3_reset_tb.sv']
    digest=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    hashes={p:digest(ROOT/p) for p in sources+['tools/sim_radix3_reset.py']}
    vivado=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin'));log='';match=None
    for command in [['xvlog','--sv',str(baseline),*[str(ROOT/p) for p in sources]],
                    ['xelab','radix3_reset_tb','-s','radix3_reset_sim'],['xsim','radix3_reset_sim','-runall']]:
        run=subprocess.run([str(vivado/command[0]),*command[1:]],cwd=output,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(run.stdout,end='',flush=True);log+=run.stdout;(output/'simulation.log').write_text(log)
        if run.returncode or 'Fatal:' in run.stdout or 'FATAL' in run.stdout: raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim':
            match=re.search(r'PASS: radix reset.*accepted(\d+) retired(\d+) reset-flushed(\d+) reset-clocks(\d+) invalid-payload-differences(\d+)',run.stdout)
            if not match: raise SystemExit('Simulation incomplete')
    if any(digest(ROOT/p)!=h for p,h in hashes.items()): raise SystemExit('Sources changed during simulation')
    record=dict(passed=True,base_commit=BASE,exhaustive_bytes=256,positions=16,random_cycles=1024,
                accepted=int(match[1]),retired=int(match[2]),reset_flushed=int(match[3]),reset_clocks=int(match[4]),
                invalid_payload_difference_cycles=int(match[5]),latency_cycles=1,initiation_interval_cycles=1,
                sources=hashes,baseline_source_sha256=hashlib.sha256(original).hexdigest(),log_sha256=digest(output/'simulation.log'),
                scope='Actual original/candidate ready/valid equality and valid-qualified data/error/last equality plus independent scalar decode scoreboard. Exhaustive bytes in all16 positions, continuous II1, random stalls/reset, blocked and empty reset, immediate deassert with inputvalid high and back-to-back traffic. Payload differs only when invalid; no sequence inputs.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
