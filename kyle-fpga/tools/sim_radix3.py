"""Run the radix-3 byte decoder against an independent scalar RTL scoreboard."""
import json
import os
from pathlib import Path
import subprocess
from tools.model_spec import ROOT
from tools.fetch_model import sha256


def main():
    work=ROOT/'build/radix3-sim';work.mkdir(parents=True, exist_ok=True)
    receipt=work/'results.json';receipt.unlink(missing_ok=True)
    names=['rtl/radix3_decode.sv','tests/radix3_decode_tb.sv','tools/sim_radix3.py']
    hashes={name:sha256(ROOT/name) for name in names}
    vivado=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin'))
    log=''
    for command in [['xvlog','--sv',*[str(ROOT/name) for name in names[:2]]],
                    ['xelab','radix3_decode_tb','-s','radix3_decode_sim'],
                    ['xsim','radix3_decode_sim','-runall']]:
        result=subprocess.run([str(vivado/command[0]),*command[1:]],cwd=work,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        log+=result.stdout;print(result.stdout, end='', flush=True)
        (work/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise RuntimeError(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS: radix3_decode' not in result.stdout:
            raise RuntimeError('Simulation did not complete')
    if any(sha256(ROOT/name)!=value for name,value in hashes.items()):
        raise RuntimeError('Simulation sources changed')
    receipt.write_text(json.dumps(dict(passed=True,sources=hashes,log_sha256=sha256(work/'simulation.log'),
                                      scope='One 128-bit beat / 80 weights per cycle decoder simulation; no integrated matvec or physical throughput claim'),indent=2)+'\n')


if __name__=='__main__': main()
