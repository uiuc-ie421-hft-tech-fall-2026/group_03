"""Check the generated Clocking Wizard's frequency and reset/relock behavior."""
import json
from pathlib import Path
import subprocess

from tools.control_build import ROOT, digest


def main():
    vivado=Path('/tools/Xilinx/2025.2/Vivado')
    ip=ROOT/'build/control/project/bitnet_control.gen/sources_1/bd/system/ip/system_clkgen_0'
    sources=[ip/'system_clkgen_0.v',ip/'system_clkgen_0_clk_wiz.v',
             ROOT/'tests/control_clock_tb.sv',vivado/'data/verilog/src/glbl.v']
    target=json.loads((ROOT/'boards/kv260/memory.json').read_text())['pl_clock_hz']
    output=ROOT/'build/control-clock-sim';output.mkdir(parents=True,exist_ok=True)
    receipt=output/'results.json';receipt.unlink(missing_ok=True)
    tracked=sources+[ROOT/'tools/sim_control_clock.py',ROOT/'boards/kv260/memory.json',
                     ROOT/'scripts/create_control_project.tcl']
    hashes={str(p):digest(p) for p in tracked}
    for command in [
        ['xvlog','--sv',*[str(p) for p in sources]],
        ['xelab','control_clock_tb','glbl','-L','unisims_ver','-generic_top',f'TARGET_HZ={target}','-s','clock_sim'],
        ['xsim','clock_sim','-runall'],
    ]:
        result=subprocess.run([str(vivado/'bin'/command[0]),*command[1:]],cwd=output,
                              capture_output=True,text=True)
        print(result.stdout+result.stderr,end='',flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Clock simulation did not finish')
    if hashes!={str(p):digest(p) for p in tracked}:
        raise ValueError('Clock model changed during simulation')
    receipt.write_text(json.dumps(dict(passed=True,target_hz=target,input_hz=100000000,
        checked_periods=512,sources=hashes,log_sha256=digest(output/'xsim.log'),
        scope='Generated vendor MMCM simulation; not full-design timing or physical board validation'),indent=2)+'\n')


if __name__=='__main__':main()
