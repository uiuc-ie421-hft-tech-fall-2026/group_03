"""Run physical cursor acceptance at context 4096; timeout extends the wait bound, not compute speed."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import struct
import threading
import time

from tools.chat import Transport, parse_irq_timeout_ms
from tools.generation_profile import prompt_ids

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_IRQ_TIMEOUT_MS = 21600000
MAX_IRQ_TIMEOUT_MS = 86400000


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def ids_sha256(tokens):
    return hashlib.sha256(b''.join(struct.pack('<I', token) for token in tokens)).hexdigest()


def validate_short_completion(result, prompt_count):
    completion = result['completion']
    if (len(result['output_ids']) != 1 or completion.get('status') != 258 or
            completion.get('reason') not in (1, 2) or completion.get('tokens') != 1 or
            completion.get('generated_count') != 1 or
            completion.get('append_position') != prompt_count + 1 or
            completion.get('processing_position') != prompt_count or
            completion.get('kv_prefix') != prompt_count):
        raise ValueError('Short control prompt violated completion/cursor invariants')


def validate_long_prefill(result, prompt_count):
    completion = result['completion']
    if (len(result['output_ids']) != 1 or completion.get('status') != 258 or
            completion.get('reason') not in (1, 2) or completion.get('tokens') != 1 or
            completion.get('generated_count') != 1 or
            completion.get('append_position') != prompt_count + 1 or
            completion.get('processing_position') != prompt_count or
            completion.get('kv_prefix') != prompt_count):
        raise ValueError('Long prefill violated completion/cursor invariants')


def validate_capacity_stop(result):
    completion = result['completion']
    if (len(result['output_ids']) != 1 or completion.get('status') != 258 or
            completion.get('reason') != 3 or completion.get('tokens') != 1 or
            completion.get('generated_count') != 1 or completion.get('append_position') != 4096 or
            completion.get('processing_position') != 4095 or completion.get('kv_prefix') != 4095):
        raise ValueError('Expected one generated token followed by a clean 4096-capacity stop')


class Progress:
    def __init__(self, path, record):
        self.path = path
        self.partial = path.with_suffix('.partial.json')
        self.record = record
        self.lock = threading.Lock()
        self.save_lock = threading.Lock()
        self.started = time.monotonic()
        self.phase_started = self.started
        self.phase = 'preflight'
        self.current = None
        self.stop = threading.Event()
        self.thread = threading.Thread(target=self._heartbeat, name='acceptance-progress', daemon=True)

    def start(self):
        self.thread.start()
        self.save()

    def set_phase(self, phase, current=None):
        with self.lock:
            self.phase = phase
            self.phase_started = time.monotonic()
            self.current = json.loads(json.dumps(current)) if current is not None else None
        self.save()

    def update_current(self, current):
        with self.lock:
            self.current = json.loads(json.dumps(current))
        self.save()

    def update(self, **values):
        with self.lock:
            self.record.update(values)

    def checks(self):
        with self.lock:
            return dict(self.record['checks'])

    def append_command(self, result):
        with self.lock:
            self.record['commands'].append(json.loads(json.dumps(result)))
            self.current = None

    def _snapshot(self):
        with self.lock:
            result = json.loads(json.dumps(self.record))
            phase = self.phase
            phase_started = self.phase_started
            current = self.current
        now = time.monotonic()
        result.update(status='running', phase=phase, current_command=current,
                      elapsed_seconds=now-self.started,
                      phase_elapsed_seconds=now-phase_started,
                      progress_updated_utc=datetime.now(timezone.utc).isoformat())
        return result

    def save(self, final=False):
        with self.save_lock:
            result = self._snapshot()
            target = self.partial
            if final:
                target = self.path
                result['status'] = 'complete' if result.get('passed') else 'failed'
            target.parent.mkdir(parents=True, exist_ok=True)
            temporary = target.with_name(target.name + '.tmp')
            temporary.write_text(json.dumps(result, indent=2) + '\n')
            temporary.replace(target)
            if final:
                self.partial.unlink(missing_ok=True)

    def _heartbeat(self):
        while not self.stop.wait(30):
            try:
                self.save()
            except OSError:
                # The final save will report persistent storage errors.
                pass

    def close(self):
        self.stop.set()
        if self.thread.is_alive():
            self.thread.join()


def command(transport, progress, label, tokens, limit):
    record = dict(label=label, prompt_tokens=len(tokens), prompt_sha256=ids_sha256(tokens),
                  requested_outputs=limit, started_utc=datetime.now(timezone.utc).isoformat(),
                  started_monotonic_seconds=time.monotonic(), output_ids=[])
    progress.set_phase(label, record)
    started = time.monotonic()
    completion = None
    for event in transport.generate(tokens, limit):
        if event['event'] == 'token':
            record['output_ids'].append(event['id'])
        elif event['event'] == 'done':
            completion = event
            record['completion'] = event
        record['elapsed_seconds'] = time.monotonic() - started
        progress.update_current(record)
    if completion is None:
        raise RuntimeError(f'{label}: transport ended without a completion record')
    record['elapsed_seconds'] = time.monotonic() - started
    progress.append_command(record)
    progress.set_phase('between_commands')
    return record


def run(args):
    manifest_bytes = args.firmware_manifest.read_bytes()
    manifest = json.loads(manifest_bytes)
    if manifest.get('application') != 'bitnet-control' or 'bitnet-control.bit.bin' not in manifest.get('files', {}):
        raise ValueError('Firmware manifest is not a bitnet-control package')
    firmware_files = {}
    for name, expected in manifest['files'].items():
        packaged = args.firmware_manifest.parent / name
        data = packaged.read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        if len(data) != expected.get('bytes') or digest != expected.get('sha256'):
            raise ValueError(f'Firmware package file does not match supplied manifest: {name}')
        firmware_files[name] = dict(bytes=len(data), sha256=digest)
    prompt_short = prompt_ids(8)
    prompt_long = prompt_ids(4094)
    if len(prompt_long) != 4094:
        raise AssertionError('generation_profile prompt generator contract changed')
    script_path = Path(__file__).resolve()
    source_hashes = {
        'acceptance_script': sha256(script_path),
        'tools/chat.py': sha256(ROOT/'tools/chat.py'),
        'tools/generation_profile.py': sha256(ROOT/'tools/generation_profile.py'),
        'ps/token_transport.c': sha256(ROOT/'ps/token_transport.c'),
        'ps/uio_control.c': sha256(ROOT/'ps/uio_control.c'),
        'transport_binary': sha256(args.transport),
    }
    model_manifest = ROOT/'build/model/manifest.json'
    record = dict(passed=False, scope='Physical synthetic-token generation and context/cursor boundary; no CPU equivalence claim',
                  started_utc=datetime.now(timezone.utc).isoformat(), boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                  supplied_firmware_manifest_path=str(args.firmware_manifest),
                  supplied_firmware_manifest_sha256=hashlib.sha256(manifest_bytes).hexdigest(),
                  firmware_package_files=firmware_files,
                  firmware_identity='Supplied package verified; active PL bitstream identity is not queried.',
                  firmware_source_sha256=manifest.get('sources'),
                  firmware_build_artifacts=manifest.get('build_artifacts'),
                  transport_timeout_ms=args.irq_timeout_ms,
                  timeout_semantics='Per-IRQ finite wait bound; long prefill remains actual hardware compute time.',
                  source_sha256=source_hashes,
                  model_manifest_sha256=sha256(model_manifest) if model_manifest.is_file() else None,
                  short_prompt_sha256=ids_sha256(prompt_short), long_prompt_tokens=len(prompt_long),
                  long_prompt_sha256=ids_sha256(prompt_long), commands=[], checks={})
    progress = Progress(args.results, record)
    progress.start()
    transport = None
    error = None
    try:
        if not args.transport.is_file() or not os.access(args.transport, os.X_OK):
            raise ValueError(f'Transport executable is missing or not executable: {args.transport}')
        transport = Transport(args.transport, irq_timeout_ms=args.irq_timeout_ms)
        progress.update(transport_ready=dict(expected_capacity=4096,
                                             initial_append_position=transport.position))

        transport.clear()
        short_before = command(transport, progress, 'short-control-before-long-run', prompt_short, 1)
        validate_short_completion(short_before, len(prompt_short))
        transport.clear()

        long_prefill = command(transport, progress, 'context-4094-prefill', prompt_long, 1)
        validate_long_prefill(long_prefill, len(prompt_long))
        capacity = command(transport, progress, 'capacity-final-token', [], 2)
        validate_capacity_stop(capacity)
        try:
            list(transport.generate([prompt_short[0]], 1))
        except ValueError as caught:
            if 'context is full' not in str(caught).lower():
                raise
            guard_rejection = str(caught)
        else:
            raise ValueError('Transport did not reject a prompt at full context')
        transport.clear()
        short_after = command(transport, progress, 'short-control-after-long-run', prompt_short, 1)
        validate_short_completion(short_after, len(prompt_short))
        if short_before['output_ids'] != short_after['output_ids']:
            raise ValueError('Short prompt output changed after long-context clear')
        checks = progress.checks()
        checks.update(long_prefill_cursors=True, capacity_stop_at_4096=True,
                      append_rejected_locally=True, append_rejection=guard_rejection,
                      short_prompt_repeat_match=True)
        progress.update(checks=checks)
        transport.clear()
        progress.update(checks=dict(checks, final_clear=True), passed=True)
    except BaseException as caught:
        error = caught
        progress.update(passed=False, error_type=type(caught).__name__, error=str(caught))
    finally:
        if transport is not None:
            try:
                transport.close()
                progress.update(transport_exit_code=transport.process.returncode)
                if transport.process.returncode != 0:
                    progress.update(passed=False, cleanup_error=f'token_transport exited {transport.process.returncode}')
            except BaseException as caught:
                progress.update(passed=False, cleanup_error=f'{type(caught).__name__}: {caught}')
        progress.set_phase('finished')
        progress.close()
        progress.save(final=True)
    if error is not None:
        raise error
    if not progress.record.get('passed'):
        raise RuntimeError('Full-context acceptance failed; inspect the saved result')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--results', type=Path, required=True)
    parser.add_argument('--transport', type=Path, default=ROOT/'ps/token_transport')
    parser.add_argument('--firmware-manifest', type=Path,
                        default=ROOT/'build/firmware/bitnet-control/manifest.json')
    parser.add_argument('--irq-timeout-ms', type=parse_irq_timeout_ms, default=DEFAULT_IRQ_TIMEOUT_MS,
                        help='Finite per-IRQ wait bound; 1000..86400000 ms (default 6 hours)')
    args = parser.parse_args()
    if not 1000 <= args.irq_timeout_ms <= MAX_IRQ_TIMEOUT_MS:
        parser.error(f'--irq-timeout-ms must be 1000..{MAX_IRQ_TIMEOUT_MS}')
    run(args)


if __name__ == '__main__':
    main()
