#!/usr/bin/env python3
"""Verify and activate a repository-built xmutil firmware package on the KV260."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
try:
    from tools.control_clock import check_input_clock, validate_clock
except ImportError:
    from control_clock import check_input_clock, validate_clock


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('package', type=Path)
    args = parser.parse_args()
    if os.geteuid() != 0:
        parser.error('Run as root on the board')
    manifest = json.loads((args.package / 'manifest.json').read_text())
    if manifest['application'] != 'bitnet-control':
        raise ValueError('Unsupported firmware application')
    validate_clock(manifest['clocks'],manifest['board']['pl_clock_hz'])
    input_hz=check_input_clock()
    print(f'PL0 input {input_hz} Hz; package control clock {manifest["board"]["pl_clock_hz"]} Hz',flush=True)
    files = manifest['files']
    if set(files) != {'bitnet-control.bit.bin', 'bitnet-control.dtbo', 'shell.json'}:
        raise ValueError('Unexpected package contents')
    for name, entry in files.items():
        path = args.package / name
        if path.stat().st_size != entry['bytes'] or sha(path) != entry['sha256']:
            raise ValueError(f'Package checksum mismatch: {name}')
    firmware = Path('/lib/firmware/xilinx/bitnet-control')
    # Do not reconfigure while a process has this UIO device open.
    for uio in Path('/sys/class/uio').glob('uio*'):
        if (uio / 'name').read_text().strip() == 'bitnet-control':
            check = subprocess.run(['fuser', '/dev/' + uio.name], capture_output=True)
            if check.returncode == 0:
                raise RuntimeError('The control UIO device is in use; stop the owning process first')
    firmware.mkdir(parents=True, exist_ok=True)
    for name in files:
        shutil.copyfile(args.package / name, firmware / name)
    shutil.copyfile(args.package / 'manifest.json', firmware / 'manifest.json')
    subprocess.run(['xmutil', 'listapps'], check=True)
    subprocess.run(['xmutil', 'unloadapp'], check=True)
    try:
        subprocess.run(['xmutil', 'loadapp', 'bitnet-control'], check=True)
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline:
            for uio in Path('/sys/class/uio').glob('uio*'):
                if (uio / 'name').read_text().strip() == 'bitnet-control':
                    base = int((uio / 'maps/map0/addr').read_text(), 0)
                    size = int((uio / 'maps/map0/size').read_text(), 0)
                    if base != manifest['board']['control_base'] or size != manifest['board']['control_bytes']:
                        raise RuntimeError('UIO address map does not match the package')
                    print(f'PASS: bitnet-control activated as /dev/{uio.name} at {base:#x}')
                    return
            time.sleep(0.1)
        raise RuntimeError('Firmware loaded but control UIO device did not appear')
    except Exception:
        subprocess.run(['xmutil', 'unloadapp'], check=False)
        subprocess.run(['xmutil', 'loadapp', 'k26-starter-kits'], check=False)
        raise


if __name__ == '__main__':
    main()
