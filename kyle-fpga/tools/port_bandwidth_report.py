"""Validate and summarize physical HP0/HP1 concurrency measurements."""
import argparse
import hashlib
import json
from pathlib import Path
import statistics

ROOT = Path(__file__).resolve().parents[1]


def summarize(data):
    if (data['clock_hz'] != 100_000_000 or data['rows'] != 4096 or
            data['cols'] != 6912 or data['stream_bytes'] != 7_077_888 or
            data['input_readback_and_canaries_pass'] is not True):
        raise ValueError('Unexpected fixture geometry/clock or failed readback')
    records = data['records']
    expected = {(t, l, m) for t in range(6) for l in ('shared', 'separate')
                for m in ('hp0', 'hp1', 'both')}
    actual = {(r['trial'], r['layout'], r['mode']) for r in records}
    if actual != expected or len(records) != len(expected):
        raise ValueError('Missing/duplicate/unexpected bandwidth trials')
    for r in records:
        hp0, hp1 = r['mode'] != 'hp1', r['mode'] != 'hp0'
        if (r['hp0_beats'] != (442368 if hp0 else 0) or
                r['hp1_read_beats'] != (442800 if hp1 else 0) or
                r['hp1_write_beats'] != (1024 if hp1 else 0) or
                r['overlap_observed'] != (hp0 and hp1) or
                r['hp1_first'] != bool(r['trial'] % 2)):
            raise ValueError('Incorrect traffic, overlap or launch ordering')
        for port, enabled in (('hp0', hp0), ('hp1', hp1)):
            cycles = r[port + '_cycles']
            beats = r['hp0_beats' if port == 'hp0' else 'hp1_read_beats']
            if (enabled and cycles < beats) or (not enabled and cycles != 0):
                raise ValueError('Invalid cycle counter')
        if not 0 < r['host_seconds'] < 2:
            raise ValueError('Invalid observation duration')
    groups = {}
    for layout in ('shared', 'separate'):
        groups[layout] = {}
        for mode in ('hp0', 'hp1', 'both'):
            rows = [r for r in records if r['layout'] == layout and r['mode'] == mode]
            rates = [(r['hp0_beats'] + r['hp1_read_beats']) * 16 /
                     r['host_seconds'] for r in rows]
            groups[layout][mode] = {
                'samples': len(rows),
                'mean_read_bytes_per_host_second': statistics.mean(rates),
                'min_read_bytes_per_host_second': min(rates),
                'max_read_bytes_per_host_second': max(rates),
                **{key: statistics.mean(r[key] for r in rows) for key in
                   ('host_seconds', 'hp0_cycles', 'hp1_cycles', 'hp0_memory_wait',
                    'hp1_read_wait', 'hp1_compute_stalls')},
            }
        groups[layout]['concurrent_to_solo_cycle_ratio'] = {
            port: groups[layout]['both'][port + '_cycles'] /
            groups[layout][port][port + '_cycles'] for port in ('hp0', 'hp1')}
    return {'groups': groups, 'scope':
            'HP0 checksum reader plus HP1 int8 ternary matrix; not dual LM heads. '
            'Aggregate read rate uses the entire host launch-to-completion interval; '
            'HP1 also writes 16384 bytes. No inference throughput claim.'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('results', type=Path)
    parser.add_argument('--output', type=Path, default=ROOT/'build/port-bandwidth-summary.json')
    args = parser.parse_args()
    report = summarize(json.loads(args.results.read_text()))
    report['input_sha256'] = hashlib.sha256(args.results.read_bytes()).hexdigest()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
