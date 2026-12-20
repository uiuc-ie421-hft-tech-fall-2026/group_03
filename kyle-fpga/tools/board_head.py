"""Verify fixture provenance and collect physical full-vocabulary head results."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

try:
    from .model_image import verify_image, sha256
except ImportError:
    from model_image import verify_image, sha256


def validate_result(result, fixtures, prompt_length=0, head_ports=None):
    records = result.get('records', [])
    capabilities = result.get('capabilities')
    if type(capabilities) is not int or capabilities < 0 or not capabilities & 4096:
        return False
    if head_ports is None:
        head_ports = 2 if capabilities & 16384 else 1
    if type(head_ports) is not int or not 1 <= head_ports <= 4:
        return False
    if bool(capabilities & 16384) != (head_ports > 1):
        return False
    # Full vocabulary rows plus one 2560-BF16 activation load per port.
    expected_reads = (128256 + head_ports) * 320
    if (not result.get('passed') or result.get('errors') != 0 or
            result.get('compared_logits') != len(fixtures)*128256 or len(records) != 2*len(fixtures)):
        return False
    for index, fixture in enumerate(fixtures):
        for mode, capture in enumerate((True, False)):
            r = records[index*2+mode]
            want = dict(fixture=index, capture=capture, status=2, errors=0,
                        selected_token=fixture['selected_token'], selected_logit=fixture['selected_logit'],
                        read_beats=expected_reads, write_beats=16032 if capture else 0)
            if prompt_length:
                want['kv_prefix'] = prompt_length + index
                if r.get('decoder_cycles', 0) <= 0:
                    return False
            if any(r.get(k) != v for k, v in want.items()) or r.get('cycles', 0) <= 0:
                return False
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('fixtures', type=Path)
    parser.add_argument('model', type=Path)
    parser.add_argument('results', type=Path)
    parser.add_argument('--head-ports', type=int, choices=(1, 2, 3, 4), help='Expected port count from the source-matched firmware; defaults to legacy capability interpretation')
    parser.add_argument('--decoder', action='store_true', help='Use real PL decoder outputs and feed back PL selected tokens')
    parser.add_argument('--benchmark', type=Path, default=Path(__file__).resolve().parents[1] / 'ps/head_bench')
    args = parser.parse_args()
    args.results.parent.mkdir(parents=True, exist_ok=True)
    args.results.unlink(missing_ok=True)
    for path in args.results.parent.glob(args.results.name + '.fixture*.bin'):
        path.unlink()
    manifest_bytes = (args.fixtures / 'manifest.json').read_bytes()
    manifest = json.loads(manifest_bytes)
    model = verify_image(args.model)
    fixtures = manifest['fixtures']
    prompt_options = []
    prompt_length = 0
    if args.decoder:
        by_name = {f['file']: f for f in fixtures}
        fixtures = [by_name[name] for name in manifest['decode_fixtures']]
        prompt = manifest['prompt']
        if Path(prompt['file']).name != prompt['file']:
            raise ValueError('Invalid prompt filename')
        path = args.fixtures / prompt['file']
        if path.stat().st_size != prompt['bytes'] or sha256(path) != prompt['sha256']:
            raise ValueError('Prompt fixture hash mismatch')
        prompt_length = len(prompt['tokens'])
        prompt_options = ['--prompt', str(path)]
    if manifest['abi_version'] != 1 or not fixtures or model['image_sha256'] != manifest['model_image_sha256']:
        raise ValueError('Head fixture model/ABI mismatch')
    paths = []
    for fixture in fixtures:
        name = fixture['file']
        if Path(name).name != name or fixture['bytes'] != 261664:
            raise ValueError('Invalid head fixture')
        path = args.fixtures / name
        if path.stat().st_size != fixture['bytes'] or sha256(path) != fixture['sha256']:
            raise ValueError(f'Head fixture hash mismatch: {name}')
        paths.append(path)
    port_options = ['--head-ports', str(args.head_ports)] if args.head_ports is not None else []
    process = subprocess.run([str(args.benchmark), *port_options, *prompt_options, str(args.results), str(args.model / 'model.bin'), *map(str, paths)])
    result = json.loads(args.results.read_text())
    complete = (process.returncode == 0 and validate_result(result, fixtures, prompt_length, args.head_ports) and
                result.get('decoder_chained') == args.decoder and
                result['model_verified_bytes'] == model['model_bytes'])
    captures = []
    for index, fixture_path in enumerate(paths):
        path = Path(str(args.results) + f'.fixture{index}.bin')
        if not path.exists():
            complete = False
            continue
        data = path.read_bytes()
        match = data == fixture_path.read_bytes()[32+5120:]
        complete = complete and match
        captures.append(dict(file=path.name, bytes=len(data), sha256=sha256(path), exact_match=match))
        if args.decoder:
            path = Path(str(args.results) + f'.fixture{index}.hidden.bin')
            if not path.exists():
                complete = False
                continue
            data = path.read_bytes()
            match = data == fixture_path.read_bytes()[32:32+5120]
            complete = complete and match
            captures.append(dict(file=path.name, bytes=len(data), sha256=sha256(path), exact_match=match))
    result.update(passed=bool(complete), captures=captures,
                  expected_head_ports=args.head_ports if args.head_ports is not None else (2 if result['capabilities'] & 16384 else 1),
                  fixture_manifest_sha256=hashlib.sha256(manifest_bytes).hexdigest(),
                  benchmark_sha256=sha256(args.benchmark), verifier_sha256=sha256(Path(__file__)),
                  model_image_sha256=model['image_sha256'],
                  boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                  scope=('Physical PL decoder, BF16 LM head and greedy token feedback; PS schedules commands, no autonomous PL generation'
                         if args.decoder else 'Physical standalone BF16 LM head and greedy selection; fixture hidden inputs, no decoder chaining'))
    args.results.write_text(json.dumps(result, indent=2) + '\n')
    if not complete:
        raise SystemExit('Physical head verification failed; inspect results and captures')


if __name__ == '__main__':
    main()
