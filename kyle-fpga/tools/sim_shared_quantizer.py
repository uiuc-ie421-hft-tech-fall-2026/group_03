"""Validate one BF16 quantizer broadcasting to independently stalled consumers."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
from tools.model_spec import ROOT
from tools.fetch_model import sha256
from tools.quant_vectors import generate


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference',type=Path,required=True)
    args=parser.parse_args()
    work=ROOT/'build/shared-quant-sim';work.mkdir(parents=True,exist_ok=True)
    receipt=work/'results.json';receipt.unlink(missing_ok=True)
    names=['rtl/'+n+'.sv' for n in ['bitnet_float_pkg','bf16_quant_params','bf16_quant_element',
        'bf16_quantizer','quantized_activation_fanout','bf16_shared_quantizer']]
    names+=['tests/bf16_shared_quantizer_tb.sv']
    tracked=names+['tools/sim_shared_quantizer.py','tools/quant_vectors.py','rtl/quant_scale.mem','rtl/quant_coeff.mem']
    hashes={n:sha256(ROOT/n) for n in tracked}
    metadata=generate(work,args.reference)
    for n in ('quant_scale.mem','quant_coeff.mem'):shutil.copyfile(ROOT/'rtl'/n,work/n)
    log=''
    vivado=Path('/tools/Xilinx/2025.2/Vivado/bin')
    for command in [['xvlog','--sv',*[str(ROOT/n) for n in names]],
        ['xelab','bf16_shared_quantizer_tb','-s','shared_quant_sim'],
        ['xsim','shared_quant_sim','-runall','-testplusarg',f'CASES={metadata["cases"]}']]:
        r=subprocess.run([str(vivado/command[0]),*command[1:]],cwd=work,capture_output=True,text=True)
        log+=r.stdout+r.stderr;print(r.stdout+r.stderr,end='',flush=True)
        (work/'simulation.log').write_text(log)
        if r.returncode or 'Fatal:' in r.stdout or 'FATAL' in r.stdout:raise RuntimeError(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in r.stdout:raise RuntimeError('No completion')
    if hashes!={n:sha256(ROOT/n) for n in tracked}:raise ValueError('Sources changed')
    receipt.write_text(json.dumps(dict(passed=True,sources=hashes,fixtures=metadata,
        vectors={n:sha256(work/n) for n in ('quant_cases.txt','quant_input.hex','quant_expected.hex')},
        log_sha256=sha256(work/'simulation.log'),scope='Shared quantizer and four-way broadcast; no DMA or complete-layer integration'),indent=2)+'\n')


if __name__=='__main__':main()
