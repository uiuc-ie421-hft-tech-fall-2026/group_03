"""Read-only, approximate sampling of resident-layer and LM-head occupancy."""
import hashlib
import mmap
import os
from pathlib import Path
import struct
import threading
import time


CONTROL_BASE = 0xA4000000
CONTROL_SIZE = 0x10000
FIRMWARE_MAGIC = 0x424E5431  # BNT1
HEAD_STATUS = 0x704
LAYER_STATUS = 0x504
LAYER_STAGES = 0x52C
POLL_INTERVAL_SECONDS = 0.001
MAX_WEIGHT_SECONDS = POLL_INTERVAL_SECONDS * 5

STAGE_NAMES = {
    0: 'input_norm', 1: 'q_projection', 2: 'k_projection', 3: 'v_projection',
    4: 'q_rope', 5: 'k_rope', 6: 'attention', 7: 'attention_norm',
    8: 'output_projection', 9: 'attention_residual', 10: 'ffn_norm',
    11: 'gate_projection', 12: 'up_projection', 13: 'ffn_relu',
    14: 'ffn_product', 15: 'ffn_norm_projection', 16: 'down_projection',
    17: 'ffn_residual',
}
PROJECTION_STAGES = {1, 2, 3, 8, 11, 12, 16}
CATEGORIES = ('head', 'attention', 'projection', 'other', 'idle', 'unknown')


def classify_snapshot(head_before, layer_before, stage_before, stage_after,
                      layer_after, head_after):
    """Classify a pair of read-only MMIO snapshots, rejecting races."""
    head_before, head_after = head_before & 1, head_after & 1
    layer_before, layer_after = layer_before & 1, layer_after & 1
    if head_before != head_after or layer_before != layer_after:
        return 'unknown', None
    if layer_before and stage_before != stage_after:
        return 'unknown', None
    if head_before and layer_before:
        return 'unknown', None
    if head_before:
        return 'head', None
    if layer_before:
        stage = stage_before & 0x1F
        if stage not in STAGE_NAMES:
            return 'unknown', None
        if stage == 6:
            return 'attention', stage
        if stage in PROJECTION_STAGES:
            return 'projection', stage
        return 'other', stage
    return 'idle', None


class ReadOnlyControlMap:
    """Validate and map the single expected bitnet-control UIO aperture."""

    def __init__(self, sysfs=Path('/sys/class/uio'), dev=Path('/dev')):
        matches = []
        for name_file in sorted(sysfs.glob('uio*/name')):
            try:
                if name_file.read_text().strip() == 'bitnet-control':
                    matches.append(name_file.parent)
            except OSError:
                continue
        if len(matches) != 1:
            raise RuntimeError(f'Expected exactly one bitnet-control UIO device, found {len(matches)}')

        uio = matches[0]
        maps = uio / 'maps/map0'
        address = int((maps / 'addr').read_text().strip(), 0)
        size = int((maps / 'size').read_text().strip(), 0)
        offset = int((maps / 'offset').read_text().strip(), 0)
        if address != CONTROL_BASE or size != CONTROL_SIZE or offset != 0:
            raise RuntimeError(
                f'Unexpected bitnet-control map: address=0x{address:x} size={size} offset={offset}')

        self.device = dev / uio.name
        self.address = address
        self.size = size
        self.fd = os.open(self.device, os.O_RDONLY | os.O_CLOEXEC)
        self.mapping = None
        try:
            self.mapping = mmap.mmap(self.fd, size, flags=mmap.MAP_SHARED, prot=mmap.PROT_READ)
            if self.read_u32(0) != FIRMWARE_MAGIC:
                raise RuntimeError('bitnet-control firmware magic mismatch')
        except BaseException:
            if self.mapping is not None:
                self.mapping.close()
            os.close(self.fd)
            raise

    def read_u32(self, offset):
        return struct.unpack_from('<I', self.mapping, offset)[0]

    def sample(self):
        head_before = self.read_u32(HEAD_STATUS)
        layer_before = self.read_u32(LAYER_STATUS)
        stage_before = self.read_u32(LAYER_STAGES) & 0x1F
        stage_after = self.read_u32(LAYER_STAGES) & 0x1F
        layer_after = self.read_u32(LAYER_STATUS)
        head_after = self.read_u32(HEAD_STATUS)
        return classify_snapshot(head_before, layer_before, stage_before,
                                 stage_after, layer_after, head_after)

    def metadata(self):
        return dict(device=str(self.device), address=f'0x{self.address:08x}',
                    size_bytes=self.size, firmware_magic=f'0x{FIRMWARE_MAGIC:08x}')

    def close(self):
        self.mapping.close()
        os.close(self.fd)


class StageSampler:
    """Poll busy/stage registers and estimate occupancy by profile phase."""

    def __init__(self, reader=None, interval=POLL_INTERVAL_SECONDS):
        self.reader = reader or ReadOnlyControlMap()
        self.interval = interval
        self._phase = 'idle'
        self._phase_lock = threading.Lock()
        self._data_lock = threading.Lock()
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._run, name='stage-sampler', daemon=True)
        self._buckets = {}
        self.errors = []
        self.error_count = 0
        self._previous = None

    @property
    def phase(self):
        with self._phase_lock:
            return self._phase

    @phase.setter
    def phase(self, value):
        with self._phase_lock:
            self._phase = value

    def start(self):
        self._thread.start()

    def _add(self, phase, category, stage, elapsed):
        if phase == 'idle' or elapsed <= 0:
            return
        phase_bucket = self._buckets.setdefault(
            phase, dict(samples=0, estimated_seconds=0.0, categories={}, states={}))
        phase_bucket['estimated_seconds'] += elapsed
        category_bucket = phase_bucket['categories'].setdefault(
            category, dict(samples=0, estimated_seconds=0.0))
        category_bucket['estimated_seconds'] += elapsed
        state = 'stage_' + str(stage) if stage is not None else category
        state_bucket = phase_bucket['states'].setdefault(
            state, dict(category=category, samples=0, estimated_seconds=0.0,
                        stage_name=STAGE_NAMES.get(stage) if stage is not None else None))
        state_bucket['estimated_seconds'] += elapsed

    def _count_sample(self, phase, category, stage):
        bucket = self._buckets.setdefault(
            phase, dict(samples=0, estimated_seconds=0.0, categories={}, states={}))
        bucket['samples'] += 1
        category_bucket = bucket['categories'].setdefault(
            category, dict(samples=0, estimated_seconds=0.0))
        category_bucket['samples'] += 1
        state = 'stage_' + str(stage) if stage is not None else category
        state_bucket = bucket['states'].setdefault(
            state, dict(category=category, samples=0, estimated_seconds=0.0,
                        stage_name=STAGE_NAMES.get(stage) if stage is not None else None))
        state_bucket['samples'] += 1

    def _run(self):
        while not self._stop.is_set():
            phase = self.phase
            before = time.monotonic()
            try:
                category, stage = self.reader.sample()
            except (OSError, ValueError, struct.error) as error:
                category, stage = 'unknown', None
                message = str(error)
                with self._data_lock:
                    self.error_count += 1
                    if message not in self.errors and len(self.errors) < 8:
                        self.errors.append(message)
            stamp = (before + time.monotonic()) / 2
            with self._data_lock:
                self._count_sample(phase, category, stage)
                if self._previous is not None:
                    previous_stamp, previous_phase, previous_category, previous_stage = self._previous
                    elapsed = min(max(0.0, stamp - previous_stamp), MAX_WEIGHT_SECONDS)
                    self._add(previous_phase, previous_category, previous_stage, elapsed)
                self._previous = (stamp, phase, category, stage)
            self._stop.wait(self.interval)

    def stop(self):
        self.phase = 'idle'
        self._stop.set()
        self._thread.join()

    def report(self):
        with self._data_lock:
            phases = {}
            for name, bucket in sorted(self._buckets.items()):
                if name == 'idle':
                    continue
                categories = {}
                for category in CATEGORIES:
                    values = bucket['categories'].get(category, dict(samples=0, estimated_seconds=0.0))
                    categories[category] = dict(values)
                    categories[category]['fraction_of_sampled_phase'] = (
                        values['estimated_seconds'] / bucket['estimated_seconds']
                        if bucket['estimated_seconds'] else None)
                states = {}
                for state, values in bucket['states'].items():
                    states[state] = dict(values)
                    states[state]['fraction_of_sampled_phase'] = (
                        values['estimated_seconds'] / bucket['estimated_seconds']
                        if bucket['estimated_seconds'] else None)
                phases[name] = dict(samples=bucket['samples'],
                                    estimated_sampled_seconds=bucket['estimated_seconds'],
                                    categories=categories, states=states)
            error_count, errors = self.error_count, self.errors.copy()
        return dict(enabled=True, poll_interval_seconds=self.interval,
                    passed=error_count == 0, total_read_errors=error_count,
                    source_sha256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
                    timing='Approximate occupancy from read-only UIO MMIO samples; monotonic intervals are capped at five poll periods and weighted to the preceding sample. Not hardware stall or DDR counters.',
                    register_offsets=dict(head_busy='0x704 bit 0', layer_busy='0x504 bit 0',
                                          active_stage='0x52c low 5 bits'),
                    stage_names={str(stage): name for stage, name in STAGE_NAMES.items()},
                    device=self.reader.metadata(), phases=phases,
                    read_error_messages=errors)

    def close(self):
        if self._thread.is_alive():
            self.stop()
        self.reader.close()
