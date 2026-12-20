"""Summarize decode-window HP AXI traffic and useful model-weight throughput."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import statistics

from tools.context_reference_audit import histories
from tools.model_spec import ROOT


U32_MAX = (1 << 32) - 1
PORT_FIELDS = ('read_beats', 'write_beats', 'read_backpressure', 'memory_wait', 'ar_stall')


def _uint(value, name, *, positive=False):
    if type(value) is not int or value < (1 if positive else 0) or value > U32_MAX:
        raise ValueError(f'Invalid {name}')
    return value


def weight_bytes(layout):
    if layout.get('abi_version') != 2:
        raise ValueError('Expected ABI2 model layout')
    tensors = layout.get('tensors')
    aliases = layout.get('aliases')
    if not isinstance(tensors, list) or not isinstance(aliases, dict):
        raise ValueError('Invalid model layout')
    projection = 0
    for tensor in tensors:
        if not isinstance(tensor, dict):
            raise ValueError('Invalid model tensor')
        if tensor.get('format') == 'ternary_radix3_5_rowmajor':
            projection += _uint(tensor.get('bytes'), 'projection tensor bytes', positive=True)
    head_name = aliases.get('lm_head.weight')
    heads = [tensor for tensor in tensors if tensor.get('name') == head_name]
    if projection <= 0 or len(heads) != 1:
        raise ValueError('Missing projection weights or unique aliased LM head')
    head = _uint(heads[0].get('bytes'), 'LM head bytes', positive=True)
    return projection, head


def _bandwidth(done):
    data = done.get('bandwidth')
    if not isinstance(data, dict) or data.get('scope') != 'physical_hp_axi_128bit':
        raise ValueError('Missing physical HP AXI bandwidth telemetry')
    if data.get('counter_overflow') is not False or data.get('protocol_invalid') is not False:
        raise ValueError('HP AXI counters overflowed or reported a protocol error')
    hz = _uint(data.get('clock_hz'), 'bandwidth clock', positive=True)
    cycles = _uint(data.get('window_cycles'), 'hardware window cycles', positive=True)
    if data.get('beat_bytes') != 16 or type(data.get('beat_bytes')) is not int:
        raise ValueError('Unexpected HP AXI beat size')
    if hz != done.get('clock_hz'):
        raise ValueError('Bandwidth and completion clocks disagree')
    completion_cycles = _uint(done.get('cycles_mod_2_32'), 'completion cycles')
    if cycles != completion_cycles:
        raise ValueError('Bandwidth window and generation completion cycle counts disagree')
    ports = data.get('ports')
    if not isinstance(ports, list) or len(ports) != 4:
        raise ValueError('Expected telemetry for all four HP ports')
    normalized = []
    for index, port in enumerate(ports):
        if not isinstance(port, dict) or port.get('port') != index or type(port.get('port')) is not int:
            raise ValueError('Missing, reordered, or invalid HP port telemetry')
        row = {'port': index}
        for field in PORT_FIELDS:
            count = _uint(port.get(field), f'port {index} {field}')
            if count > cycles:
                raise ValueError(f'Port {index} {field} exceeds hardware window')
            row[field] = count
        if row['read_beats'] + row['read_backpressure'] + row['memory_wait'] > cycles:
            raise ValueError(f'Port {index} read-cycle counters exceed hardware window')
        normalized.append(row)
    if sum(p['read_beats'] + p['write_beats'] for p in normalized) == 0:
        raise ValueError('Bandwidth telemetry contains no accepted traffic')
    return hz, cycles, normalized


def _sample(case, projection_bytes, head_bytes, reference):
    decode = case.get('decode')
    if not isinstance(decode, dict) or not isinstance(decode.get('completion'), dict):
        raise ValueError('Every case needs a completed decode continuation')
    done = decode['completion']
    tokens = _uint(done.get('tokens'), 'decode token count', positive=True)
    output_ids = decode.get('output_ids')
    if not isinstance(output_ids, list) or len(output_ids) != tokens:
        raise ValueError('Decode token count disagrees with output IDs')
    seconds = done.get('seconds')
    if type(seconds) not in (int, float) or not math.isfinite(seconds) or seconds <= 0:
        raise ValueError('Invalid host decode wall time')
    hz, cycles, ports = _bandwidth(done)
    window_seconds = cycles / hz
    if seconds < window_seconds:
        raise ValueError('Host decode wall time is shorter than hardware window')
    for p in ports:
        p['read_bytes'] = p['read_beats'] * 16
        p['write_bytes'] = p['write_beats'] * 16
        p['read_beat_fraction'] = p['read_beats'] / cycles
        p['write_beat_fraction'] = p['write_beats'] / cycles
        for field in ('read_backpressure', 'memory_wait', 'ar_stall'):
            p[field + '_fraction'] = p[field] / cycles
    read_bytes = sum(p['read_bytes'] for p in ports)
    write_bytes = sum(p['write_bytes'] for p in ports)
    useful_bytes = (projection_bytes + head_bytes) * tokens
    if read_bytes < useful_bytes:
        raise ValueError('Accepted HP read traffic is below known projection and LM-head weight bytes')
    return {
        'context': _uint(case.get('context'), 'context', positive=True),
        'repeat': _uint(case.get('repeat'), 'repeat'),
        'decode_tokens': tokens,
        'hardware_window_cycles': cycles,
        'hardware_window_seconds': window_seconds,
        'host_decode_wall_seconds': seconds,
        'ports': ports,
        'read_bytes': read_bytes,
        'write_bytes': write_bytes,
        'aggregate_bytes': read_bytes + write_bytes,
        'read_bytes_per_hardware_second': read_bytes / window_seconds,
        'write_bytes_per_hardware_second': write_bytes / window_seconds,
        'aggregate_bytes_per_hardware_second': (read_bytes + write_bytes) / window_seconds,
        'aggregate_GB_per_hardware_second': (read_bytes + write_bytes) / window_seconds / 1e9,
        'read_reference_utilization_percent': 100 * read_bytes / window_seconds / reference,
        'write_reference_utilization_percent': 100 * write_bytes / window_seconds / reference,
        'aggregate_reference_utilization_percent': 100 * (read_bytes + write_bytes) / window_seconds / reference,
        'useful_weight_bytes': useful_bytes,
        'useful_weight_bytes_per_hardware_second': useful_bytes / window_seconds,
        'useful_weight_GB_per_hardware_second': useful_bytes / window_seconds / 1e9,
        'useful_weight_reference_utilization_percent': 100 * useful_bytes / window_seconds / reference,
        'useful_weight_bytes_per_host_decode_second': useful_bytes / seconds,
        'useful_weight_GB_per_host_decode_second': useful_bytes / seconds / 1e9,
        'useful_weight_host_reference_utilization_percent': 100 * useful_bytes / seconds / reference,
    }


def summarize(profile, layout, ddr_bytes_per_second=19e9):
    if (type(ddr_bytes_per_second) not in (int, float) or
            not math.isfinite(ddr_bytes_per_second) or ddr_bytes_per_second <= 0):
        raise ValueError('DDR reference must be a positive finite byte rate')
    histories(profile)  # Enforce exact, internally consistent physical token histories.
    cases = profile['cases']
    seen = set()
    for case in cases:
        context = _uint(case.get('context'), 'context', positive=True)
        if context > 32:
            raise ValueError('Bandwidth report accepts contexts up to 32 input tokens')
        key = (context,
               _uint(case.get('repeat'), 'repeat'))
        if key in seen:
            raise ValueError('Duplicate context/repeat case')
        seen.add(key)
    projection_bytes, head_bytes = weight_bytes(layout)
    rows = [_sample(case, projection_bytes, head_bytes, ddr_bytes_per_second) for case in cases]
    grouped = {}
    for row in rows:
        grouped.setdefault(row['context'], []).append(row)

    def means(samples):
        numeric = [key for key, value in samples[0].items()
                   if isinstance(value, (int, float)) and key not in ('context', 'repeat')]
        summary = {'repeats': len(samples)}
        summary.update({key: statistics.mean(s[key] for s in samples) for key in numeric})
        summary['ports'] = []
        for port_index in range(4):
            port_samples = [s['ports'][port_index] for s in samples]
            fields = [key for key, value in port_samples[0].items()
                      if key != 'port' and isinstance(value, (int, float))]
            summary['ports'].append({'port': port_index, **{
                key: statistics.mean(p[key] for p in port_samples) for key in fields}})
        return summary

    return {
        'passed': True,
        'cases': rows,
        'contexts': [{'context': context, **means(samples)}
                     for context, samples in sorted(grouped.items())],
        'weight_bytes_per_generated_output': {
            'projection': projection_bytes, 'lm_head': head_bytes,
            'total': projection_bytes + head_bytes,
        },
        'ddr_reference_bytes_per_second': ddr_bytes_per_second,
        'scope': (
            'Each sample is one completed decode command. The HP counters measure accepted 16-byte beats '
            'and stall-cycle fractions over the full hardware generation window, which includes all stages; '
            'the counters do not measure physical DDR-controller bus occupation or DDR service bandwidth. '
            'Useful weight bytes count one projection-weight pass plus one LM-head pass per generated output; '
            'KV and other auxiliary traffic are excluded from useful weight throughput. Read/write traffic '
            'rates are reported separately from useful weight rates. Host decode time includes the whole '
            'decode command and its host-side overhead.'),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('profile', type=Path)
    parser.add_argument('--layout', type=Path, default=ROOT / 'model/layout.json')
    parser.add_argument('--ddr-bytes-per-second', type=float, default=19e9)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    profile = json.loads(args.profile.read_text())
    layout = json.loads(args.layout.read_text())
    report = summarize(profile, layout, args.ddr_bytes_per_second)
    report['sources'] = {str(path): hashlib.sha256(path.read_bytes()).hexdigest()
                         for path in (args.profile, args.layout, Path(__file__))}
    rendered = json.dumps(report, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered)
    print(rendered, end='')


if __name__ == '__main__':
    main()
