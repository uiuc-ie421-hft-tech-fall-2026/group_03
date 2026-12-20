"""Verify dual-head partition admission, completion, argmax and fault handling."""
import hashlib
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]


def main():
    out = ROOT/'build/lm_head_partition_sim'
    out.mkdir(parents=True, exist_ok=True)
    receipt = out/'results.json'
    receipt.unlink(missing_ok=True)
    rtl = ['rtl/bitnet_board_pkg.sv', 'rtl/bitnet_model_pkg.sv',
           'rtl/lm_head_partition_controller.sv', 'tests/lm_head_partition_controller_tb.sv']
    sources = rtl + ['tools/sim_lm_head_partition.py']
    def hashes():
        return {p: hashlib.sha256((ROOT/p).read_bytes()).hexdigest() for p in sources}
    before = hashes()
    match = None
    for command in [['xvlog', '--sv', *[str(ROOT/p) for p in rtl]],
                    ['xelab', 'lm_head_partition_controller_tb', '-s', 'partition_sim', '--timescale', '1ns/1ps'],
                    ['xsim', 'partition_sim', '-runall']]:
        p = subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0], *command[1:]],
                           cwd=out, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        print(p.stdout, end='', flush=True)
        if p.returncode or 'Fatal:' in p.stdout or 'FATAL' in p.stdout:
            raise SystemExit('Partition simulation failed')
        if command[0] == 'xsim':
            match = re.search(r'PASS: (\d+) partition controller commands', p.stdout)
    if not match or int(match[1]) != 96 or before != hashes():
        raise SystemExit('Incomplete run or source drift')
    receipt.write_text(json.dumps(dict(passed=True, commands=96, sources=before,
        scope='Controller with mocked children: partition bounds and captures, delayed admission, '
              'both completion orders, numeric ties/signed zeros, fault OR/drain, invalid descriptors, '
              'busy writes and joint reset. Arithmetic/AXI verified separately.'), indent=2)+'\n')


if __name__ == '__main__':
    main()
