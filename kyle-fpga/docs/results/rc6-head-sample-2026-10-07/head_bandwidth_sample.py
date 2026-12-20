"""Sample interior per-port HP traffic during full-vocabulary head stages."""
import argparse
import hashlib
import json
from pathlib import Path
import threading
import time

from tools.chat import Transport
from tools.stage_sampling import ReadOnlyControlMap
from tools.model_spec import ROOT

POLL_SECONDS = 0.001
PORT_BASES = (0x920, 0x940, 0x960, 0x980)
COUNTERS = ('read_beats', 'write_beats', 'read_backpressure', 'memory_wait', 'ar_stall')


def snapshot(reader):
    """Read counters only if the whole sequential MMIO read is head-busy."""
    before = reader.read_u32(0x704)
    if not before & 1:
        return None
    magic, flags, cycles = reader.read_u32(0x900), reader.read_u32(0x908), reader.read_u32(0x904)
    ports = [dict(port=index, **{name: reader.read_u32(base + offset)
              for name, offset in zip(COUNTERS, (0, 4, 8, 12, 16))})
             for index, base in enumerate(PORT_BASES)]
    after = reader.read_u32(0x704)
    if not after & 1:
        return None
    if magic != 0x42575031:
        raise ValueError('Physical HP telemetry magic mismatch')
    if flags & 3:
        raise ValueError(f'HP telemetry overflow/protocol-invalid flags: 0x{flags:x}')
    return dict(monotonic_seconds=time.monotonic(), cycles=cycles, flags=flags, ports=ports)


class HeadSampler:
    def __init__(self, reader):
        self.reader = reader
        self.repeat = None
        self.samples = []
        self.error = None
        self.lock = threading.Lock()
        self.stop_event = threading.Event()
        self.thread = threading.Thread(target=self._run, name='head-hp-sampler', daemon=True)

    def set_repeat(self, repeat):
        with self.lock:
            self.repeat = repeat

    def start(self):
        self.thread.start()

    def _run(self):
        while not self.stop_event.is_set():
            start = time.monotonic()
            try:
                with self.lock:
                    repeat_before = self.repeat
                row = snapshot(self.reader)
                with self.lock:
                    if row is not None and repeat_before is not None and self.repeat == repeat_before:
                        row['repeat'] = repeat_before
                        self.samples.append(row)
            except (OSError, ValueError) as error:
                self.error = str(error)
                self.stop_event.set()
            self.stop_event.wait(max(0.0, POLL_SECONDS - (time.monotonic() - start)))

    def close(self):
        self.stop_event.set()
        self.thread.join()
        if self.error:
            raise RuntimeError(self.error)


def interior_delta(samples):
    """Return exact counter differences between two wholly head-busy reads."""
    if len(samples) < 2:
        raise ValueError(f'Need at least two head-busy counter snapshots; got {len(samples)}')
    first, last = samples[0], samples[-1]
    if last['cycles'] < first['cycles']:
        raise ValueError('HP window counter reset or wrapped inside head stage')
    if last['cycles'] == first['cycles']:
        raise ValueError('No positive cycle interval between head-busy snapshots')
    deltas = []
    for port, (a, b) in enumerate(zip(first['ports'], last['ports'])):
        row = {'port': port}
        for name in COUNTERS:
            if b[name] < a[name]:
                raise ValueError(f'HP port {port} {name} reset or wrapped inside head stage')
            row[name] = b[name] - a[name]
        deltas.append(row)
    return dict(sample_count=len(samples), flags_first=first['flags'], flags_last=last['flags'],
                first_monotonic_seconds=first['monotonic_seconds'],
                last_monotonic_seconds=last['monotonic_seconds'],
                sampled_cycles=last['cycles'] - first['cycles'], ports=deltas)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--transport', type=Path, default=ROOT / 'ps/token_transport')
    parser.add_argument('--repeats', type=int, default=3)
    parser.add_argument('--prompt-token', type=int, default=13)
    parser.add_argument('--head-ports', type=int, choices=(1, 2, 4), default=4,
                        help='Expected instantiated head DMA port count (default: 4)')
    parser.add_argument('--results', type=Path)
    args = parser.parse_args()
    if not 1 <= args.repeats <= 100 or not 0 <= args.prompt_token < 128256:
        parser.error('repeats must be 1..100 and prompt token must be in the vocabulary')

    reader = ReadOnlyControlMap()
    try:
        transport = Transport(args.transport)
    except BaseException:
        reader.close()
        raise
    sampler = HeadSampler(reader)
    sampler_started = False
    try:
        capabilities = reader.read_u32(0x008)
        if not capabilities & 0x8000 or reader.read_u32(0x900) != 0x42575031:
            raise ValueError('Firmware does not expose physical HP telemetry')
        if bool(capabilities & 0x4000) != (args.head_ports > 1):
            raise ValueError('Expected head port count disagrees with firmware parallel-head capability')
        head_ports = args.head_ports
        clock_hz = reader.read_u32(0x00c)
        sampler.start()
        sampler_started = True
        records = []
        for repeat in range(args.repeats):
            transport.clear()
            sampler.set_repeat(repeat)
            events = list(transport.generate([args.prompt_token], 1))
            sampler.set_repeat(None)
            done = events[-1]
            if (done.get('event') != 'done' or done.get('tokens') != 1 or
                    done.get('generated_count') != 1 or done.get('stop_requested') is not False or
                    len([event for event in events if event.get('event') == 'token']) != 1):
                raise ValueError('Expected exactly one generated output per sample')
            bandwidth = done.get('bandwidth')
            if not isinstance(bandwidth, dict) or bandwidth.get('scope') != 'physical_hp_axi_128bit':
                raise ValueError('Missing completed generation-window HP telemetry')
            if bandwidth.get('counter_overflow') is not False or bandwidth.get('protocol_invalid') is not False:
                raise ValueError('Completed generation window reports overflow or protocol invalidity')
            if (bandwidth.get('window_cycles') != done.get('cycles_mod_2_32') or
                    bandwidth.get('clock_hz') != done.get('clock_hz') or
                    bandwidth.get('clock_hz') != clock_hz or bandwidth.get('beat_bytes') != 16 or
                    len(bandwidth.get('ports', [])) != 4):
                raise ValueError('Generation and HP monitor windows disagree')

            head_cycles, head_reads = reader.read_u32(0x720), reader.read_u32(0x72c)
            head_writes, head_rows, head_errors = (reader.read_u32(r) for r in (0x730, 0x734, 0x738))
            expected_reads = (128256 + head_ports) * 320
            if (head_cycles <= 0 or head_cycles != done.get('last_head_cycles') or
                    head_reads != expected_reads or head_writes != 0 or
                    head_rows != 128256 or head_errors != 0):
                raise ValueError('Completed head aggregate counters differ from a full-vocabulary run')
            whole = snapshot_completed(reader)
            if whole['cycles'] != bandwidth['window_cycles'] or whole['ports'] != bandwidth['ports']:
                raise ValueError('Live HP registers differ from token_transport completion telemetry')

            with sampler.lock:
                samples = [sample.copy() for sample in sampler.samples if sample['repeat'] == repeat]
            interior = interior_delta(samples)
            interior_reads = sum(port['read_beats'] for port in interior['ports'])
            interior['fraction_of_head_read_beats'] = interior_reads / head_reads
            interior['fraction_of_head_cycles'] = interior['sampled_cycles'] / head_cycles
            records.append(dict(repeat=repeat, prompt_token=args.prompt_token,
                output_token=next(event['id'] for event in events if event.get('event') == 'token'),
                generation_cycles=done['cycles_mod_2_32'], generation_bandwidth=bandwidth,
                head_cycles=head_cycles, head_read_beats=head_reads, head_write_beats=head_writes,
                head_completed_rows=head_rows, head_errors=head_errors, interior=interior))
        result = dict(passed=True, clock_hz=clock_hz, capabilities=capabilities,
            head_ports=head_ports, repeats=records, poll_interval_seconds=POLL_SECONDS,
            source_sha256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
            transport_sha256=hashlib.sha256(args.transport.read_bytes()).hexdigest(),
            boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
            scope='Per-port deltas between first and last snapshots wholly inside head_busy. '
                  'Interior values omit head-stage boundary traffic; generation telemetry covers the whole command.',
            limitations='Snapshots are sequential read-only MMIO at 1 ms cadence, not an atomic counter latch. '
                        'They add PS read traffic and bound neither the omitted edge counts nor DDR-controller service time.')
    finally:
        try:
            if sampler_started:
                sampler.close()
        finally:
            try:
                transport.close()
            finally:
                reader.close()
    rendered = json.dumps(result, indent=2) + '\n'
    if args.results:
        args.results.parent.mkdir(parents=True, exist_ok=True)
        args.results.write_text(rendered)
    print(rendered, end='')


def snapshot_completed(reader):
    """Read the completed full-window counters after the generation command."""
    flags, cycles = reader.read_u32(0x908), reader.read_u32(0x904)
    if flags & 3:
        raise ValueError(f'HP telemetry overflow/protocol-invalid flags: 0x{flags:x}')
    return dict(cycles=cycles, ports=[dict(port=index, **{name: reader.read_u32(base + offset)
        for name, offset in zip(COUNTERS, (0, 4, 8, 12, 16))})
        for index, base in enumerate(PORT_BASES)])


if __name__ == '__main__':
    main()
