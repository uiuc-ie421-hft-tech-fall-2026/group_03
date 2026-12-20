#!/usr/bin/env python3
"""Run queued AXI read/write protocol tests with Vivado XSim."""
import argparse
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--burst-beats', type=int, default=16)
    parser.add_argument('--outstanding', type=int, default=8)
    parser.add_argument('--vivado-bin', type=Path, default=Path(os.environ.get('VIVADO_BIN', '/tools/Xilinx/2025.2/Vivado/bin')))
    args = parser.parse_args()
    work = ROOT / f'build/axi_sim_{args.burst_beats}_{args.outstanding}'
    work.mkdir(parents=True, exist_ok=True)
    commands = [
        ['xvlog', '--sv', str(ROOT/'rtl/axi_read_stream.sv'), str(ROOT/'rtl/axi_write_stream.sv'), str(ROOT/'tests/axi_stream_tb.sv')],
        ['xelab', 'axi_stream_tb', '-s', 'axi_stream_sim', '-generic_top', f'BURST_BEATS={args.burst_beats}',
         '-generic_top', f'OUTSTANDING={args.outstanding}'],
        ['xsim', 'axi_stream_sim', '-runall'],
    ]
    for command in commands:
        result = subprocess.run([str(args.vivado_bin/command[0]), *command[1:]], cwd=work,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(result.stdout, end='', flush=True)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout:
            raise SystemExit(f'{command[0]} failed')
        if command[0] == 'xsim' and 'PASS:' not in result.stdout:
            raise SystemExit('Simulation did not complete')


if __name__ == '__main__':
    main()
