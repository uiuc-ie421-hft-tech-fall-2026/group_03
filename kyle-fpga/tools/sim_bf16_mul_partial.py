"""Check the BF16-specialized partial product against the generic FP32 result."""
from pathlib import Path
import subprocess

ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'build/bf16_mul_partial_sim'
BIN=Path('/tools/Xilinx/2025.2/Vivado/bin')

def main():
    OUT.mkdir(parents=True,exist_ok=True)
    commands=[['xvlog','--sv',str(ROOT/'rtl/bitnet_fp32_pkg.sv'),str(ROOT/'tests/bf16_mul_partial_tb.sv')],
              ['xelab','bf16_mul_partial_tb','-s','bf16_mul_partial_sim'],
              ['xsim','bf16_mul_partial_sim','-runall']]
    for command in commands:
        result=subprocess.run([str(BIN/command[0]),*command[1:]],cwd=OUT,
                              capture_output=True,text=True)
        print(result.stdout,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise RuntimeError(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS: 85792 exact BF16 partial-product comparisons' not in result.stdout:
            raise RuntimeError('Incomplete equivalence sweep')

if __name__=='__main__':main()
