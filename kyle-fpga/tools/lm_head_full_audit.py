"""Audit exact BF16 LM-head accumulation across every vocabulary row.

Two signed integer limbs avoid floating-point approximation of the exact sum.
This remains a host experiment, not an accepted replacement CPU contract.
"""
import json

import numpy as np

from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint
from tools.lm_head_audit import decode, exact_dot, round_bf16
from tools.model_spec import ROOT
from tools.numerical import bf16_float


def exact_rows(x, weights):
    """Exact sums for a bounded block; reject any unsafe int64 limb geometry."""
    xm, xe = decode(x)
    wm, we = decode(weights)
    products = wm.astype(np.int64) * xm.astype(np.int64)
    exponents = we + xe
    nonzero = products != 0
    if not np.any(nonzero):
        return np.zeros(len(weights), dtype=np.uint16), 1
    base = int(exponents[nonzero].min())
    shifts = np.where(nonzero, exponents-base, 0)
    spread = int(shifts.max())
    count_bits = (products.shape[-1]-1).bit_length()
    # Products use at most 16 magnitude bits. High limb signed reductions and
    # the nonnegative low-limb sum must both fit in signed int64.
    bound = 16 + spread + count_bits + 1
    if bound > 94 or 32 + count_bits + 1 > 63:
        raise ValueError('Operands exceed the audited exact limb capacity')
    upper_shift = shifts-32
    high = np.where(upper_shift >= 0,
                    products << np.maximum(upper_shift, 0),
                    products >> np.maximum(-upper_shift, 0))
    low = np.where(shifts < 32, products << np.minimum(shifts, 31), 0) & 0xffffffff
    high_sum = high.sum(axis=-1, dtype=np.int64)
    low_sum = low.sum(axis=-1, dtype=np.int64)
    # Arithmetic right shift makes high*2**32 + low exact for negative values
    # as well. Python integers perform the final carry and BF16 rounding.
    result = np.array([round_bf16((int(h)<<32)+int(l), base)
                       for h,l in zip(high_sum,low_sum)], dtype=np.uint16)
    return result, bound


def main():
    out = ROOT/'build/lm_head_full_audit'
    out.mkdir(parents=True, exist_ok=True)
    (out/'results.json').unlink(missing_ok=True)
    source_paths = ['tools/lm_head_full_audit.py', 'tools/lm_head_audit.py', 'tools/numerical.py']
    hashes = {p:sha256(ROOT/p) for p in source_paths}
    reference_dir = ROOT/'build/reference/full_model'
    reference = json.loads((reference_dir/'results.json').read_text())
    vectors_path = reference_dir/'model_vectors.npz'
    if not reference['passed'] or sha256(vectors_path) != reference['vectors_sha256']:
        raise ValueError('Stale full-model trace')
    for p,h in reference['sources'].items():
        if sha256(ROOT/p) != h:
            raise ValueError(f'Stale reference source: {p}')
    checkpoint_path = ROOT/'.cache/model/model.safetensors'
    if sha256(checkpoint_path) != reference['checkpoint_sha256']:
        raise ValueError('Checkpoint mismatch')
    table = Checkpoint(checkpoint_path).raw('model.embed_tokens.weight')
    with np.load(vectors_path) as data:
        hidden = data['final_norm.streamed'][0].copy()
        expected = data['logits.streamed'][0].copy()
    actual = np.empty_like(expected)
    bounds = np.zeros(len(hidden), dtype=int)
    checked = 0
    for first in range(0,len(table),256):
        weights = np.asarray(table[first:first+256], dtype=np.uint16)
        for pos,x in enumerate(hidden):
            result,bound = exact_rows(x,weights)
            actual[pos,first:first+len(weights)] = result
            bounds[pos] = max(bounds[pos],bound)
            # Independent arbitrary-integer implementation checks signed limb
            # reconstruction and rounding on one row from every block/prefix.
            offset = (first//256+pos)%len(weights)
            scalar,_ = exact_dot(x,weights[offset])
            if scalar != int(result[offset]):
                raise ValueError('Vector limb arithmetic differs from scalar exact sum')
            checked += 1
        if first % 16384 == 0:
            print(f'Audited {first+len(weights)} / {len(table)} vocabulary rows',flush=True)
    records = []
    for pos,(want,got) in enumerate(zip(expected,actual)):
        differences = np.flatnonzero(want != got)
        wf,gf = bf16_float(want),bf16_float(got)
        records.append(dict(position=pos,rows=len(got),mismatches=len(differences),
                            reference_winner=int(np.argmax(wf)),exact_winner=int(np.argmax(gf)),
                            conservative_accumulator_bits=int(bounds[pos]),
                            max_abs=float(np.max(np.abs(wf-gf))),
                            examples=[dict(row=int(i),reference=int(want[i]),exact=int(got[i]))
                                      for i in differences[:16]]))
    if any(sha256(ROOT/p) != h for p,h in hashes.items()):
        raise ValueError('Audit source changed during execution')
    np.savez_compressed(out/'exact_logits.npz',logits=actual)
    result = dict(completed=True,records=records,scalar_crosschecks=checked,
                  all_winners_match=all(r['reference_winner']==r['exact_winner'] for r in records),
                  total_mismatches=sum(r['mismatches'] for r in records),sources=hashes,
                  reference_sha256=reference['vectors_sha256'],
                  checkpoint_sha256=reference['checkpoint_sha256'],
                  exact_logits_sha256=sha256(out/'exact_logits.npz'),
                  scope='Exact accumulation over all vocabulary rows for five teacher-forced prefixes; '
                        'not autoregressive generation, accepted hardware arithmetic or PL validation')
    (out/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    print(json.dumps({k:v for k,v in result.items() if k not in ['sources','records']},indent=2))


if __name__ == '__main__':
    main()
