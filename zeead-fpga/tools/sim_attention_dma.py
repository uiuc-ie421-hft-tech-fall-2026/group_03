"""Verify the attention DMA against a queued, stalled AXI memory model."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tools.model_spec import ROOT
from tools.fetch_model import sha256


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    subprocess.run([sys.executable,'-m','tools.sim_attention_head','--generate-only'],cwd=ROOT,check=True)
    fixtures=ROOT/'build/attention_head_sim'
    manifest=json.loads((fixtures/'fixtures.json').read_text())
    out=ROOT/'build/attention_dma_sim'; out.mkdir(parents=True,exist_ok=True)
    for name,digest in manifest['files'].items():
        if sha256(fixtures/name)!=digest:raise ValueError('Attention DMA fixture changed')
        shutil.copyfile(fixtures/name,out/name)
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_board_pkg.sv','rtl/bitnet_fp32_pkg.sv',
             'rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv','rtl/fp32_divide.sv','rtl/bf16_attention_score.sv','rtl/attention_qk_engine.sv',
             'rtl/softmax_row_engine.sv','rtl/attention_probability_engine.sv','rtl/attention_weighted_v.sv',
             'rtl/attention_head_engine.sv','rtl/axi_read_stream.sv','rtl/axi_write_stream.sv','rtl/attention_dma.sv',
             'tests/axi_test_memory.sv','tests/attention_dma_tb.sv']
    for command in [
        ['xvlog','--sv',*[str(ROOT/p) for p in sources]],['xelab','attention_dma_tb','-s','attention_dma_sim'],
        ['xsim','attention_dma_sim','-runall','-testplusarg',f'CASES={manifest["commands"]}',
         '-testplusarg',f'TOKENS={manifest["probabilities"]}'],
    ]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=out,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:raise SystemExit('Simulation did not complete')
    record=dict(passed=True,fixture_commands=manifest['commands'],extra_completed_commands=32,
                fixture_manifest=manifest,scope='Queued AXI simulation, not physical deployment',
                sources={p:sha256(ROOT/p) for p in sources+['tools/sim_attention_dma.py','tools/sim_attention_head.py',
                         'tools/attention_reference.py','tools/weighted_v_contract.py','tools/softmax_contract.py','tools/exp_approximation.py','tools/sleef_exp_contract.py','tools/sim_exp_negative.py','tools/numerical.py']})
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
