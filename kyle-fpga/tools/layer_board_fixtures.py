"""Package the verified layer simulation inputs/comparisons for PS transport."""
import argparse
import json
from pathlib import Path
import struct

from tools.fetch_model import sha256
from tools.model_spec import ROOT

LENGTHS = [2560, 2560, 640, 640, 2560, 640, 2560, 2560, 2560,
           2560, 2560, 6912, 6912, 6912, 6912, 6912, 2560, 2560]
OFFSETS = [0, 0x2000, 0x4000, 0x4800, 0x2000, 0x4000, 0x6000, 0x8000, 0xa000,
           0xc000, 0xe000, 0x10000, 0x14000, 0x18000, 0x1c000, 0x20000, 0x24000, 0xffffffff]


def beats(path):
    result = {}
    address = 0
    for line in path.read_text().splitlines():
        if line.startswith('@'):
            address = int(line[1:], 16)
        else:
            if address in result:
                raise ValueError('Duplicate fixture word')
            result[address] = int(line, 16).to_bytes(16, 'little')
            address += 1
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / 'build/layer_control_dma_sim')
    parser.add_argument('--output', type=Path, default=ROOT / 'build/layer_fixtures')
    args = parser.parse_args()
    results = json.loads((args.source / 'results.json').read_text())
    if not results['passed'] or results['verified_stages'] < 90 or results['verified_elements'] < 310400:
        raise ValueError('Run the complete-layer simulation first')
    for name, digest in results['sources'].items():
        if sha256(ROOT / name) != digest:
            raise ValueError(f'Simulation source changed: {name}')
    fixtures = results['fixtures']
    for name, digest in fixtures['files'].items():
        if Path(name).name != name or sha256(args.source / name) != digest:
            raise ValueError('Simulation fixture provenance mismatch')
    if fixtures['layer'] != 0 or len(fixtures['tokens']) != 5:
        raise ValueError('Expected the five-token layer-0 trace')
    inputs = beats(args.source / 'input.hex')
    expected = beats(args.source / 'expected.hex')
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / 'manifest.json').unlink(missing_ok=True)
    records = []
    for position in range(5):
        data = bytearray(struct.pack('<8s6I', b'BNTLAY1\0', 0, position, position % 2, 16, 0, 0))
        data.extend(b''.join(inputs[position * 320 + i] for i in range(320)))
        for stage in range(18):
            if stage in (1, 2):  # Q/K projections are overwritten by their RoPE outputs.
                continue
            data.extend(struct.pack('<3I', stage, OFFSETS[stage], LENGTHS[stage]))
            data.extend(b''.join(expected[(stage * 5 + position) * 1024 + i]
                                 for i in range(LENGTHS[stage] // 8)))
        path = args.output / f'layer0-token{position}.bin'
        path.write_bytes(data)
        records.append(dict(file=path.name, position=position, bytes=len(data), sha256=sha256(path)))
    manifest = dict(model_image_sha256=fixtures['model_image_sha256'], reference_sha256=fixtures['reference_sha256'],
                    simulation_results_sha256=sha256(args.source / 'results.json'), fixtures=records,
                    compared_stages_per_token=16, compared_elements_per_token=58880)
    (args.output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print(f'PASS: packaged {len(records)} full-layer fixtures')


if __name__ == '__main__':
    main()
