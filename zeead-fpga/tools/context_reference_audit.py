"""Independently audit the saved context profiler's PL choices, including continuation."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def histories(profile):
    if not profile.get('passed') or not profile.get('cases'):
        raise ValueError('A completed passing physical profile is required')
    selected = {}
    for case in profile['cases']:
        length = case['context']
        prompt = case['prompt_ids']
        if len(prompt) != length or not prompt or any(type(t) is not int or not 0 <= t < 128256 for t in prompt):
            raise ValueError('Invalid physical prompt')
        turns, position = [], 0
        for command, incoming in ((case['prefill'], prompt), (case['decode'], [])):
            if command is None:
                continue
            tokens, done = command['output_ids'], command['completion']
            if not tokens or any(type(t) is not int or not 0 <= t < 128256 for t in tokens):
                raise ValueError('Invalid physical output IDs')
            position += len(incoming) + len(tokens)
            if not (done['status'] == 258 and done['reason'] in (1, 2, 3) and
                    done['tokens'] == done['generated_count'] == len(tokens) and
                    done['append_position'] == position <= 4096 and
                    done['processing_position'] == done['kv_prefix'] == position - 1):
                raise ValueError('Physical completion invariants failed')
            if done['reason'] == 1 and tokens[-1] not in (128001, 128009):
                raise ValueError('Invalid EOS completion')
            if done['reason'] == 3 and position != 4096:
                raise ValueError('Invalid capacity completion')
            turns.append(dict(prompt_ids=incoming, output_ids=tokens, completion=done))
        if len(case['prefill']['output_ids']) != 1:
            raise ValueError('Expected single-output prefill command')
        signature = [(t['prompt_ids'], t['output_ids'], t['completion']['reason']) for t in turns]
        if length in selected:
            old = selected[length]
            if signature != [(t['prompt_ids'], t['output_ids'], t['completion']['reason']) for t in old]:
                raise ValueError('Repeated physical history changed')
        else:
            selected[length] = turns
    return selected


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('profile', type=Path)
    parser.add_argument('--output', type=Path, default=ROOT/'build/context_reference_audit')
    args = parser.parse_args()
    source = Path(__file__).resolve()
    source_hash, input_hash = digest(source), digest(args.profile)
    selected = histories(json.loads(args.profile.read_text()))
    args.output.mkdir(parents=True, exist_ok=True)
    receipt_path = args.output/'context-results.json'
    receipt_path.unlink(missing_ok=True)
    paths = []
    for length, turns in selected.items():
        path = args.output/f'context-{length}.json'
        path.write_text(json.dumps(dict(records=turns), indent=2)+'\n')
        paths.append(path)
    # Preserve the existing independent implementation and its stop-on-divergence behavior.
    from tools.chat_reference_audit import audit
    try:
        audit(paths, args.output/'reference')
    finally:
        if digest(source) != source_hash or digest(args.profile) != input_hash:
            raise ValueError('Profile or adapter changed during audit')
        result_path = args.output/'reference/results.json'
        if result_path.exists():
            result = json.loads(result_path.read_text())
            receipt = dict(passed=result['passed'], contexts=list(selected),
                           compared_outputs=result['compared_outputs'],
                           profile_sha256=input_hash, adapter_sha256=source_hash,
                           reference_results_sha256=digest(result_path),
                           scope='One independent CPU/exact-head audit per distinct context; physical repeats validated before deduplication')
            receipt_path.write_text(json.dumps(receipt, indent=2)+'\n')


if __name__ == '__main__':
    main()
