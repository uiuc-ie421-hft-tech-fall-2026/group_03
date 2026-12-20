"""Compare source-verified projection DMA simulations at two port widths."""
import argparse
import json
from pathlib import Path
from tools.compare_matvec_dma import read_run
from tools.fetch_model import sha256


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('baseline', type=Path)
    parser.add_argument('candidate', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    base, a = read_run(args.baseline)
    candidate, b = read_run(args.candidate)
    if any(base[k] != candidate[k] for k in ('vectors', 'matrices', 'checkpoint_sha256')):
        raise ValueError('Mismatched fixtures/checkpoint')
    records = []
    index = 0
    for case in base['matrices']:
        for resident in range(1 + int(case['bf16_output'])):
            x, y = a[index], b[index]
            if x['command'] != index or y['command'] != index:
                raise ValueError('Missing/reordered profile')
            if any(x[k] != y[k] for k in ('rows', 'cols', 'errors', 'writes')):
                raise ValueError('Mismatched command results/traffic')
            if (x['rows'], x['cols']) != (case['rows'], case['cols']):
                raise ValueError('Profile differs from fixture')
            records.append(dict(name=case['name'], rows=case['rows'], cols=case['cols'],
                bf16_input=case['bf16_input'], bf16_output=case['bf16_output'],
                resident_scale=bool(resident), errors=x['errors'],
                baseline_cycles=x['cycles'], candidate_cycles=y['cycles'],
                cycle_speedup=x['cycles']/y['cycles'],
                baseline_reads=x['reads'], candidate_reads=y['reads']))
            index += 1
    result = dict(scope='Independent stalled AXI memory models; not shared DDR or physical chatbot throughput',
        baseline_ports=base['ports'], candidate_ports=candidate['ports'],
        matched_commands=index, checkpoint_sha256=base['checkpoint_sha256'],
        baseline_receipt_sha256=sha256(args.baseline/'results.json'),
        candidate_receipt_sha256=sha256(args.candidate/'results.json'),
        tool_sha256=sha256(Path(__file__)), records=records)
    args.output.write_text(json.dumps(result, indent=2)+'\n')
    for r in records:
        if r['rows']==128 and r['bf16_input'] and not r['resident_scale']:
            print(f"{r['name']}: {r['baseline_cycles']} -> {r['candidate_cycles']} cycles ({r['cycle_speedup']:.3f}x)")
    print(f'Compared {index} matched commands')


if __name__ == '__main__':
    main()
