"""Package full-model CPU outputs for token-ID-only physical decoder tests."""
import argparse
import json
from pathlib import Path
import struct

import numpy as np

from tools.fetch_model import sha256
from tools.model_spec import ROOT


def generate(output):
    reference = ROOT / 'build/reference/full_model'
    result_path = reference / 'results.json'
    result = json.loads(result_path.read_text())
    vectors_path = reference / 'model_vectors.npz'
    if not result['passed'] or sha256(vectors_path) != result['vectors_sha256']:
        raise ValueError('Full-model reference incomplete or stale')
    for path, digest in result['sources'].items():
        if sha256(ROOT / path) != digest:
            raise ValueError(f'Reference source changed: {path}')
    manifest = json.loads((ROOT / 'build/model/manifest.json').read_text())
    image = ROOT / 'build/model/model.bin'
    if sha256(image) != manifest['image_sha256']:
        raise ValueError('Packed model image hash mismatch')
    tokens = result['tokens']
    if len(tokens) != 5 or len(result['layers']) != 30:
        raise ValueError('Physical decoder fixture contract requires five tokens and thirty layers')
    output.mkdir(parents=True, exist_ok=True)
    (output / 'manifest.json').unlink(missing_ok=True)
    fixtures = []
    with np.load(vectors_path) as vectors, image.open('rb') as model:
        for pos, token in enumerate(tokens):
            # Payloads are comparison-only. The PS sends this token ID to PL;
            # it must never copy this expected embedding into the input buffer.
            hidden = [vectors['embeddings'][pos]]
            for layer in range(30):
                hidden.append(vectors[f'layer{layer}.streamed'][0, pos])
            hidden.append(vectors['final_norm.streamed'][0, pos])
            if any(row.shape != (2560,) for row in hidden):
                raise ValueError('Unexpected hidden-vector geometry')
            model.seek(4096 + token * 5120)
            if model.read(5120) != hidden[0].astype('<u2').tobytes():
                raise ValueError('CPU embedding differs from packed resident row')
            header = struct.pack('<8s6I', b'BNTDEC1\0', token, pos, 32, 30, 2560, 0)
            payload = b''.join(row.astype('<u2').tobytes() for row in hidden)
            for layer in range(30):
                for kind in ('keys', 'values'):
                    cache = vectors[f'layer{layer}.{kind}'][0, :, pos, :]
                    if cache.shape != (5, 128):
                        raise ValueError('Unexpected cache-vector geometry')
                    payload += cache.astype('<u2').tobytes()
            path = output / f'token{pos}.bin'
            path.write_bytes(header + payload)
            fixtures.append(dict(file=path.name, token=token, position=pos,
                                 bytes=path.stat().st_size, sha256=sha256(path)))
    packaged = dict(abi_version=1, fixtures=fixtures,
                    model_image_sha256=manifest['image_sha256'],
                    reference_sha256=result['vectors_sha256'],
                    reference_results_sha256=sha256(result_path),
                    generator_sha256=sha256(ROOT / 'tools/decoder_board_fixtures.py'),
                    hidden_elements_per_token=81920, new_cache_elements_per_token=38400,
                    scope='Comparison fixtures only; no physical verification implied')
    (output / 'manifest.json').write_text(json.dumps(packaged, indent=2) + '\n')
    return packaged


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'build/decoder_fixtures')
    args = parser.parse_args()
    result = generate(args.output)
    print(f"Prepared {len(result['fixtures'])} token-ID decoder fixtures")


if __name__ == '__main__':
    main()
