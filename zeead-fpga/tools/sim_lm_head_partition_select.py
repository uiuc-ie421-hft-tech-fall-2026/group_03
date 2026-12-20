"""Bounded 2/3/4/8/16-port LM-head winner-selection regression."""
import hashlib
import json
from pathlib import Path
import re
import subprocess

from tools.model_spec import ROOT


VIVADO = Path('/tools/Xilinx/2025.2/Vivado/bin')
OUT = ROOT / 'build/lm_head_partition_select_sim'
# Port 2 runs the dedicated two-port TB; the rest run the multiport TB.
PORTS = (2, 3, 4, 8, 16)
EXPECTED = {2: 96, 3: 67, 4: 76, 8: 112, 16: 184}
SOURCES = ['rtl/bitnet_board_pkg.sv', 'rtl/bitnet_model_pkg.sv',
           'rtl/lm_head_partition_controller.sv']


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    tracked = SOURCES + ['tests/lm_head_partition_controller_tb.sv',
                         'tests/lm_head_partition_multiport_tb.sv',
                         'tools/sim_lm_head_partition_select.py']
    hashes = {name: sha256(ROOT / name) for name in tracked}
    counts = {}
    for ports in PORTS:
        directory = OUT / str(ports)
        directory.mkdir(parents=True, exist_ok=True)
        tb = ('tests/lm_head_partition_controller_tb.sv' if ports == 2 else
              'tests/lm_head_partition_multiport_tb.sv')
        top = ('lm_head_partition_controller_tb' if ports == 2 else
               'lm_head_partition_multiport_tb')
        commands = [
            ['xvlog', '--sv', *(str(ROOT / name) for name in SOURCES + [tb])],
            ['xelab', top, '--timescale', '1ns/1ps',
             *([] if ports == 2 else ['-generic_top', f'PORTS={ports}']),
             '-s', 'head_select_sim'],
            ['xsim', 'head_select_sim', '-runall'],
        ]
        logs = []
        for args in commands:
            result = subprocess.run([str(VIVADO / args[0]), *args[1:]], cwd=directory,
                                    capture_output=True, text=True)
            log = result.stdout + result.stderr
            logs.append(log)
            if result.returncode or 'Fatal:' in log or 'FATAL' in log:
                (directory / 'run.log').write_text(''.join(logs))
                raise RuntimeError(f'PORTS={ports} {args[0]} failed: {log[-3000:]}')
        full_log = ''.join(logs)
        (directory / 'run.log').write_text(full_log)
        pattern = (r'PASS: (\d+) partition controller commands' if ports == 2 else
                   rf'PASS: PORTS={ports} (\d+) partition controller commands')
        match = re.search(pattern, full_log)
        expected = EXPECTED[ports]
        if not match or int(match[1]) != expected:
            raise RuntimeError(f'PORTS={ports} incomplete: {full_log[-3000:]}')
        counts[str(ports)] = expected
        print(f'PASS: PORTS={ports} {expected} controller commands', flush=True)
    if hashes != {name: sha256(ROOT / name) for name in tracked}:
        raise RuntimeError('Source drift during simulation')
    receipt = {'passed': True, 'commands': counts, 'sources': hashes,
               'logs_sha256': {str(ports): sha256(OUT / str(ports) / 'run.log')
                               for ports in PORTS}}
    (OUT / 'results.json').write_text(json.dumps(receipt, indent=2) + '\n')


if __name__ == '__main__':
    main()
