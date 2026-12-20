"""Bind control build inputs to the artifacts of a completed Vivado run."""
import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ARTIFACTS = ('bitnet-control.bit', 'bitnet-control.xsa', 'timing.rpt', 'utilization.rpt', 'clock.json')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sources(root):
    # Include all RTL, including ROMs and wrappers, so new engines cannot be
    # silently omitted from an independently maintained packaging source list.
    paths = list((root / 'rtl').glob('*.sv')) + list((root / 'rtl').glob('*.v'))
    paths += list((root / 'rtl').glob('*.mem'))
    paths += list((root / 'boards/kv260').glob('*.tcl'))
    paths += list((root / 'boards/kv260').glob('*.xdc'))
    paths += [root / name for name in (
        'scripts/build_control.tcl', 'scripts/create_control_project.tcl', 'scripts/synth_limits.tcl',
        'tools/control_build.py', 'tools/control_clock.py', 'boards/kv260/memory.json',
        'model/layout.json', 'model/quant_tables.json')]
    return {str(p.relative_to(root)): digest(p) for p in sorted(paths)}


def begin(root=ROOT):
    build = root / 'build/control'
    build.mkdir(parents=True, exist_ok=True)
    (build / 'build-receipt.json').unlink(missing_ok=True)
    (build / 'build-inputs.json').write_text(json.dumps(sources(root), indent=2) + '\n')


def inputs(root=ROOT):
    saved = json.loads((root / 'build/control/build-inputs.json').read_text())
    if saved != sources(root):
        raise ValueError('Control sources changed during the build; rebuild required')
    return saved


def finish(root=ROOT):
    build = root / 'build/control'
    recorded_inputs = inputs(root)
    receipt = dict(sources=recorded_inputs, artifacts={name: digest(build / name) for name in ARTIFACTS})
    (build / 'build-receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')


def verify(root=ROOT):
    build = root / 'build/control'
    receipt = json.loads((build / 'build-receipt.json').read_text())
    if receipt['sources'] != sources(root):
        raise ValueError('Control sources differ from the completed build; rebuild required')
    if receipt['artifacts'] != {name: digest(build / name) for name in ARTIFACTS}:
        raise ValueError('Control artifacts differ from the completed build; rebuild required')
    return receipt


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['begin', 'inputs', 'finish', 'verify'])
    args = parser.parse_args()
    globals()[args.command]()
