"""Compare a retained physical layer workspace with an independent CPU probe."""
import argparse
import json
from pathlib import Path

import numpy as np

from tools.attention_reference import rotate
from tools.fetch_model import sha256
from tools.layer_board_fixtures import LENGTHS, OFFSETS
from tools.model_spec import ROOT
from tools.numerical import bf16_float


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--layer', type=int, default=17)
    args = parser.parse_args()
    output = ROOT / f'build/board/layer{args.layer}-probe-comparison.json'
    output.unlink(missing_ok=True)
    reference_dir = ROOT / f'build/reference/layer{args.layer}_probe'
    reference = json.loads((reference_dir / 'results.json').read_text())
    path = ROOT / f'build/board/layer{args.layer}-probe-capture.bin'
    execution_path = path.with_name(f'layer{args.layer}-probe-results.json')
    execution = json.loads(execution_path.read_text())
    if not reference['passed'] or not execution['execution_passed'] or execution['layer'] != args.layer or \
            execution['model_verified_bytes'] != 1179783168 or path.stat().st_size != 0x26000 + 5120 or \
            sha256(reference_dir / 'layer_vectors.npz') != reference['vectors_sha256']:
        raise ValueError('Incomplete/stale layer probe')
    memory = np.fromfile(path, dtype='<u2')
    with np.load(reference_dir / 'layer_vectors.npz') as trace:
        def rope(name):
            heads = trace[f'self_attn.{name}_proj.output'][0].reshape(1, -1, 128).transpose(1, 0, 2)
            return rotate(heads, trace['rope_cos'][0], trace['rope_sin'][0]).transpose(1, 0, 2).reshape(-1)
        keys = {0:'input_layernorm.output', 3:'self_attn.v_proj.output',
                6:'self_attn.attn_sub_norm.input', 7:'self_attn.attn_sub_norm.output',
                8:'self_attn.o_proj.output', 9:'post_attention_layernorm.input',
                10:'post_attention_layernorm.output', 11:'mlp.gate_proj.output',
                12:'mlp.up_proj.output', 13:'mlp.act_fn.output', 14:'mlp.ffn_sub_norm.input',
                15:'mlp.ffn_sub_norm.output', 16:'mlp.down_proj.output', 17:'layer_output'}
        expected = {s:trace[name].reshape(-1) for s,name in keys.items()}
        expected.update({4:rope('q'), 5:rope('k')})
        records = []
        for stage in sorted(expected):
            offset = 0x26000 if stage == 17 else OFFSETS[stage]
            wanted = expected[stage]
            actual = memory[offset//2:offset//2+LENGTHS[stage]]
            if wanted.shape != actual.shape:
                raise ValueError('Probe stage geometry mismatch')
            different = np.flatnonzero(actual != wanted)
            floats, target = bf16_float(actual), bf16_float(wanted)
            finite = bool(np.isfinite(floats).all() and np.isfinite(target).all())
            record = dict(stage=stage, name=keys.get(stage, 'q_rope' if stage == 4 else 'k_rope'),
                          elements=len(actual), mismatches=len(different),
                          max_abs=float(np.max(np.abs(floats-target))) if finite else None,
                          examples=[dict(element=int(i), actual=int(actual[i]), expected=int(wanted[i]))
                                    for i in different[:8]])
            records.append(record)
            print(f"stage {stage:2}: {record['name']}: {len(different)} / {len(actual)} mismatches")
    result = dict(passed=not any(r['mismatches'] for r in records), layer=args.layer, position=0,
                  stages=records, execution=execution, reference=reference, capture_sha256=sha256(path),
                  sources={p:sha256(ROOT/p) for p in ['tools/layer_probe_analyze.py', 'tools/attention_reference.py',
                                                     'tools/layer_board_fixtures.py', 'ps/layer_probe.c']},
                  scope='Physical position-zero layer probe using verified full-model input; retained stages only')
    output.write_text(json.dumps(result, indent=2) + '\n')
    if not result['passed']:
        raise SystemExit('Physical layer probe differs from the CPU reference; inspect the comparison JSON')


if __name__ == '__main__':
    main()
