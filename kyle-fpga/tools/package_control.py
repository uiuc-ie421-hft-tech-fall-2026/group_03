#!/usr/bin/env python3
"""Create an xmutil firmware package from the timing-checked control build."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
from tools.control_build import verify
from tools.control_clock import validate_clock

ROOT = Path(__file__).resolve().parents[1]


def timing_metrics(report):
    """Parse the Design Timing Summary row and its unconstrained-endpoint check."""
    match = re.search(r'checking unconstrained_internal_endpoints\s+\((\d+)\)', report)
    if match is None:
        raise ValueError('Timing report is missing the unconstrained-endpoint check')
    unconstrained = int(match.group(1))

    start = report.find('| Design Timing Summary')
    end = report.find('| Clock Summary', start)
    if start < 0 or end < 0:
        raise ValueError('Timing report is missing the Design Timing Summary section')
    section = report[start:end]
    lines = section.splitlines()
    header = next((line.split() for line in lines if 'WNS(ns)' in line and 'WHS(ns)' in line and 'WPWS(ns)' in line), None)
    if header is None:
        raise ValueError('Timing report is missing WNS/WHS/WPWS summary columns')
    row = None
    for line in lines:
        fields = line.split()
        if len(fields) >= 9:
            try:
                float(fields[0])
            except ValueError:
                continue
            row = fields
            break
    if row is None:
        raise ValueError('Timing report is missing the Design Timing Summary values')
    values = {}
    # The summary header contains multiword column labels, while its values are
    # whitespace-separated. These three fields occupy the first, fifth, ninth
    # positions in Vivado's fixed Design Timing Summary row.
    for name, index in (('WNS(ns)', 0), ('WHS(ns)', 4), ('WPWS(ns)', 8)):
        try:
            value = float(row[index])
        except (ValueError, IndexError) as error:
            raise ValueError(f'Invalid {name} in timing report') from error
        if not math.isfinite(value):
            raise ValueError(f'Non-finite {name} in timing report')
        values[name.removesuffix('(ns)').lower()] = value
    values['unconstrained_internal_endpoints'] = unconstrained
    return values


def validate_timing(report, period_ns, allow_negative_setup_ns=0.0):
    if not isinstance(period_ns, (int, float)) or not math.isfinite(period_ns) or period_ns <= 0:
        raise ValueError('Invalid timing clock period')
    if (not isinstance(allow_negative_setup_ns, (int, float)) or
            not math.isfinite(allow_negative_setup_ns) or allow_negative_setup_ns < 0):
        raise ValueError('Negative setup allowance must be finite and nonnegative')
    maximum = period_ns * 0.05
    if allow_negative_setup_ns > maximum + 1e-12:
        raise ValueError(f'Negative setup allowance exceeds 5% clock-period cap ({maximum:g} ns)')
    metrics = timing_metrics(report)
    if metrics['unconstrained_internal_endpoints'] != 0:
        raise ValueError('Control build has unconstrained internal timing endpoints')
    if metrics['whs'] < 0:
        raise ValueError(f'Control build has negative hold slack ({metrics["whs"]:g} ns)')
    if metrics['wpws'] < 0:
        raise ValueError(f'Control build has negative pulse-width slack ({metrics["wpws"]:g} ns)')
    if metrics['wns'] < -allow_negative_setup_ns:
        raise ValueError(f'Control build setup slack {metrics["wns"]:g} ns exceeds allowed negative margin ({allow_negative_setup_ns:g} ns)')
    metrics['allowed_negative_setup_ns'] = float(allow_negative_setup_ns)
    metrics['status'] = 'setup_exception' if metrics['wns'] < 0 else 'closed'
    metrics['board_validation_required'] = metrics['status'] == 'setup_exception'
    return metrics


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vivado-bin', type=Path, default=Path(os.environ.get('VIVADO_BIN', '/tools/Xilinx/2025.2/Vivado/bin')))
    parser.add_argument('--allow-negative-setup-ns', type=float, default=0.0,
                        help='Opt in to packaging with bounded negative setup slack (strict by default)')
    args = parser.parse_args()
    cfg = json.loads((ROOT / 'boards/kv260/memory.json').read_text())
    build = ROOT / 'build/control'
    try:
        receipt = verify(ROOT)
    except (OSError, ValueError, KeyError) as error:
        raise SystemExit(f'No valid completed control build: {error}') from error
    clocks=validate_clock(json.loads((build/'clock.json').read_text()),cfg['pl_clock_hz'])
    timing = (build / 'timing.rpt').read_text()
    try:
        timing_status = validate_timing(timing, clocks['output_period_ns'], args.allow_negative_setup_ns)
    except ValueError as error:
        raise SystemExit(f'Control build timing rejected: {error}') from error
    if args.allow_negative_setup_ns == 0 and 'All user specified timing constraints are met.' not in timing:
        raise SystemExit('Control build has not passed timing')
    output = ROOT / 'build/firmware/bitnet-control'
    output.mkdir(parents=True, exist_ok=True)
    bit = output / 'bitnet-control.bit'
    shutil.copyfile(build / bit.name, bit)
    bif = output / 'bitnet-control.bif'
    bif.write_text('all:\n{\n    bitnet-control.bit\n}\n')
    subprocess.run([str(args.vivado_bin / 'bootgen'), '-arch', 'zynqmp', '-image', bif.name,
                    '-process_bitstream', 'bin', '-w', 'on'], cwd=output, check=True)
    base, size = cfg['control_base'], cfg['control_bytes']
    dts = output / 'bitnet-control.dts'
    dts.write_text(f'''/dts-v1/;
/plugin/;
/ {{
    fragment@0 {{
        target = <&fpga_full>;
        __overlay__ {{
            #address-cells = <2>;
            #size-cells = <2>;
            firmware-name = "bitnet-control.bit.bin";
            resets = <&zynqmp_reset 116>, <&zynqmp_reset 117>,
                     <&zynqmp_reset 118>, <&zynqmp_reset 119>;
        }};
    }};
    fragment@1 {{
        target = <&amba>;
        __overlay__ {{
            #address-cells = <2>;
            #size-cells = <2>;
            bitnet_control: bitnet-control@{base:x} {{
                compatible = "generic-uio";
                linux,uio-name = "bitnet-control";
                reg = <0x{base >> 32:x} 0x{base & 0xffffffff:x} 0x{size >> 32:x} 0x{size & 0xffffffff:x}>;
                interrupt-parent = <&gic>;
                interrupts = <0 89 4>;
                clocks = <&zynqmp_clk 71>;
                clock-names = "s_axi_aclk";
                status = "okay";
            }};
        }};
    }};
}};
''')
    subprocess.run([str(args.vivado_bin / 'dtc'), '-@', '-I', 'dts', '-O', 'dtb',
                    '-o', str(output / 'bitnet-control.dtbo'), str(dts)], check=True)
    (output / 'shell.json').write_text(json.dumps({'shell_type': 'XRT_FLAT', 'num_slots': '1'}, indent=2) + '\n')
    files = ['bitnet-control.bit.bin', 'bitnet-control.dtbo', 'shell.json']
    manifest = dict(application='bitnet-control', board=cfg, clocks=clocks,
                    files={f: dict(bytes=(output / f).stat().st_size, sha256=sha(output / f)) for f in files},
                    sources=receipt['sources'],
                    build_artifacts=receipt['artifacts'],
                    timing=timing_status,
                    timing_sha256=sha(build / 'timing.rpt'))
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    print(f'PASS: firmware package at {output}')


if __name__ == '__main__':
    main()
