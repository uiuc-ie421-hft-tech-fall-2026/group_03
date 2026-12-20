"""Check that axi_multiport_test_memory holds every beat at the edges where xsim folds.

usage: python -m tools.sim_memory_banks [ADDRESS_BITS BANK_BITS]   (default 28 27: 4 GB as two banks)
Runs tests/axi_multiport_bank_tb.sv. 28 0 (one 4 GB array) is expected to fail.
"""
import subprocess, sys
from pathlib import Path
from tools.model_spec import ROOT

VB = Path(r'C:\AMDDesignTools\2025.2\Vivado\bin')


def main():
    a, b = (sys.argv[1:3] if len(sys.argv) > 2 else ('28', '27'))
    out = ROOT / 'build/memory_banks_sim'; out.mkdir(parents=True, exist_ok=True)
    (out / 'fread_probe.bin').write_bytes(b''.join(bytes.fromhex('111111112222222233333333%08x' % i) for i in range(4)))
    tool = (lambda t: f'"{VB / (t + ".bat")}"') if sys.platform == 'win32' else (lambda t: t)
    for cmd in [f'{tool("xvlog")} --sv {ROOT / "boards/u55c/bitnet_board_pkg.sv"} {ROOT / "tests/axi_multiport_test_memory.sv"} {ROOT / "tests/axi_multiport_bank_tb.sv"}',
                f'{tool("xelab")} axi_multiport_bank_tb -generic_top "ADDRESS_BITS={a}" -generic_top "BANK_BITS={b}" -s bank_{a}_{b} --timescale 1ns/1ps',
                f'{tool("xsim")} bank_{a}_{b} -runall']:
        p = subprocess.run(cmd, cwd=out, capture_output=True, text=True, shell=sys.platform != 'win32')
        text = p.stdout + p.stderr
        for line in text.splitlines():
            if any(k in line for k in ('ALIAS', 'FREAD', 'PROBES', 'AXI', 'PASS', 'Fatal', 'ERROR')): print(line)
        if p.returncode or 'Fatal' in text or 'ERROR' in text: raise SystemExit(1)


if __name__ == '__main__':
    main()
