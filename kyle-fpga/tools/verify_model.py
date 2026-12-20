#!/usr/bin/env python3
"""Compare every packed tensor against the pinned source, including weight order."""
import argparse
import hashlib
import json
from pathlib import Path
import struct

import numpy as np

from tools.fetch_model import sha256
from tools.model_spec import ROOT, MODEL_ABI, config, layout, validate_header
from tools.pack_model import read_header


def verify(source, output, abi_version=MODEL_ABI):
    if abi_version==2:
        # The radix-3 oracle derives each source column independently of the packer.
        from tools.radix3_model import verify as verify_radix3
        return verify_radix3(source,output)
    if abi_version!=1: raise ValueError('Unsupported model image ABI')
    lock = json.loads((ROOT / 'model/source.lock.json').read_text())
    entry = next(e for e in lock['files'] if e['name'] == 'model.safetensors')
    if source.stat().st_size != entry['bytes'] or sha256(source) != entry['sha256']:
        raise ValueError('Source checkpoint checksum mismatch')
    manifest = json.loads((output / 'manifest.json').read_text())
    if manifest['source'] != lock or manifest['config'] != config():
        raise ValueError('Manifest provenance/configuration mismatch')
    expected = layout(abi_version=1)
    for key in expected:
        actual = manifest[key]
        if key == 'tensors':
            actual = [{k: v for k, v in t.items() if k != 'sha256'} for t in actual]
        if actual != expected[key]:
            raise ValueError(f'Manifest contract mismatch: {key}')
    image = output / 'model.bin'
    if image.stat().st_size != expected['model_bytes'] or sha256(image) != manifest['image_sha256']:
        raise ValueError('Image size/checksum mismatch')
    header, start = read_header(source)
    validate_header(header, config())
    with source.open('rb') as src, image.open('rb') as dst:
        image_header = struct.pack('<8sIIQQQ', b'BITNET1\0', 1, len(expected['tensors']),
                                   expected['model_bytes'], expected['kv_cache']['offset'],
                                   expected['kv_cache']['bytes'])
        if dst.read(4096) != image_header.ljust(4096, b'\0'):
            raise ValueError('Image ABI header mismatch')
        for t in manifest['tensors']:
            e = header[t['name']]
            src.seek(start + e['data_offsets'][0])
            dst.seek(t['offset'])
            if t['format'] == 'ternary_u2_rowmajor':
                original = np.frombuffer(src.read(t['bytes']), np.uint8).reshape(e['shape'])
                raw = dst.read(t['bytes'])
                if hashlib.sha256(raw).hexdigest() != t['sha256']:
                    raise ValueError(f'Tensor checksum mismatch: {t["name"]}')
                packed = np.frombuffer(raw, np.uint8).reshape(t['shape'][0], -1)
                # Compare directly by plane and column lane, independently of the packer.
                for plane in range(4):
                    quarter = packed[plane * e['shape'][0]:(plane + 1) * e['shape'][0]]
                    for lane in range(4):
                        a = (original[:, lane::4] >> (2 * plane)) & 3
                        b = (quarter >> (2 * lane)) & 3
                        if np.any(a == 3) or not np.array_equal(a, b):
                            raise ValueError(f'Weight mismatch: {t["name"]}')
            else:
                digest = hashlib.sha256()
                remaining = t['bytes']
                while remaining:
                    n = min(remaining, 8 * 1024**2)
                    a, b = src.read(n), dst.read(n)
                    if len(a) != n or a != b:
                        raise ValueError(f'BF16 tensor mismatch: {t["name"]}')
                    digest.update(b)
                    remaining -= n
                if digest.hexdigest() != t['sha256']:
                    raise ValueError(f'Tensor checksum mismatch: {t["name"]}')
    print(f'PASS: all {len(manifest["tensors"])} tensors match the pinned checkpoint exactly')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / '.cache/model/model.safetensors')
    parser.add_argument('--output', type=Path, default=ROOT / 'build/model')
    parser.add_argument('--abi-version',type=int,choices=(1,2),default=MODEL_ABI)
    args = parser.parse_args()
    verify(args.source, args.output,args.abi_version)
