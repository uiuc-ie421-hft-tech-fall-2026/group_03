"""Verify full-model fixtures and run the physical token-ID decoder benchmark."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

try:
    from .model_image import verify_image, sha256
except ImportError:
    from model_image import verify_image, sha256


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('fixtures', type=Path)
    parser.add_argument('model', type=Path)
    parser.add_argument('results', type=Path)
    parser.add_argument('--benchmark', type=Path, default=Path(__file__).resolve().parents[1] / 'ps/decoder_bench')
    args = parser.parse_args()
    args.results.parent.mkdir(parents=True, exist_ok=True)
    args.results.unlink(missing_ok=True)
    # Remove only this benchmark's old captured outputs, so failed preflight
    # cannot be confused with an earlier successful run.
    for pos in range(5):
        Path(str(args.results) + f'.token{pos}.bin').unlink(missing_ok=True)
    manifest_bytes = (args.fixtures / 'manifest.json').read_bytes()
    manifest = json.loads(manifest_bytes)
    verify_image(args.model)
    model = json.loads((args.model / 'manifest.json').read_text())
    if model['image_sha256'] != manifest['model_image_sha256'] or len(manifest['fixtures']) != 5:
        raise ValueError('Decoder fixture model/sequence mismatch')
    paths = []
    for position, fixture in enumerate(manifest['fixtures']):
        name = fixture['file']
        if Path(name).name != name or fixture['position'] != position or fixture['bytes'] != 240672:
            raise ValueError('Invalid decoder fixture sequence')
        path = args.fixtures / name
        if path.stat().st_size != fixture['bytes'] or sha256(path) != fixture['sha256']:
            raise ValueError(f'Decoder fixture hash mismatch: {name}')
        paths.append(str(path))
    process = subprocess.run([str(args.benchmark), str(args.results), str(args.model / 'model.bin'), *paths])
    result = json.loads(args.results.read_text())
    complete = (result['passed'] and len(result['records']) == 5 and result['compared_elements'] == 985600 and
                result['rejected_descriptors'] == 5 and not result['errors'] and not result['missed_captures'] and
                result['model_verified_bytes'] == model['model_bytes'] and
                [r['position'] for r in result['records']] == list(range(5)) and
                [r['token'] for r in result['records']] == [f['token'] for f in manifest['fixtures']] and
                all(r['passed'] and r['status'] == 2 and not r['detail'] for r in result['records']))
    result.update(passed=bool(complete and process.returncode == 0),
                  reference_sha256=manifest['reference_sha256'], model_image_sha256=model['image_sha256'],
                  fixture_manifest_sha256=hashlib.sha256(manifest_bytes).hexdigest(),
                  boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                  scope='Physical token-ID embedding, all 30 layers, final norm and KV comparisons; '
                        'no LM head, generated token selection or chatbot')
    result['captures'] = []
    for pos in range(len(result['records'])):
        path = Path(str(args.results) + f'.token{pos}.bin')
        if path.stat().st_size != 163840:
            raise ValueError('Incomplete decoder capture')
        result['captures'].append(dict(file=path.name, bytes=path.stat().st_size, sha256=sha256(path)))
    args.results.write_text(json.dumps(result, indent=2) + '\n')
    if not result['passed']:
        raise SystemExit('Physical decoder verification failed; inspect result records and captures')


if __name__ == '__main__':
    main()
