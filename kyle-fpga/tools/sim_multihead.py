"""Verify the PL cache-to-multihead attention sequencer."""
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
    parser.add_argument('--group-heads',type=int,choices=(1,2,4),default=1)
    parser.add_argument('--reference-root',type=Path,default=ROOT)
    parser.add_argument('--dma',action='store_true',help='Run real cache COPY/attention engines against the checkpoint trace')
    parser.add_argument('--bounded',action='store_true',help='Use a short layer/position sweep in controller tests')
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args=parser.parse_args()
    layout=json.loads((ROOT/'model/layout.json').read_text())
    if layout['kv_cache']['shape']!=[30,2,5,4096,128] or layout['kv_cache']['offset']!=1076318208:
        raise ValueError('Update the independent cache oracle for the changed layout')
    out=ROOT/('build/multihead_dma_sim' if args.dma else 'build/multihead_sim')
    if args.group_heads!=1: out=out.with_name(out.name+f'-group{args.group_heads}')
    out.mkdir(parents=True,exist_ok=True)
    top='multihead_attention_dma_tb' if args.dma else 'multihead_attention_controller_tb'
    sources=['rtl/bitnet_float_pkg.sv','rtl/bitnet_board_pkg.sv','rtl/bitnet_model_pkg.sv',
             'rtl/kv_cache_controller.sv','rtl/multihead_attention_controller.sv']
    fixture_record=None; extra_inputs=[]
    if args.dma:
        import numpy as np
        from tools.attention_reference import rotate
        source=args.reference_root/'build/reference/layer0_norm/layer_vectors.npz'
        reference=json.loads(source.with_name('results.json').read_text())
        if not reference['passed'] or sha256(source)!=reference['vectors_sha256']:
            raise ValueError('Checkpoint trace provenance mismatch')
        with np.load(source) as trace:
            def heads(name): return trace['self_attn.'+name+'_proj.output'][0].reshape(5,-1,128).transpose(1,0,2)
            q=rotate(heads('q'),trace['rope_cos'][0],trace['rope_sin'][0]).transpose(1,0,2)
            k=rotate(heads('k'),trace['rope_cos'][0],trace['rope_sin'][0]).transpose(1,0,2)
            v=heads('v').transpose(1,0,2)
            y=trace['self_attn.attn_sub_norm.input'][0]
            for name,values in [('q',q),('k',k),('v',v),('y',y)]:
                (out/(name+'.hex')).write_text(''.join(
                    f'{sum(int(x)<<(16*i) for i,x in enumerate(row)):032x}\n' for row in values.reshape(-1,8)))
        fixture_record=dict(reference_sha256=sha256(source),tokens=5,output_elements=12800,
                            files={name+'.hex':sha256(out/(name+'.hex')) for name in ['q','k','v','y']})
        (out/'fixtures.json').write_text(json.dumps(fixture_record,indent=2)+'\n')
        sources += ['rtl/bitnet_fp32_pkg.sv','rtl/fp32_divide.sv','rtl/fp32_sqrt.sv','rtl/fp32_cascade_sum.sv','rtl/bf16_vector_core.sv',
                    'rtl/bitnet_rope_pkg.sv','rtl/rope_coefficients.sv','rtl/bf16_rope_pair.sv','rtl/rope_head_engine.sv',
                    'rtl/axi_read_stream.sv','rtl/axi_write_stream.sv','rtl/vector_dma.sv',
                    'rtl/fp32_fma.sv','rtl/fp32_exp_negative.sv','rtl/bf16_attention_score.sv','rtl/attention_qk_engine.sv',
                    'rtl/softmax_row_engine.sv','rtl/attention_probability_engine.sv','rtl/attention_weighted_v.sv',
                    'rtl/attention_head_engine.sv','rtl/attention_dma.sv','tests/axi_test_memory.sv']
        sources += ['rtl/'+name+'.sv' for name in ['attention_group_qk','attention_group_v','attention_group_head','attention_group_dma']]
        for name in ['rope_frequency.mem','rope_atan.mem']:
            shutil.copyfile(ROOT/'rtl'/name,out/name); extra_inputs.append('rtl/'+name)
        extra_inputs += ['tools/attention_reference.py']
    sources += [f'tests/{top}.sv']
    completed=None; verified_vectors=None
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources]],
                    ['xelab',top,'-generic_top',f'GROUP_HEADS={args.group_heads}','-s','multihead_sim'],
                    ['xsim','multihead_sim','-runall',*(['-testplusarg','BOUNDED'] if args.bounded and not args.dma else [])]]:
        result=subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=out,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim':
            completed=re.search(r'PASS: (\d+) multihead commands',result.stdout)
            if not completed: raise SystemExit('Multihead simulation did not complete')
            if args.dma:
                verified=re.search(r'VERIFIED: (\d+) full vectors / (\d+) BF16 output elements',result.stdout)
                if not verified or int(verified[2])!=2560*int(verified[1]):
                    raise SystemExit('Missing complete-vector comparisons')
                verified_vectors=int(verified[1])
    record=dict(passed=True,group_heads=args.group_heads,bounded=args.bounded and not args.dma,commands=int(completed[1]),
                scope=('Full grouped-query attention from rotated Q/K and V through cache and real DMA; not a complete layer or physical deployment'
                       if args.dma else 'PL multihead/cache control with behavioral engine peers; not DMA arithmetic or physical deployment'),
                fixtures=fixture_record,
                verified_output_vectors=verified_vectors,
                sources={p:sha256(ROOT/p) for p in sources+extra_inputs+['tools/sim_multihead.py','model/layout.json']})
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__': main()
