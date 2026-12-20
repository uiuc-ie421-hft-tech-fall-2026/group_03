"""Measure physical PL generation by context, with read-only SOM power sampling."""
import argparse
import hashlib
import json
from pathlib import Path
import statistics
import threading
import time

ROOT = Path(__file__).resolve().parents[1]


def prompt_ids(length):
    if not 8 <= length <= 4094:
        raise ValueError('Prompt length must be 8..4094')
    return [1502, 25] + [13] * (length - 8) + [22691, 0, 128009, 72803, 25, 220]


def metrics(prefill, decode, length):
    # Wall time avoids the generation register's 32-bit wrap at 42.95 seconds.
    # Subtract only the single measured head invocation; retain controller/PS overhead.
    head_seconds = prefill['last_head_cycles'] / prefill['clock_hz']
    seconds = prefill['seconds'] - head_seconds
    if seconds <= 0 or prefill['tokens'] != 1 or head_seconds <= 0:
        raise ValueError('Invalid single-output prefill timing')
    return dict(time_to_first_token_seconds=prefill['first_token_seconds'],
                prefill_plus_overhead_seconds=seconds,
                prefill_plus_overhead_tokens_per_second=length / seconds,
                head_seconds=head_seconds,
                decode_tokens_per_second=(decode['tokens'] / decode['seconds'] if decode else None))


class PowerSampler:
    def __init__(self, sensor, interval):
        self.sensor, self.interval = sensor, interval
        self.phase, self.samples, self.errors = 'idle', [], []
        self.stop = threading.Event()
        self.thread = threading.Thread(target=self.run, daemon=True)

    def run(self):
        while not self.stop.is_set():
            phase, stamp = self.phase, time.monotonic()
            try:
                watts = int((self.sensor / 'power1_input').read_text()) / 1e6
                self.samples.append(dict(monotonic_seconds=stamp, phase=phase, watts=watts))
            except (OSError, ValueError) as error:
                self.errors.append(str(error))
            self.stop.wait(self.interval)

    def summary(self):
        result = {}
        for phase in sorted({s['phase'] for s in self.samples}):
            values = [s['watts'] for s in self.samples if s['phase'] == phase]
            result[phase] = dict(samples=len(values), mean_watts=statistics.mean(values),
                                 min_watts=min(values), max_watts=max(values))
        return result


def main():
    from tools.chat import Transport
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--contexts', nargs='+', type=int, default=[8, 32, 128])
    parser.add_argument('--decode-tokens', type=int, default=8)
    parser.add_argument('--repeats', type=int, default=2)
    parser.add_argument('--stage-sampling', action='store_true',
                        help='Approximate layer/head occupancy from read-only UIO MMIO samples')
    parser.add_argument('--results', type=Path, required=True)
    parser.add_argument('--transport', type=Path, default=ROOT / 'ps/token_transport')
    args = parser.parse_args()
    if args.repeats < 1 or not 1 <= args.decode_tokens <= 4096:
        parser.error('Positive repeats and decode tokens 1..4096 required')
    for length in args.contexts:
        prompt_ids(length)
        if length + 1 + args.decode_tokens > 4096:
            parser.error('Prompt and requested outputs exceed context capacity')
    sensors = [p.parent for p in Path('/sys/class/hwmon').glob('hwmon*/name')
               if p.read_text().strip() == 'ina260_u14']
    if len(sensors) != 1:
        raise RuntimeError('Expected exactly one ina260_u14 SOM power monitor')
    sampler = PowerSampler(sensors[0], 0.1)
    if args.stage_sampling:
        from tools.stage_sampling import StageSampler
        stage_sampler = StageSampler()
    else:
        stage_sampler = None
    record = dict(passed=False, scope='Synthetic token prompts; PL inference; no CPU equivalence claim',
                  timing='Host command wall time; prefill subtracts one hardware head duration, retaining overhead',
                  power_scope='INA260 VCC_SOM: combined SOM PS/PL/DDR, not isolated PL or wall power',
                  sample_interval_seconds=0.1, sensor=str(sensors[0].resolve()),
                  boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                  source_sha256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
                  transport_sha256=hashlib.sha256(args.transport.read_bytes()).hexdigest(), cases=[])
    args.results.parent.mkdir(parents=True, exist_ok=True)

    def save():
        record.update(power=sampler.summary(), power_samples=sampler.samples.copy(), power_errors=sampler.errors.copy())
        if stage_sampler:
            record['stage_sampling'] = stage_sampler.report()
        partial = args.results.with_suffix('.partial.json')
        partial.write_text(json.dumps(record, indent=2) + '\n')
        partial.replace(args.results)

    def generate(transport, tokens, limit):
        events = list(transport.generate(tokens, limit))
        return dict(output_ids=[e['id'] for e in events if e['event'] == 'token'], completion=events[-1])

    try:
        transport = Transport(args.transport)
    except BaseException:
        if stage_sampler:
            stage_sampler.close()
        raise
    sampler.thread.start()
    if stage_sampler:
        stage_sampler.start()
    expected = {}
    try:
        transport.clear()
        time.sleep(2)
        for length in args.contexts:
            for repeat in range(args.repeats):
                transport.clear()
                case = dict(context=length, repeat=repeat, prompt_ids=prompt_ids(length))
                sampler.phase = f'{length}/{repeat}/prefill'
                if stage_sampler:
                    stage_sampler.phase = sampler.phase
                case['prefill'] = generate(transport, case['prompt_ids'], 1)
                sampler.phase = f'{length}/{repeat}/decode'
                if stage_sampler:
                    stage_sampler.phase = sampler.phase
                case['decode'] = (generate(transport, [], args.decode_tokens)
                                  if case['prefill']['completion']['reason'] != 1 else None)
                sampler.phase = 'between_cases'
                if stage_sampler:
                    stage_sampler.phase = sampler.phase
                case['metrics'] = metrics(case['prefill']['completion'],
                    case['decode']['completion'] if case['decode'] else None, length)
                outputs = case['prefill']['output_ids'] + (case['decode']['output_ids'] if case['decode'] else [])
                case['repeat_matches'] = outputs == expected.setdefault(length, outputs)
                record['cases'].append(case)
                save()
                print(json.dumps(dict(context=length, repeat=repeat, **case['metrics'])), flush=True)
                if not case['repeat_matches']:
                    raise RuntimeError('Repeated prompt produced different output IDs')
        record['passed'] = not sampler.errors
    finally:
        transport.close()
        sampler.stop.set()
        sampler.thread.join()
        if stage_sampler:
            stage_sampler.stop()
        try:
            save()
        finally:
            if stage_sampler:
                stage_sampler.close()
    if not record['passed']:
        raise RuntimeError('Power sampling failed; inspect result errors')


if __name__ == '__main__':
    main()
