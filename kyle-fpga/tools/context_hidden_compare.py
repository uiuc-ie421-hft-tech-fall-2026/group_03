"""Locate a saved generation divergence relative to the physical decoder/head boundary."""
import argparse
import json
from pathlib import Path

import numpy as np
from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint
from tools.lm_head_full_audit import exact_rows
from tools.numerical import bf16_float
from tools.model_spec import ROOT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('capture', type=Path)
    parser.add_argument('--reference', type=Path, default=ROOT/'build/context_reference_audit/reference')
    parser.add_argument('--output', type=Path, default=ROOT/'build/context_hidden_compare')
    args = parser.parse_args()
    receipt = json.loads((args.capture/'capture.json').read_text())
    reference = json.loads((args.reference/'results.json').read_text())
    last = reference['records'][-1]
    if not receipt['replay_passed'] or last['matched']:
        raise ValueError('Expected a reproduced physical divergence')
    history_path = Path(list(reference['inputs'])[last['conversation']])
    if sha256(history_path) != reference['inputs'][str(history_path)]:
        raise ValueError('Reference history changed')
    history = json.loads(history_path.read_text())['records']
    if len(receipt['records']) != last['turn']+1:
        raise ValueError('Capture turn count differs from reference')
    for index, captured in enumerate(receipt['records']):
        expected_count = last['step']+1 if index == last['turn'] else len(history[index]['output_ids'])
        if (captured['prompt_ids'] != history[index]['prompt_ids'] or
                captured['output_ids'] != history[index]['output_ids'][:expected_count]):
            raise ValueError('Capture did not replay the audited history')
    hidden_path, vectors_path = args.capture/'hidden.bin', args.reference/'vectors.npz'
    if sha256(hidden_path) != receipt['hidden_sha256'] or sha256(vectors_path) != reference['vectors_sha256']:
        raise ValueError('Stale hidden/reference vectors')
    completion = receipt['records'][-1]['completion']
    if completion['processing_position'] != last['position']+1 or receipt['records'][-1]['output_ids'][-1] != last['pl_token']:
        raise ValueError('Capture is not at the first divergent position')
    checkpoint = ROOT/'.cache/model/model.safetensors'
    if sha256(checkpoint) != reference['checkpoint_sha256']:
        raise ValueError('Checkpoint changed')
    sources = {name:sha256(ROOT/name) for name in reference['sources']}
    if sources != reference['sources']:
        raise ValueError('Reference sources changed')
    prefix = f"conversation{last['conversation']}.turn{last['turn']}.step{last['step']}"
    with np.load(vectors_path) as vectors:
        cpu_hidden = vectors[prefix+'.hidden'].copy()
        cpu_logits = vectors[prefix+'.exact_logits'].copy()
    physical_hidden = np.frombuffer(hidden_path.read_bytes(), dtype='<u2').copy()
    if physical_hidden.shape != (2560,):
        raise ValueError('Invalid physical hidden size')
    table = Checkpoint(checkpoint).raw('model.embed_tokens.weight')
    physical_logits = np.empty(128256, dtype=np.uint16)
    for first in range(0, len(table), 256):
        physical_logits[first:first+256], _ = exact_rows(physical_hidden, table[first:first+256])
    winner = int(np.argmax(bf16_float(physical_logits)))
    different = np.flatnonzero(cpu_hidden != physical_hidden)
    args.output.mkdir(parents=True, exist_ok=True)
    np.savez_compressed(args.output/'vectors.npz', physical_hidden=physical_hidden,
                        cpu_hidden=cpu_hidden, exact_logits_from_physical_hidden=physical_logits)
    result = dict(position=last['position'], cpu_token=last['cpu_token'], pl_token=last['pl_token'],
                  exact_token_from_physical_hidden=winner,
                  physical_head_choice_matches_exact=winner==last['pl_token'],
                  hidden_bf16_mismatches=len(different), hidden_elements=2560,
                  hidden_max_abs_difference=float(np.max(np.abs(bf16_float(cpu_hidden)-bf16_float(physical_hidden)))),
                  examples=[dict(index=int(i),cpu_bits=int(cpu_hidden[i]),pl_bits=int(physical_hidden[i])) for i in different[:16]],
                  candidate_logits=[dict(token=t,cpu_hidden_logit=float(bf16_float(cpu_logits)[t]),
                                         physical_hidden_logit=float(bf16_float(physical_logits)[t]))
                                    for t in sorted({last['cpu_token'],last['pl_token'],winner})],
                  reference_results_sha256=sha256(args.reference/'results.json'),
                  capture_receipt_sha256=sha256(args.capture/'capture.json'),
                  vectors_sha256=sha256(args.output/'vectors.npz'),
                  sources={**sources,'tools/context_hidden_compare.py':sha256(Path(__file__))},
                  scope='Independent exact head on captured PL final hidden; diagnoses boundary, not earlier layer root cause')
    (args.output/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    print(json.dumps(result,indent=2))


if __name__ == '__main__':
    main()
