"""Exercise decoder benchmark transport against a synthetic MMIO replay peer."""
import json
import os
from pathlib import Path
import subprocess

from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    out = ROOT / 'build/decoder_bench_test'
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    sources = ['ps/decoder_bench.c', 'tests/decoder_bench_peer.c', 'tools/sim_decoder_bench.py',
               'ps/board_config.h', 'ps/model_config.h', 'ps/uio_control.h',
               'ps/model_memory.h', 'ps/reserved_memory.h']
    hashes = {p: sha256(ROOT / p) for p in sources}
    binary = out / 'decoder_bench_peer'
    subprocess.run(['cc', '-O2', '-std=c11', '-Wall', '-Wextra', '-Werror', '-I', str(ROOT / 'ps'),
                    str(ROOT / 'ps/decoder_bench.c'), str(ROOT / 'tests/decoder_bench_peer.c'),
                    '-o', str(binary)], check=True)
    # The replay peer does not read model contents; production links the actual
    # model/reservation/UIO implementation and verifies complete resident DDR.
    model = out / 'unused-model.bin'
    model.write_bytes(b'replay peer only\n')
    fixtures = ROOT / 'build/decoder_fixtures'
    manifest = json.loads((fixtures / 'manifest.json').read_text())
    for fixture in manifest['fixtures']:
        if sha256(fixtures / fixture['file']) != fixture['sha256']:
            raise ValueError('Stale decoder fixture')
    records = []
    for mode, name in enumerate(['success', 'corrupt_output', 'missed_capture', 'corrupt_guard']):
        result = out / f'{name}.json'
        process = subprocess.run([str(binary), str(result), str(model),
                                  *[str(fixtures / f'token{p}.bin') for p in range(5)]],
                                 env={**os.environ, 'DECODER_PEER_MODE': str(mode),
                                      'DECODER_PEER_FIXTURES': str(fixtures)}, capture_output=True, text=True)
        (out / f'{name}.log').write_text(process.stdout + process.stderr)
        if process.returncode != (0 if mode == 0 else 1):
            raise ValueError(f'{name}: unexpected process result; inspect {name}.log')
        data = json.loads(result.read_text())
        if data['passed'] != (mode == 0) or data['model_before_seconds'] != 1 or data['model_after_seconds'] != 1:
            raise ValueError(f'{name}: incorrect result/cleanup')
        if mode == 0 and (data['compared_elements'] != 985600 or len(data['records']) != 5):
            raise ValueError('Incomplete success-path comparison coverage')
        if mode == 2 and not data['missed_captures']:
            raise ValueError('A missed buffer window was accepted')
        if mode in (1, 3) and (not data['errors'] or data['missed_captures']):
            raise ValueError('Corruption was not identified separately from missed capture')
        records.append(dict(case=name, expected_exit=process.returncode, result=data))
        print(f'PASS: {name}')
    if any(sha256(ROOT / p) != h for p, h in hashes.items()):
        raise ValueError('Benchmark test sources changed during execution')
    record = dict(passed=True, cases=records, sources=hashes,
                  fixture_manifest_sha256=sha256(fixtures / 'manifest.json'),
                  scope='PS benchmark transport with synthetic MMIO replay; not FPGA arithmetic or physical verification')
    (out / 'results.json').write_text(json.dumps(record, indent=2) + '\n')


if __name__ == '__main__':
    main()
