"""Summarize measured autonomous performance and the LM-head AXI lower bound."""
import argparse
import json
from pathlib import Path
from statistics import mean

from tools.fetch_model import sha256
from tools.model_spec import ROOT


def report(output):
    head_path = ROOT/'docs/results/lm-head-2026-09-12/head-results.json'
    auto_path = ROOT/'docs/results/autonomous-2026-09-12/autonomous-results.json'
    head, auto = [json.loads(path.read_text()) for path in (head_path, auto_path)]
    if not head['passed'] or not auto['passed']:
        raise ValueError('Physical benchmark evidence did not pass')
    rows = [r for r in head['records'] if not r['capture']]
    if len(rows) != 13 or any(r['status'] != 2 or r['errors'] or r['write_beats'] for r in rows):
        raise ValueError('Invalid no-capture head records')
    frequency = head['clock_hz']
    if frequency != 100000000 or any(r['read_beats'] != 41042240 for r in rows):
        raise ValueError('Unexpected measured AXI contract')
    cycles = mean(r['cycles'] for r in rows)
    read_bytes = rows[0]['read_beats']*16
    continuation = auto['records'][2]
    result = dict(
        head=dict(mean_seconds=cycles/frequency, read_bytes=read_bytes,
                  read_bytes_per_second=read_bytes/(cycles/frequency),
                  accepted_read_beats_per_cycle=rows[0]['read_beats']/cycles,
                  interface_peak_bytes_per_second=16*frequency,
                  single_interface_min_seconds=rows[0]['read_beats']/frequency,
                  max_single_interface_speedup=cycles/rows[0]['read_beats']),
        autonomous=dict(prompt_output_count=auto['records'][0]['requested'],
                        prompt_total_seconds=auto['records'][0]['host_seconds'],
                        prompt_first_token_seconds=auto['records'][0]['first_token_seconds'],
                        continuation_seconds=continuation['host_seconds'],
                        continuation_tokens_per_second=continuation['requested']/continuation['host_seconds']),
        sources={str(p.relative_to(ROOT)): sha256(p) for p in (head_path, auto_path, ROOT/'tools/performance_report.py')},
        scope='Measured short-context runs; AXI lower bound assumes at most one accepted 16-byte beat per 100 MHz cycle. '
              'No long-context performance or unmeasured multi-port speedup implied.')
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, indent=2)+'\n')
    print(json.dumps(result, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT/'build/performance-baseline.json')
    report(parser.parse_args().output)


if __name__ == '__main__':
    main()
