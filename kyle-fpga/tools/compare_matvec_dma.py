"""Compare completed single/dual DMA simulations using identical vector files."""
import json
from pathlib import Path
import re

from tools.fetch_model import sha256
from tools.model_spec import ROOT


def read_run(directory):
    receipt = json.loads((directory/'results.json').read_text())
    if not receipt.get('passed'):
        raise ValueError('Simulation did not pass')
    if sha256(directory/'simulation.log') != receipt['log_sha256']:
        raise ValueError('Simulation log changed')
    for name, digest in receipt['sources'].items():
        if sha256(ROOT/name) != digest:
            raise ValueError(f'Simulation source changed: {name}')
    for name, digest in receipt['vectors'].items():
        if sha256(directory/name) != digest:
            raise ValueError(f'Simulation fixture changed: {name}')
    profiles = []
    for line in (directory/'simulation.log').read_text().splitlines():
        if line.startswith('PROFILE '):
            profiles.append({key: int(value, 16 if key == 'errors' else 10)
                             for key, value in re.findall(r'(\w+)=(\w+)', line)})
    return receipt, profiles


def main():
    single_dir = ROOT/'build/radix3-single-partition-sim'
    dual_dir = ROOT/'build/radix3-parallel-dma-sim'
    single, a = read_run(single_dir)
    dual, b = read_run(dual_dir)
    if single['vectors'] != dual['vectors'] or single['matrices'] != dual['matrices']:
        raise ValueError('Runs did not use identical fixtures')
    records = []
    index = 0
    for case in single['matrices']:
        for resident in range(1+int(case['bf16_output'])):
            x, y = a[index], b[index]
            if x['command'] != index or y['command'] != index:
                raise ValueError('Missing or reordered command profile')
            for key in ('rows', 'cols', 'errors', 'writes'):
                if x[key] != y[key]:
                    raise ValueError(f'Profile mismatch: {key}')
            if x['rows'] != case['rows'] or x['cols'] != case['cols']:
                raise ValueError('Profile does not match fixture')
            records.append(dict(name=case['name'], rows=case['rows'], cols=case['cols'],
                                bf16_input=case['bf16_input'], bf16_output=case['bf16_output'],
                                resident_scale=bool(resident), errors=x['errors'],
                                single_cycles=x['cycles'], dual_cycles=y['cycles'],
                                cycle_speedup=x['cycles']/y['cycles'],
                                single_reads=x['reads'], dual_reads=y['reads']))
            index += 1
    result = dict(scope='Behavioral simulation with independent stalled AXI memory models; not physical DDR or chatbot speed',
                  matched_commands=index, checkpoint_sha256=single['checkpoint_sha256'],
                  single_receipt_sha256=sha256(single_dir/'results.json'),
                  dual_receipt_sha256=sha256(dual_dir/'results.json'),
                  comparison_tool_sha256=sha256(Path(__file__)),
                  records=records)
    output = ROOT/'build/matvec-dma-comparison.json'
    output.write_text(json.dumps(result, indent=2)+'\n')
    for record in records:
        if record['rows']==128 and record['bf16_input'] and not record['resident_scale']:
            print(f"{record['name']}: {record['single_cycles']} -> {record['dual_cycles']} cycles "
                  f"({record['cycle_speedup']:.3f}x)")
    print(f'Compared {index} commands; {output}')


if __name__ == '__main__':
    main()
