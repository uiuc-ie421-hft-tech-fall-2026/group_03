"""Run and independently verify autonomous PL generation on the Kria."""
import argparse
import json
from pathlib import Path
import subprocess

try:
    from .model_image import verify_image, sha256
except ImportError:
    from model_image import verify_image, sha256


CASES = [(0, 0, 8, 5), (1, 0, 4, 5), (1, 4, 4, 9), (2, 0, 3, 5), (2, 4, 4, 9)]


def validate_result(result, manifest):
    records = result.get('records', [])
    if not result.get('passed') or result.get('errors') != 0 or result.get('hidden_errors') != 0 or len(records) != len(CASES):
        return False
    for record, (scenario, first, count, boundary) in zip(records, CASES):
        want = dict(scenario=scenario, first_reference_output=first, requested=count,
                    tokens=manifest['generated_tokens'][first:first+count], status=258,
                    append_position=boundary+count, processing_position=boundary+count-1,
                    kv_prefix=boundary+count-1, prompt_boundary=boundary, errors=0)
        if any(record.get(k) != v for k, v in want.items()):
            return False
        if record.get('cycles', 0) <= 0 or record.get('interrupts', 0) <= 0 or record.get('first_token_seconds', 0) <= 0:
            return False
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('fixtures', type=Path)
    parser.add_argument('model', type=Path)
    parser.add_argument('results', type=Path)
    parser.add_argument('--benchmark', type=Path, default=Path(__file__).resolve().parents[1] / 'ps/generation_bench')
    args = parser.parse_args()
    args.results.parent.mkdir(parents=True, exist_ok=True)
    args.results.unlink(missing_ok=True)
    for i in range(3):
        Path(str(args.results)+f'.scenario{i}.bin').unlink(missing_ok=True)
    manifest_path = args.fixtures / 'manifest.json'
    manifest = json.loads(manifest_path.read_text())
    model = verify_image(args.model)
    if (manifest['abi_version'] != 1 or manifest['model_image_sha256'] != model['image_sha256'] or
            len(manifest['prompt']) != 5 or len(manifest['generated_tokens']) != 8 or
            Path(manifest['file']).name != manifest['file'] or manifest['bytes'] != 5204):
        raise ValueError('Autonomous generation fixture contract mismatch')
    fixture = args.fixtures / manifest['file']
    if fixture.stat().st_size != 5204 or sha256(fixture) != manifest['sha256']:
        raise ValueError('Autonomous generation fixture hash mismatch')
    process = subprocess.run([str(args.benchmark), str(args.results), str(args.model/'model.bin'), str(fixture)])
    result = json.loads(args.results.read_text())
    complete = process.returncode == 0 and validate_result(result, manifest) and result['model_verified_bytes'] == model['model_bytes']
    captures = []
    for i in range(3):
        path = Path(str(args.results)+f'.scenario{i}.bin')
        if not path.exists():
            complete = False
            continue
        match = path.read_bytes() == fixture.read_bytes()[84:]
        complete = complete and match
        captures.append(dict(file=path.name, sha256=sha256(path), bytes=path.stat().st_size, exact_match=match))
    result.update(passed=bool(complete), captures=captures, fixture_manifest_sha256=sha256(manifest_path),
                  model_image_sha256=model['image_sha256'], benchmark_sha256=sha256(args.benchmark),
                  verifier_sha256=sha256(Path(__file__)), boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                  scope='Physical autonomous PL prefill/decode, pause/resume and second prompt; fixed token fixtures, not tokenizer/chatbot')
    args.results.write_text(json.dumps(result, indent=2)+'\n')
    if not complete:
        raise SystemExit('Autonomous generation verification failed; inspect records and captures')


if __name__ == '__main__':
    main()
