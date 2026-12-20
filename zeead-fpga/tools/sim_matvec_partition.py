"""Verify row-partition scheduling before connecting both real DMA children."""
import argparse
import json
import os
from pathlib import Path
import subprocess
from tools.model_spec import ROOT
from tools.fetch_model import sha256


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--ports',type=int,choices=(1,2,4),default=2)
    args=parser.parse_args()
    work=ROOT/f'build/matvec-partition-sim-{args.ports}';work.mkdir(parents=True,exist_ok=True)
    receipt=work/'results.json';receipt.unlink(missing_ok=True)
    names=['rtl/bitnet_board_pkg.sv','rtl/bitnet_model_pkg.sv','rtl/matvec_partition_controller.sv',
           'tests/matvec_partition_controller_tb.sv','tools/sim_matvec_partition.py']
    hashes={name:sha256(ROOT/name) for name in names}
    vivado=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin'))
    log=''
    for command in [['xvlog','--sv',*[str(ROOT/name) for name in names[:-1]]],
                    ['xelab','matvec_partition_controller_tb','--timescale','1ns/1ps','-generic_top',f'PORTS={args.ports}','-s','partition_sim'],
                    ['xsim','partition_sim','-runall']]:
        result=subprocess.run([str(vivado/command[0]),*command[1:]],cwd=work,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        log+=result.stdout;print(result.stdout,end='',flush=True)
        (work/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout: raise RuntimeError(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise RuntimeError('No completion')
    if any(sha256(ROOT/name)!=value for name,value in hashes.items()): raise RuntimeError('Sources changed')
    receipt.write_text(json.dumps(dict(passed=True,ports=args.ports,sources=hashes,log_sha256=sha256(work/'simulation.log'),
                                      scope='Parameterized partition controller with synthetic child completion; real DMA and full accelerator integration still required'),indent=2)+'\n')


if __name__=='__main__': main()
