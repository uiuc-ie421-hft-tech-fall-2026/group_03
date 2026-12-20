"""Explain decode time against the current weight-stream interface lower bound."""
import argparse
import json
from pathlib import Path
from statistics import mean

from tools.context_reference_audit import histories
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def report(profile_path, layout_path, projection_ports, head_ports):
    profile = json.loads(profile_path.read_text())
    histories(profile)  # Completed, internally consistent token histories.
    layout = json.loads(layout_path.read_text())
    if layout['abi_version'] != 2 or projection_ports not in (1, 2, 3, 4) or head_ports not in (1, 2, 3, 4):
        raise ValueError('Expected ABI2 and one to four active weight ports')
    tensors = layout['tensors']
    projection_bytes = sum(t['bytes'] for t in tensors if t['format'] == 'ternary_radix3_5_rowmajor')
    heads = [t for t in tensors if t['name'] == layout['aliases']['lm_head.weight']]
    if len(heads) != 1 or projection_bytes <= 0:
        raise ValueError('Missing model weight streams')
    head_bytes = heads[0]['bytes']
    groups = {}
    for case in profile['cases']:
        done = case['decode']['completion'] if case['decode'] else None
        if done is None:
            raise ValueError('Decode continuation is required')
        hz = done['clock_hz']
        seconds = done['seconds'] / done['tokens']
        head_seconds = done['last_head_cycles'] / hz
        # Every projection and vocabulary row is streamed for each output.
        # Width, frequency and active port counts describe the tested design.
        projection_min = projection_bytes / (16 * hz * projection_ports)
        head_min = head_bytes / (16 * hz * head_ports)
        lower_bound = projection_min + head_min
        if hz <= 0 or head_seconds < head_min or seconds < lower_bound:
            raise ValueError('Measurements contradict the specified interface')
        groups.setdefault(case['context'], []).append(dict(
            measured_seconds_per_token=seconds,
            weight_stream_interface_min_seconds=lower_bound,
            weight_only_interface_max_tokens_per_second=1 / lower_bound,
            fraction_of_weight_only_interface_ceiling=lower_bound / seconds,
            last_head_seconds=head_seconds,
            last_head_weight_interface_min_seconds=head_min,
            last_head_weight_payload_bytes_per_second=head_bytes / head_seconds,
            last_head_fraction_of_decode_time=head_seconds / seconds,
            head_time_above_weight_interface_min_seconds=head_seconds-head_min,
            non_head_time_above_projection_interface_min_seconds=seconds-head_seconds-projection_min,
        ))
    return dict(
        projection_weight_bytes=projection_bytes, head_weight_bytes=head_bytes,
        projection_ports=projection_ports, head_ports=head_ports,
        rows=[dict(context=context, repeats=len(rows), **{k: mean(r[k] for r in rows) for k in rows[0]})
              for context, rows in sorted(groups.items())],
        sources={str(p): sha256(p) for p in [profile_path, layout_path, Path(__file__)]},
        scope='Weight-stream interface lower bound for sequential projections and LM head with this packing. '
              'Excludes norms, scales, embedding lookup, activations and KV reads/writes; not a complete DDR-only bound. '
              'Last head timing is a representative invocation, not the sum of instrumented head times. '
              'Residual time combines other traffic, computation, dependencies and host overhead; it is not solely compute. '
              'Observed head payload rate includes application stalls and does not establish sustainable DDR bandwidth. '
              'No TTFT bound or unmeasured wider-port speedup is claimed.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('profile', type=Path)
    parser.add_argument('--layout', type=Path, default=ROOT/'model/layout.json')
    parser.add_argument('--projection-ports', type=int, required=True)
    parser.add_argument('--head-ports', type=int, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    result = report(args.profile, args.layout, args.projection_ports, args.head_ports)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2)+'\n')
    for row in result['rows']:
        print(f"Context {row['context']}: {row['fraction_of_weight_only_interface_ceiling']:.1%} of weight-only interface ceiling; "
              f"head {row['last_head_fraction_of_decode_time']:.1%} of decode time")


if __name__ == '__main__':
    main()
