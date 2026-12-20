#!/usr/bin/env python3
"""Generate independent matrix references and run the 64-lane streamed core."""
import argparse
import os
from pathlib import Path
import subprocess
import shutil
from tools.matvec_vectors import generate

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--checkpoint',type=Path)
    parser.add_argument('--dma',action='store_true',help='Verify DDR reads, matrix computation and result writes together')
    parser.add_argument('--quick',action='store_true',help='Use six bounded synthetic DMA fixtures (no checkpoint matrices)')
    parser.add_argument('--vivado-bin',type=Path,default=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin')))
    args = parser.parse_args()
    if args.quick and not args.dma:
        parser.error('--quick is intended for --dma')
    if args.quick and args.checkpoint is not None:
        parser.error('--quick cannot include checkpoint matrices')
    work = ROOT/('build/matvec_dma_sim' if args.dma else 'build/matvec_sim')
    metadata = generate(work,args.checkpoint,quick=args.quick)
    for name in ['quant_scale.mem','quant_coeff.mem']: shutil.copyfile(ROOT/'rtl'/name,work/name)
    top = 'matvec_dma_tb' if args.dma else 'ternary_matvec_tb'
    sources = ['rtl/ternary_dot.sv','rtl/ternary_matvec.sv']
    if args.dma:
        sources += ['rtl/bitnet_float_pkg.sv','rtl/bf16_quant_params.sv','rtl/bf16_quant_element.sv','rtl/bf16_quantizer.sv','rtl/bf16_mul.sv','rtl/bf16_projection_scale.sv',
                    'rtl/bitnet_board_pkg.sv','rtl/bitnet_model_pkg.sv','rtl/axi_read_stream.sv','rtl/axi_write_stream.sv',
                    'rtl/matvec_dma.sv','tests/axi_test_memory.sv']
    sources.append(f'tests/{top}.sv')
    for command in [
        ['xvlog','--sv',*[str(ROOT/source) for source in sources]],
        ['xelab',top,'-s','matvec_sim'],
        ['xsim','matvec_sim','-runall','-testplusarg',f'CASES={metadata["cases"]}'],
    ]:
        result = subprocess.run([str(args.vivado_bin/command[0]),*command[1:]],cwd=work,
                                stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')


if __name__=='__main__':
    main()
