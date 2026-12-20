"""Compare matched physical context profiles; numerical audits remain separate."""
import argparse
import hashlib
import json
import math
from pathlib import Path
from statistics import mean

from tools.context_reference_audit import histories
from tools.generation_profile import metrics


def positive(value):
    if type(value) not in (int, float) or not math.isfinite(value) or value <= 0:
        raise ValueError('Expected a finite positive measurement')
    return value


def summarize(profiles):
    signatures, groups = {}, {}
    for profile in profiles:
        selected = histories(profile)
        if not profile.get('boot_id') or profile.get('power_errors') != []:
            raise ValueError('Missing boot identity or failed power sampling')
        if profile.get('power_scope') != 'INA260 VCC_SOM: combined SOM PS/PL/DDR, not isolated PL or wall power':
            raise ValueError('Unexpected power measurement scope')
        samples = {}
        previous = -math.inf
        for sample in profile['power_samples']:
            stamp = sample['monotonic_seconds']
            if not math.isfinite(stamp) or stamp <= previous:
                raise ValueError('Power timestamps must increase')
            previous = stamp
            samples.setdefault(sample['phase'], []).append(positive(sample['watts']))
        for length, turns in selected.items():
            signature = [(t['prompt_ids'], t['output_ids'], t['completion']['reason']) for t in turns]
            if signatures.setdefault(length, signature) != signature:
                raise ValueError('Output history changed between profiles')
        seen = set()
        for case in profile['cases']:
            length, repeat = case['context'], case['repeat']
            if type(repeat) is not int or repeat < 0 or (length, repeat) in seen:
                raise ValueError('Invalid or duplicate repeat identity')
            seen.add((length, repeat))
            prefill = case['prefill']['completion']
            decode = case['decode']['completion'] if case['decode'] else None
            for done in (prefill, decode):
                if done is None:
                    continue
                positive(done['seconds']); positive(done['first_token_seconds'])
                positive(done['clock_hz']); positive(done['last_head_cycles'])
                if done['first_token_seconds'] > done['seconds'] or done.get('stop_requested') is not False:
                    raise ValueError('Invalid duration or interrupted measurement')
            row = metrics(prefill, decode, length)
            for phase, done in (('prefill', prefill), ('decode', decode)):
                key = f'{phase}_som_joules' + ('_per_token_estimate' if phase == 'decode' else '_estimate')
                if done is None:
                    row[key] = None
                    continue
                watts = samples.get(f'{length}/{repeat}/{phase}', [])
                if len(watts) < 2:
                    raise ValueError('Insufficient phase power samples')
                row[key] = mean(watts) * done['seconds'] / (done['tokens'] if phase == 'decode' else 1)
            groups.setdefault(length, []).append(row)
    if not groups:
        raise ValueError('No physical cases')
    summary = {}
    for length, rows in sorted(groups.items()):
        values = {}
        for key in rows[0]:
            measurements = [row[key] for row in rows]
            if any(v is None for v in measurements):
                if not all(v is None for v in measurements):
                    raise ValueError('Inconsistent continuation availability')
                values[key] = None
            else:
                values[key] = dict(mean=mean(measurements), minimum=min(measurements), maximum=max(measurements))
        summary[length] = dict(repeats=len(rows), metrics=values)
    return summary, signatures


def compare(baseline, candidate):
    before, old_history = summarize(baseline)
    after, new_history = summarize(candidate)
    if old_history != new_history:
        raise ValueError('Require identical contexts, prompts, output IDs and stop reasons')
    rows = []
    for length in before:
        old, new = before[length]['metrics'], after[length]['metrics']
        ratios = {}
        for key in old:
            if old[key] is None:
                ratios[key] = None
            elif key.endswith('tokens_per_second'):
                ratios[key] = new[key]['mean'] / old[key]['mean']
            else:
                ratios[key] = old[key]['mean'] / new[key]['mean']
        rows.append(dict(context=length, baseline=before[length], candidate=after[length], improvement_ratios=ratios))
    return dict(passed=True, rows=rows,
                ratio_definition='Above one is better: candidate/baseline for rates, baseline/candidate for time and energy',
                energy_definition='Mean phase-sampled SOM watts times command wall duration; decode divided by actual output count; no idle subtraction',
                limitations='Sampled energy estimate, not integrated wall-input energy. Phase boundaries and sensor cadence limit precision. Repeats report ranges, not confidence intervals.',
                scope='Matched physical workload performance only; identical histories do not replace independent CPU numerical audits or firmware/model provenance')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--baseline', type=Path, nargs='+', required=True)
    parser.add_argument('--candidate', type=Path, nargs='+', required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    for paths in (args.baseline, args.candidate):
        resolved = [p.resolve() for p in paths]
        if len(set(resolved)) != len(resolved):
            parser.error('Duplicate profile input within one side')
        if args.output.resolve() in resolved:
            parser.error('Output must not replace an input profile')
    args.output.unlink(missing_ok=True)
    raw = {path: path.read_bytes() for path in args.baseline + args.candidate}
    result = compare([json.loads(raw[p]) for p in args.baseline], [json.loads(raw[p]) for p in args.candidate])
    result['inputs'] = {str(p): hashlib.sha256(data).hexdigest() for p, data in raw.items()}
    result['analyzer_sha256'] = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
    result['sources'] = {name: hashlib.sha256(Path(__file__).with_name(name).read_bytes()).hexdigest()
                         for name in ('context_performance_compare.py', 'context_reference_audit.py', 'generation_profile.py')}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2) + '\n')
    print(f'Compared {len(result["rows"])} matched contexts')


if __name__ == '__main__':
    main()
