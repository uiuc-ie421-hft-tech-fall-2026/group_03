#!/usr/bin/env python3
"""Measure exact softmax pipeline equivalence and latency using short fixtures."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

ROOT=Path(__file__).resolve().parents[1]


def main():
    fixture=ROOT/'build/softmax_short_sim'; output=ROOT/'build/softmax_stage_sim'
    output.mkdir(parents=True,exist_ok=True); (output/'results.json').unlink(missing_ok=True)
    receipt=json.loads((fixture/'results.json').read_text())
    if not receipt['passed'] or receipt['max_input_tokens']>32: raise ValueError('Short fixture required')
    digest=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
    if any(digest(ROOT/p)!=h for p,h in receipt['sources'].items()): raise ValueError('Short fixture source provenance changed')
    for name in ('commands.hex','inputs.hex','outputs.hex'): shutil.copyfile(fixture/name,output/name)
    baseline_ref='52e7748'
    original=subprocess.check_output(['git','show',f'{baseline_ref}:rtl/softmax_row_engine.sv'],cwd=ROOT)
    baseline=output/'softmax_row_engine_baseline.sv'
    baseline.write_bytes(original.replace(b'module softmax_row_engine (',b'module softmax_row_engine_baseline (')
                        .replace(b'softmax_exponential_buffer',b'softmax_exponential_buffer_baseline'))
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv',
             'rtl/fp32_divide.sv','rtl/softmax_row_engine.sv','tests/softmax_stage_tb.sv']
    hashes={p:digest(ROOT/p) for p in sources+['tools/sim_softmax_stage.py']}
    vivado_bin=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')); log=''
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources],str(baseline)],
                    ['xelab','softmax_stage_tb','-s','softmax_stage_sim'],
                    ['xsim','softmax_stage_sim','-runall','-testplusarg',f'CASES={receipt["rows"]}',
                     '-testplusarg',f'ELEMENTS={receipt["probabilities"]}']]:
        result=subprocess.run([str(vivado_bin/command[0]),*command[1:]],cwd=output,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True); log+=result.stdout; (output/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout: raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise SystemExit('Simulation incomplete')
    if any(digest(ROOT/p)!=h for p,h in hashes.items()): raise SystemExit('Sources changed during simulation')
    measured=[json.loads(line) for line in (output/'latency.jsonl').read_text().splitlines()]
    if len(measured)!=receipt['rows']: raise ValueError('Missing row latency measurements')
    for fixture_row,latency in zip(receipt['records'],measured):
        if fixture_row['kind']=='random' and latency['tokens'] in (16,32):
            if latency['candidate_cycles']>=latency['baseline_cycles']:
                raise ValueError('Two-engine path did not improve normal-row latency')
    record=dict(passed=True,rows=receipt['rows'],probabilities=receipt['probabilities'],max_input_tokens=32,
                baseline_ref=baseline_ref,baseline_source_sha256=hashlib.sha256(original).hexdigest(),
                sources=hashes,latency=measured,latency_sha256=digest(output/'latency.jsonl'),log_sha256=digest(output/'simulation.log'),
                fixture_sha256={name:digest(output/name) for name in ('commands.hex','inputs.hex','outputs.hex')},
                scope='Exact baseline/candidate BF16 output and host SLEEF/normalization equality for rows <=32 tokens; no-stall row latency measured after final input beat. Separate short regression covers faults, stalls and reset. No long context or physical closure.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
