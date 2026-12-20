"""Package audited full-vocabulary LM-head inputs and exact expected outputs."""
import argparse
import json
from pathlib import Path
import struct

import numpy as np

from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.numerical import bf16_float


def generate(reference_root, output):
    output.mkdir(parents=True, exist_ok=True)
    (output / 'manifest.json').unlink(missing_ok=True)
    provenance = {}

    def checked(directory, filename, key, success):
        receipt = reference_root / directory / 'results.json'
        result = json.loads(receipt.read_text())
        if not result[success]:
            raise ValueError(f'Incomplete reference: {receipt}')
        for name, digest in result['sources'].items():
            if sha256(reference_root / name) != digest or sha256(ROOT / name) != digest:
                raise ValueError(f'Stale reference source: {name}')
        path = reference_root / directory / filename
        if sha256(path) != result[key]:
            raise ValueError(f'Stale reference vectors: {path}')
        provenance[str(receipt.relative_to(reference_root))] = sha256(receipt)
        provenance[str(path.relative_to(reference_root))] = sha256(path)
        return result, path

    full, full_path = checked('build/reference/full_model', 'model_vectors.npz', 'vectors_sha256', 'passed')
    audit, exact_path = checked('build/lm_head_full_audit', 'exact_logits.npz', 'exact_logits_sha256', 'completed')
    decode, decode_path = checked('build/lm_head_decode_audit', 'vectors.npz', 'vectors_sha256', 'completed')
    if not audit['all_winners_match'] or not decode['all_choices_match']:
        raise ValueError('Audited greedy choices disagree')
    for result in (audit, decode):
        if result['reference_sha256'] != full['vectors_sha256'] or result['checkpoint_sha256'] != full['checkpoint_sha256']:
            raise ValueError('Audits refer to different model/reference')
    model_manifest = reference_root / 'build/model/manifest.json'
    model = json.loads(model_manifest.read_text())
    if sha256(reference_root / 'build/model/model.bin') != model['image_sha256']:
        raise ValueError('Packed model image hash mismatch')
    provenance['build/model/manifest.json'] = sha256(model_manifest)
    fixtures = []

    def emit(name, hidden, logits, cpu_logits):
        if hidden.shape != (2560,) or logits.shape != (128256,) or cpu_logits.shape != logits.shape:
            raise ValueError('Unexpected fixture geometry')
        values = bf16_float(logits)
        if np.isnan(values).any():
            raise ValueError('NaN logits cannot define a greedy fixture')
        token = int(np.argmax(values))
        if token != int(np.argmax(bf16_float(cpu_logits))):
            raise ValueError('Fixture greedy choices disagree')
        path = output / f'{name}.bin'
        header = struct.pack('<8s6I', b'BNTHED1\0', 2560, 128256, token, int(logits[token]), 0, 0)
        path.write_bytes(header + hidden.astype('<u2').tobytes() + logits.astype('<u2').tobytes())
        fixtures.append(dict(file=path.name, sha256=sha256(path), bytes=path.stat().st_size,
                             selected_token=token, selected_logit=int(logits[token]),
                             cpu_logit_differences=int(np.count_nonzero(logits != cpu_logits))))

    with np.load(full_path) as vectors, np.load(exact_path) as exact:
        for pos in range(len(full['tokens'])):
            emit(f'prompt{pos}', vectors['final_norm.streamed'][0, pos], exact['logits'][pos],
                 vectors['logits.streamed'][0, pos])
    with np.load(decode_path) as vectors:
        for step in range(len(decode['generated_tokens'])):
            emit(f'decode{step}', vectors['hidden'][step], vectors['exact_logits'][step], vectors['cpu_logits'][step])
    prompt_path = output / 'prompt.tokens'
    prompt_path.write_bytes(struct.pack('<8sI', b'BNTPRM1\0', len(decode['prompt'])) +
                            struct.pack(f"<{len(decode['prompt'])}I", *decode['prompt']))
    manifest = dict(abi_version=1, fixtures=fixtures, provenance=provenance,
                    prompt=dict(file=prompt_path.name, bytes=prompt_path.stat().st_size,
                                sha256=sha256(prompt_path), tokens=decode['prompt']),
                    decode_fixtures=[f'decode{i}.bin' for i in range(len(decode['generated_tokens']))],
                    model_image_sha256=model['image_sha256'],
                    generator_sha256=sha256(ROOT / 'tools/head_board_fixtures.py'),
                    scope='Standalone head fixtures; no physical verification or decoder chaining implied')
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference-root', type=Path, default=ROOT)
    parser.add_argument('--output', type=Path, default=ROOT / 'build/head_fixtures')
    args = parser.parse_args()
    result = generate(args.reference_root.resolve(), args.output.resolve())
    print(f"Prepared {len(result['fixtures'])} full-vocabulary head fixtures")


if __name__ == '__main__':
    main()
