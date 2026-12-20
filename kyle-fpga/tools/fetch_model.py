#!/usr/bin/env python3
"""Fetch immutable, SHA-256-verified model assets; never execute remote code."""
import argparse
import hashlib
import json
from pathlib import Path
import urllib.request

if __package__:
    from .model_image import sha256
else:
    from model_image import sha256

ROOT = Path(__file__).resolve().parents[1]


def fetch(destination, names=None):
    lock = json.loads((ROOT / 'model/source.lock.json').read_text())
    destination.mkdir(parents=True, exist_ok=True)
    for entry in lock['files']:
        if names is not None and entry['name'] not in names:
            continue
        path = destination / entry['name']
        if (path.exists() and path.stat().st_size == entry['bytes']
                and sha256(path) == entry['sha256']):
            print(f'Verified {path}', flush=True)
            continue
        url = (f"https://huggingface.co/{lock['repository']}/resolve/"
               f"{lock['revision']}/{entry['name']}?download=true")
        partial = path.with_suffix(path.suffix + '.partial')
        print(f'Downloading {entry["name"]} ({entry["bytes"]:,} bytes)', flush=True)
        try:
            digest = hashlib.sha256()
            with urllib.request.urlopen(url, timeout=60) as response, partial.open('wb') as out:
                while chunk := response.read(8 * 1024 * 1024):
                    digest.update(chunk)
                    out.write(chunk)
            if partial.stat().st_size != entry['bytes'] or digest.hexdigest() != entry['sha256']:
                raise ValueError(f'Size or SHA-256 mismatch: {entry["name"]}')
            partial.replace(path)
        finally:
            partial.unlink(missing_ok=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / '.cache/model')
    fetch(parser.parse_args().output)
