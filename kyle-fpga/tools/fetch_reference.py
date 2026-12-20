#!/usr/bin/env python3
"""Fetch the hash-pinned reference sources used by the numerical oracle."""
import argparse
import hashlib
import json
from pathlib import Path
import urllib.request

ROOT=Path(__file__).resolve().parents[1]


def fetch(check=False):
    lock=json.loads((ROOT/'model/source.lock.json').read_text())
    destination=ROOT/'.cache/upstream'
    destination.mkdir(parents=True,exist_ok=True)
    for entry in lock['reference_files']:
        path=destination/Path(entry['path']).name
        def valid(data):
            return len(data)==entry['bytes'] and hashlib.sha256(data).hexdigest()==entry['sha256']
        if path.exists() and valid(path.read_bytes()):
            continue
        if check:
            raise ValueError(f'Missing/stale reference source: {path}')
        url=f'https://raw.githubusercontent.com/{lock["reference_repository"]}/{lock["reference_revision"]}/src/transformers/{entry["path"]}'
        data=urllib.request.urlopen(url,timeout=30).read()
        if not valid(data):
            raise ValueError(f'Reference hash mismatch: {entry["path"]}')
        temporary=path.with_suffix('.partial')
        temporary.write_bytes(data)
        temporary.replace(path)
    return destination


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    fetch(args.check)
    print('PASS: pinned reference sources verified')
