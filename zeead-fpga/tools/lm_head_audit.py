"""Audit dense BF16 LM-head accumulation against pinned full-model CPU logits.

This is a host numerical experiment, not a new accepted hardware contract.
"""
import json
from pathlib import Path

import numpy as np

from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint
from tools.model_spec import ROOT
from tools.numerical import bf16_bits, bf16_float


def decode(bits):
    bits = np.asarray(bits, dtype=np.uint16)
    exponent = ((bits >> 7) & 255).astype(np.int32)
    if np.any(exponent == 255):
        raise ValueError('Nonfinite BF16 operand')
    mantissa = ((bits & 127) + np.where(exponent != 0, 128, 0)).astype(np.int32)
    mantissa = np.where(bits & 32768, -mantissa, mantissa)
    return mantissa, np.where(exponent != 0, exponent - 134, -133)


def round_shift(integer, shift):
    if shift <= 0:
        return integer << -shift
    whole, remainder = divmod(integer, 1 << shift)
    half = 1 << (shift - 1)
    return whole + int(remainder > half or (remainder == half and whole & 1))


def round_bf16(integer, exponent):
    """Round the exact integer * 2**exponent once to BF16, ties to even."""
    if not integer:
        return 0
    sign = 32768 if integer < 0 else 0
    magnitude = abs(integer)
    leading = magnitude.bit_length() - 1
    unbiased = leading + exponent
    if unbiased < -126:
        return sign | round_shift(magnitude, -133 - exponent)
    significand = round_shift(magnitude, leading - 7)
    if significand == 256:
        significand = 128
        unbiased += 1
    if unbiased > 127:
        return sign | 0x7f80
    return sign | ((unbiased + 127) << 7) | (significand - 128)


def exact_dot(left, right):
    lm, le = decode(left)
    rm, re = decode(right)
    products = lm * rm
    exponents = le + re
    nonzero = products != 0
    if not np.any(nonzero):
        return 0, 0
    base = int(exponents[nonzero].min())
    total = sum(int(p) << int(e - base) for p, e in zip(products[nonzero], exponents[nonzero]))
    return round_bf16(total, base), abs(total).bit_length() + 1


def main():
    out = ROOT / 'build/lm_head_audit'
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    # Independent rounding boundary fixtures, including underflow/carry/sign.
    for integer, exponent, expected in [(257, -8, 0x3f80), (259, -8, 0x3f82),
                                        (-259, -8, 0xbf82), (511, -8, 0x4000),
                                        (1, -134, 0), (3, -134, 2),
                                        (255, -134, 0x80), (-1, -134, 0x8000)]:
        if round_bf16(integer, exponent) != expected:
            raise ValueError('Exact BF16 rounding boundary failure')
    result_path = ROOT / 'build/reference/full_model/results.json'
    reference = json.loads(result_path.read_text())
    vector_path = result_path.parent / 'model_vectors.npz'
    if not reference['passed'] or sha256(vector_path) != reference['vectors_sha256']:
        raise ValueError('Full-model reference is stale')
    for path, digest in reference['sources'].items():
        if sha256(ROOT / path) != digest:
            raise ValueError(f'Reference source changed: {path}')
    checkpoint_path = ROOT / '.cache/model/model.safetensors'
    if sha256(checkpoint_path) != reference['checkpoint_sha256']:
        raise ValueError('Checkpoint provenance mismatch')
    checkpoint = Checkpoint(checkpoint_path)
    table = checkpoint.raw('model.embed_tokens.weight')
    minimum, maximum = 1000, -1000
    for first in range(0, len(table), 1024):
        mantissa, exponent = decode(table[first:first + 1024])
        nonzero = mantissa != 0
        if np.any(nonzero):
            minimum = min(minimum, int(exponent[nonzero].min()))
            maximum = max(maximum, int(exponent[nonzero].max()))
    records = []
    mismatches = []
    with np.load(vector_path) as vectors:
        hidden = vectors['final_norm.streamed'][0]
        expected_logits = vectors['logits.streamed'][0]
        for pos, (x, expected) in enumerate(zip(hidden, expected_logits)):
            logits = bf16_float(expected)
            top = np.argsort(-logits, kind='stable')[:32]
            near_zero = np.argsort(np.abs(logits), kind='stable')[:32]
            selected = np.unique(np.concatenate((top, near_zero, np.linspace(0, len(table)-1, 257, dtype=int))))
            exact_mismatches = sequential_mismatches = width = 0
            exact_values = {}
            for row in selected:
                w = np.asarray(table[row], dtype=np.uint16)
                exact, bits = exact_dot(x, w)
                width = max(width, bits)
                exact_values[int(row)] = float(bf16_float(exact))
                sequential = int(bf16_bits(np.cumsum(bf16_float(x) * bf16_float(w), dtype=np.float32)[-1]))
                exact_mismatches += exact != int(expected[row])
                sequential_mismatches += sequential != int(expected[row])
                if exact != int(expected[row]) or sequential != int(expected[row]):
                    mismatches.append(dict(position=pos, row=int(row), reference=int(expected[row]),
                                           exact=exact, sequential_fp32=sequential))
            xm, xe = decode(x)
            low = int(xe[xm != 0].min()) + minimum
            high = int(xe[xm != 0].max()) + maximum
            # Conservative exact signed width, before exploiting cancellations:
            # two eight-bit significands, exponent spread, 2560 products, sign.
            bound = 16 + (high - low) + 12 + 1
            selected_winner = min(exact_values, key=lambda r: (-exact_values[r], r))
            records.append(dict(position=pos, sampled_rows=len(selected), exact_mismatches=exact_mismatches,
                                sequential_fp32_mismatches=sequential_mismatches, max_observed_sum_bits=width,
                                conservative_fixed_accumulator_bits=bound, product_base_exponent=low,
                                reference_winner=int(np.argmax(logits)), sampled_exact_winner=selected_winner))
    result = dict(completed=True, scope='Sampled host LM-head arithmetic audit; no hardware contract selected or PL verification',
                  model_weight_significand_exponents=[minimum, maximum], records=records, mismatches=mismatches,
                  sources={p: sha256(ROOT / p) for p in ['tools/lm_head_audit.py', 'tools/numerical.py']},
                  reference_sha256=reference['vectors_sha256'], checkpoint_sha256=reference['checkpoint_sha256'])
    (out / 'results.json').write_text(json.dumps(result, indent=2) + '\n')
    print(json.dumps({k: v for k, v in result.items() if k not in ('mismatches', 'sources')}, indent=2))


if __name__ == '__main__':
    main()
