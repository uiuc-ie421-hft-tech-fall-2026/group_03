"""Package the audited prompt, eight outputs and final hidden state for PL generation."""
import argparse
import hashlib
import json
from pathlib import Path
import struct

from tools.fetch_model import sha256
from tools.head_board_fixtures import generate as head_generate
from tools.model_spec import ROOT


def generate(reference_root, output):
    output.mkdir(parents=True, exist_ok=True)
    (output / 'manifest.json').unlink(missing_ok=True)
    head = head_generate(reference_root, ROOT / 'build/head_fixtures')
    by_name = {f['file']: f for f in head['fixtures']}
    selected = [by_name[name]['selected_token'] for name in head['decode_fixtures']]
    prompt = head['prompt']['tokens']
    if len(prompt) != 5 or len(selected) != 8:
        raise ValueError('Generation benchmark requires the five-token/eight-output trace')
    last = ROOT / 'build/head_fixtures' / head['decode_fixtures'][-1]
    hidden = last.read_bytes()[32:5152]
    path = output / 'sequence.bin'
    path.write_bytes(struct.pack('<8s6I', b'BNTGEN1\0', 5, 8, 2560, 0, 0, 0) +
                     struct.pack('<13I', *prompt, *selected) + hidden)
    manifest = dict(abi_version=1, file=path.name, bytes=path.stat().st_size, sha256=sha256(path),
                    prompt=prompt, generated_tokens=selected, final_hidden_sha256=hashlib.sha256(hidden).hexdigest(),
                    model_image_sha256=head['model_image_sha256'],
                    head_manifest_sha256=sha256(ROOT / 'build/head_fixtures/manifest.json'),
                    provenance=head['provenance'], generator_sha256=sha256(ROOT / 'tools/generation_board_fixtures.py'),
                    scope='Comparison-only fixtures for autonomous PL generation; no physical verification implied')
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference-root', type=Path, default=ROOT)
    parser.add_argument('--output', type=Path, default=ROOT / 'build/generation_fixtures')
    args = parser.parse_args()
    generate(args.reference_root.resolve(), args.output.resolve())
    print('Prepared audited autonomous generation sequence')


if __name__ == '__main__':
    main()
