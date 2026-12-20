"""Verify layer fixture/model files and run the physical PL layer benchmark."""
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
    parser.add_argument('--benchmark', type=Path, default=Path(__file__).resolve().parents[1] / 'ps/layer_bench')
    args = parser.parse_args()
    args.results.parent.mkdir(parents=True, exist_ok=True)
    args.results.unlink(missing_ok=True)
    manifest_bytes = (args.fixtures / 'manifest.json').read_bytes()
    manifest = json.loads(manifest_bytes)
    verify_image(args.model)
    model = json.loads((args.model / 'manifest.json').read_text())
    if model['image_sha256'] != manifest['model_image_sha256'] or len(manifest['fixtures']) != 5:
        raise ValueError('Layer fixture model/sequence mismatch')
    paths = []
    for position, fixture in enumerate(manifest['fixtures']):
        name = fixture['file']
        if Path(name).name != name or fixture['position'] != position:
            raise ValueError('Invalid layer fixture sequence')
        path = args.fixtures / name
        if path.stat().st_size != fixture['bytes'] or sha256(path) != fixture['sha256']:
            raise ValueError(f'Layer fixture hash mismatch: {name}')
        paths.append(str(path))
    subprocess.run([str(args.benchmark), str(args.results), str(args.model / 'model.bin'), *paths], check=True)
    result = json.loads(args.results.read_text())
    if not result['passed'] or len(result['records']) != 5 or result['compared_elements'] != 294400 or \
            [r['position'] for r in result['records']] != list(range(5)) or \
            result['model_verified_bytes'] != model['model_bytes']:
        raise ValueError('Incomplete physical layer verification')
    result.update(reference_sha256=manifest['reference_sha256'], model_image_sha256=model['image_sha256'],
                  fixture_manifest_sha256=hashlib.sha256(manifest_bytes).hexdigest(),
                  simulation_results_sha256=manifest['simulation_results_sha256'],
                  boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                  scope='Physical resident layer 0, five sequential tokens; not full-model inference')
    args.results.write_text(json.dumps(result, indent=2) + '\n')


if __name__ == '__main__':
    main()
