#!/usr/bin/env python3
"""Verify transferred attention fixtures and run the physical PL benchmark."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('fixtures',type=Path)
    parser.add_argument('results',type=Path)
    parser.add_argument('--benchmark',type=Path,
                        default=Path(__file__).resolve().parents[1]/'ps/attention_bench')
    args=parser.parse_args()
    args.results.parent.mkdir(parents=True,exist_ok=True)
    args.results.unlink(missing_ok=True)
    manifest_bytes=(args.fixtures/'manifest.json').read_bytes()
    manifest=json.loads(manifest_bytes)
    paths=[]
    for fixture in manifest['fixtures']:
        name=fixture['file']
        if Path(name).name!=name: raise ValueError('Fixture filename must be local')
        path=args.fixtures/name
        if path.stat().st_size!=fixture['bytes'] or hashlib.sha256(path.read_bytes()).hexdigest()!=fixture['sha256']:
            raise ValueError(f'Fixture hash mismatch: {name}')
        paths.append(str(path))
    if not paths: raise ValueError('Empty attention fixture list')
    subprocess.run([str(args.benchmark),str(args.results),*paths],check=True)
    result=json.loads(args.results.read_text())
    if not result['passed'] or len(result['records'])!=len(paths):
        raise ValueError('Incomplete attention results')
    result.update(reference_sha256=manifest['reference_sha256'],
                  fixture_manifest_sha256=hashlib.sha256(manifest_bytes).hexdigest(),
                  boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                  scope='Physical single-head attention; no complete layer or inference')
    args.results.write_text(json.dumps(result,indent=2)+'\n')


if __name__=='__main__': main()
