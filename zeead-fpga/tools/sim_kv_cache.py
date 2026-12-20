"""Verify PL cache validity/address sequencing with a stalled copy-engine peer."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from tools.model_spec import ROOT
from tools.fetch_model import sha256


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--dma',action='store_true',help='Connect the real vector DMA and queued AXI memory')
    parser.add_argument('--bounded',action='store_true',help='Limit behavioral cache prefix tests to four tokens')
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    layout=json.loads((ROOT/'model/layout.json').read_text())
    cache=layout['kv_cache']
    if cache['shape']!=[30,2,5,4096,128] or cache['offset']!=1076318208 or cache['bytes']!=314572800:
        raise ValueError('Update the independent test address oracle for the changed model layout')
    top='kv_cache_dma_tb' if args.dma else 'kv_cache_controller_tb'
    out=ROOT/('build/kv_cache_dma_sim' if args.dma else 'build/kv_cache_sim')
    out.mkdir(parents=True,exist_ok=True)
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_board_pkg.sv','rtl/bitnet_model_pkg.sv',
             'rtl/kv_cache_controller.sv']
    if args.dma:
        sources += ['rtl/bitnet_fp32_pkg.sv','rtl/fp32_divide.sv','rtl/fp32_sqrt.sv',
                    'rtl/fp32_cascade_sum.sv','rtl/bf16_vector_core.sv','rtl/bitnet_rope_pkg.sv','rtl/rope_coefficients.sv',
                    'rtl/bf16_rope_pair.sv','rtl/rope_head_engine.sv','rtl/axi_read_stream.sv',
                    'rtl/axi_write_stream.sv','rtl/vector_dma.sv','tests/axi_test_memory.sv']
        for name in ['rope_frequency.mem','rope_atan.mem']:
            shutil.copyfile(ROOT/'rtl'/name,out/name)
    sources += [f'tests/{top}.sv']
    completed=None
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],
        ['xelab',top,'-s','kv_cache_sim'],
        ['xsim','kv_cache_sim','-runall',*(['-testplusarg','BOUNDED'] if args.bounded and not args.dma else [])],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=out,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim':
            completed=re.search(r'PASS: (\d+) cache commands',result.stdout)
            if not completed: raise SystemExit('Cache simulation did not complete')
    record=dict(passed=True,commands=int(completed[1]),
                scope=('Cache controller through real vector DMA and queued AXI memory; not physical cache' if args.dma else
                       'PL metadata/copy-descriptor sequencing with behavioral copy peer; not integrated DMA or physical cache'),
                cache_layout=cache,
                sources={p:sha256(ROOT/p) for p in sources+['tools/sim_kv_cache.py','model/layout.json']})
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
