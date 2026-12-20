"""Compare physical head latency only after independently checking captured logits."""
import argparse
import hashlib
import json
from pathlib import Path
from statistics import mean

from tools.board_head import validate_result

ROOT = Path(__file__).resolve().parents[1]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def checked_run(path, fixtures):
    manifest_path = fixtures/'manifest.json'
    manifest = json.loads(manifest_path.read_text())
    result = json.loads(path.read_text())
    if (not validate_result(result, manifest['fixtures']) or result['decoder_chained'] or
            result['clock_hz'] != 100000000 or result['model_verified_bytes'] != 1179783168 or
            result['fixture_manifest_sha256'] != sha(manifest_path) or
            result['model_image_sha256'] != manifest['model_image_sha256']):
        raise ValueError('Unverified, mismatched or non-standalone head measurement')
    captures = result['captures']
    if len(captures) != len(manifest['fixtures']):
        raise ValueError('Missing/extra captured vocabulary logits')
    for index, fixture in enumerate(manifest['fixtures']):
        if Path(fixture['file']).name != fixture['file']:
            raise ValueError('Invalid fixture path')
        reference = fixtures/fixture['file']
        expected_name = path.name + f'.fixture{index}.bin'
        capture = captures[index]
        local = path.parent/expected_name
        if (sha(reference) != fixture['sha256'] or
                capture['file'] != expected_name or capture['exact_match'] is not True or
                capture['bytes'] != 256512 or sha(local) != capture['sha256'] or
                local.read_bytes() != reference.read_bytes()[5152:]):
            raise ValueError(f'Captured logits do not match pinned fixture {index}')
    rows = [r for r in result['records'] if not r['capture']]
    ports = 2 if result['capabilities'] & 16384 else 1
    if any(r['cycles']*ports < r['read_beats'] for r in rows):
        raise ValueError('Reported throughput exceeds the physical interface ceiling')
    times = [r['cycles']/result['clock_hz'] for r in rows]
    return dict(capabilities=result['capabilities'], fixtures=len(rows),
                mean_seconds=mean(times), min_seconds=min(times), max_seconds=max(times),
                mean_host_seconds=mean(r['host_seconds'] for r in rows),
                read_bytes=rows[0]['read_beats']*16,
                mean_read_bytes_per_second=mean(r['read_beats']*16/t for r, t in zip(rows, times)),
                checked_capture_sha256=[c['sha256'] for c in captures],
                model_image_sha256=result['model_image_sha256'], boot_id=result['boot_id'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('before', type=Path)
    parser.add_argument('after', type=Path)
    parser.add_argument('--fixtures', type=Path, default=ROOT/'build/head_fixtures')
    parser.add_argument('--output', type=Path, default=ROOT/'build/head-performance-comparison.json')
    args = parser.parse_args()
    before, after = [checked_run(p, args.fixtures) for p in (args.before, args.after)]
    if before['checked_capture_sha256'] != after['checked_capture_sha256']:
        raise ValueError('Before/after captured logits differ')
    result = dict(before=before, after=after, head_speedup=before['mean_seconds']/after['mean_seconds'],
                  sources={str(p): sha(p) for p in
                           (args.before, args.after, args.fixtures/'manifest.json', Path(__file__))},
                  scope='Standalone full-vocabulary head, capture disabled for timing. All captured '
                        'logits checked against the same pinned fixtures. Model load/readback excluded. '
                        'This is not autonomous generation or context-dependent decode performance.')
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2)+'\n')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
