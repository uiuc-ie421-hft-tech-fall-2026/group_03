#!/usr/bin/env python3
"""Bounded softmax integration regression, with every row <=32 input tokens."""
import json
import os
from pathlib import Path
import subprocess
import numpy as np
from tools.fetch_model import sha256
from tools.numerical import bf16_bits, bf16_float
from tools.softmax_contract import probabilities

ROOT=Path(__file__).resolve().parents[1]


def main():
    output=ROOT/'build/softmax_short_sim'; output.mkdir(parents=True,exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    rng=np.random.default_rng(61007)
    rows=[(np.zeros(n,dtype=np.uint16),0,'equal') for n in (1,2,3,4,5,7,8,15,16,17,31,32)]
    rows.extend((bf16_bits(rng.normal(size=n).astype(np.float32)),0,'random') for n in (3,16,17,32))
    rows.extend([
        (np.array([0x3f80,0x4080,0xc2c8,0x4000,0x0000,0x4080,0xc2c8,0x3f80],
                  dtype=np.uint16),0,'mixed_exp_latency'),
        (np.array([0x7f7f,0xff7f,0],dtype=np.uint16),0,'extreme'),
        (np.full(17,0xff7f,dtype=np.uint16),0,'equal_minimum'),
        (np.full(17,0x8000,dtype=np.uint16),0,'negative_zero'),
        (np.arange(17,dtype=np.uint16),0,'subnormal'),
        (bf16_bits(np.arange(17,dtype=np.float32)),1,'early_marker'),
        (bf16_bits(np.arange(17,dtype=np.float32)),2,'missing_marker')])
    rows.extend((np.array([0x3f80,bad,0],dtype=np.uint16),0,'nonfinite')
                for bad in (0x7f80,0xff80,0x7fc1,0xff81))
    commands=[]; inputs=[]; expected=[]; records=[]
    for row,flags,kind in rows:
        nonfinite=not np.isfinite(bf16_float(row)).all()
        want=np.full(len(row),0x7fc0,dtype=np.uint16) if nonfinite else probabilities(row)
        errors=(2 if flags else 0)|(4 if nonfinite else 0)
        commands.append(len(row)|(flags<<13)|(errors<<15)); inputs.extend(row); expected.extend(want)
        records.append(dict(length=len(row),kind=kind,marker_fault=flags,expected_errors=errors))
    for name,values,width in [('commands',commands,5),('inputs',inputs,4),('outputs',expected,4)]:
        (output/(name+'.hex')).write_text(''.join(f'{int(value):0{width}x}\n' for value in values))
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_fp32_pkg.sv','rtl/fp32_fma.sv',
             'rtl/fp32_exp_negative.sv','rtl/fp32_divide.sv','rtl/softmax_row_engine.sv','tests/softmax_row_tb.sv']
    hashes={p:sha256(ROOT/p) for p in sources+['tools/sim_softmax_short.py','tools/softmax_contract.py',
                                            'tools/exp_approximation.py','tools/numerical.py']}
    vivado_bin=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')); log=''
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],
        ['xelab','softmax_row_tb','-s','softmax_short_sim'],
        ['xsim','softmax_short_sim','-runall','-testplusarg',f'CASES={len(rows)}',
         '-testplusarg',f'ELEMENTS={len(inputs)}'],
    ]:
        result=subprocess.run([str(vivado_bin/command[0]),*command[1:]],cwd=output,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True); log+=result.stdout
        (output/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise SystemExit('Simulation did not complete')
    if any(sha256(ROOT/p)!=h for p,h in hashes.items()): raise SystemExit('Sources changed during simulation')
    record=dict(passed=True,rows=len(rows),probabilities=len(expected),max_input_tokens=32,
                records=records,sources=hashes,log_sha256=sha256(output/'simulation.log'),
                scope='Short synthetic softmax rows against exact host SLEEF/normalization contract; marker errors, stalls, reset and invalid descriptors. No checkpoint or long-context simulation.')
    (output/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
