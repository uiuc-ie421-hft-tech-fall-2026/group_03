"""Create scalar-reference arithmetic cases, plus real checkpoint projection rows."""
import argparse
import json
from pathlib import Path
import random

from tools.model_spec import ROOT
from tools.pack_model import read_header


def generate(destination, checkpoint=None):
    rng = random.Random(260)
    cases = []
    for activation in [-128, -127, 0, 127]:
        for code in [0, 1, 2, 3]:
            cases.append(([activation] * 16, [code] * 16))
    for length in [16, 32, 2560, 6912]:
        for _ in range(5):
            cases.append(([rng.randrange(-128, 128) for _ in range(length)],
                          [rng.randrange(3) for _ in range(length)]))
    # Maximum FFN accumulation and illegal code in an earlier beat.
    cases += [([-128] * 6912, [0] * 6912), ([127] * 6912, [2] * 6912),
              ([127] * 32, [3] + [2] * 31)]
    actual_rows = 0
    if checkpoint:
        header, data_start = read_header(checkpoint)
        with checkpoint.open('rb') as f:
            for name, entry in sorted(header.items()):
                if entry.get('dtype') != 'U8' or '.layers.0.' not in name:
                    continue
                quarter, cols = entry['shape']
                for row in [0, quarter, quarter * 2, quarter * 4 - 1]:
                    plane, source_row = divmod(row, quarter)
                    f.seek(data_start + entry['data_offsets'][0] + source_row * cols)
                    codes = [(b >> (2 * plane)) & 3 for b in f.read(cols)]
                    cases.append(([rng.randrange(-128, 128) for _ in range(cols)], codes))
                    actual_rows += 1
    beats, expected = [], []
    for activations, codes in cases:
        result = sum(a * (c - 1) for a, c in zip(activations, codes) if c != 3)
        expected.append((int(3 in codes) << 32) | (result & 0xffffffff))
        for start in range(0, len(codes), 16):
            a = sum((v & 255) << (i * 8) for i, v in enumerate(activations[start:start+16]))
            w = sum(v << (i * 2) for i, v in enumerate(codes[start:start+16]))
            last = int(start + 16 == len(codes))
            beats.append((last << 160) | (w << 128) | a)
    destination.mkdir(parents=True, exist_ok=True)
    (destination / 'dot_beats.hex').write_text(''.join(f'{b:041x}\n' for b in beats))
    (destination / 'dot_expected.hex').write_text(''.join(f'{b:09x}\n' for b in expected))
    metadata = dict(beats=len(beats), packets=len(cases), checkpoint_rows=actual_rows)
    (destination / 'dot_vectors.json').write_text(json.dumps(metadata, indent=2) + '\n')
    print(json.dumps(metadata))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'build/sim')
    parser.add_argument('--checkpoint', type=Path)
    args = parser.parse_args()
    generate(args.output, args.checkpoint)
