#!/usr/bin/env python3
"""Validate the packed model, load/verify reserved DDR, and record provenance."""
import argparse
import json
import os
from pathlib import Path
import subprocess
try:
    from .model_image import verify_image,sha256
except ImportError:
    from model_image import verify_image,sha256

ROOT=Path(__file__).resolve().parents[1]


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command',choices=['check','load','verify'])
    parser.add_argument('model',type=Path)
    parser.add_argument('--results',type=Path)
    parser.add_argument('--resident-marker',type=Path,help='Publish identity after successful full DDR verification')
    args=parser.parse_args()
    if args.command!='check':
        if os.geteuid()!=0: parser.error('DDR loading/verification must run as root on the board')
        if args.results is None: parser.error('--results is required for DDR operations')
        args.results.parent.mkdir(parents=True,exist_ok=True)
        args.results.unlink(missing_ok=True)
    manifest=verify_image(args.model)
    print(f'PASS: model image, header and all {len(manifest["tensors"])} tensor hashes match the pinned manifest',flush=True)
    if args.command=='check': return
    # A receipt is evidence for this invocation, never a cache-validity token.
    partial=args.results.with_suffix('.partial.json')
    partial.unlink(missing_ok=True)
    try:
        command=[str(ROOT/'ps/model_load'),args.command,str(args.model/'model.bin'),str(partial)]
        if args.resident_marker: command.append(str(args.resident_marker))
        subprocess.run(command,check=True)
        if sha256(args.model/'model.bin')!=manifest['image_sha256']:
            raise ValueError('Model file changed during DDR operation')
        result=json.loads(partial.read_text())
        result.update(image_sha256=manifest['image_sha256'],manifest_sha256=sha256(args.model/'manifest.json'),
                      tensors_verified=len(manifest['tensors']),kv_initialized=False,
                      boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip())
        partial.write_text(json.dumps(result,indent=2)+'\n')
        partial.replace(args.results)
    finally:
        partial.unlink(missing_ok=True)


if __name__=='__main__': main()
