"""Check U55C routed timing and the frequency Vitis actually packaged."""
import argparse
from decimal import Decimal
import re
from pathlib import Path


def check(report, image_info, cfg, link_log=''):
    target = re.search(r"^kernel_frequency\s*=\s*0:(\d+)\s*$", cfg, re.M)
    if not target:
        raise ValueError("missing clock 0 frequency in the U55C link config")
    mhz = int(target[1])

    lines = report.splitlines()
    header = next((i for i, line in enumerate(lines)
                   if line.lstrip().startswith("WNS(ns)")), None)
    if header is None:
        raise ValueError("missing routed Design Timing Summary")
    fields = lines[header + 2].split()
    if len(fields) != 12:
        raise ValueError("unexpected routed Design Timing Summary format")
    for name, start in (("setup", 0), ("hold", 4), ("pulse width", 8)):
        worst, total, failing, endpoints = fields[start:start + 4]
        if name == 'setup' and int(failing) > 0:
            continue  # The documented Vitis fallback is checked below.
        if not (float(worst) >= 0 and float(total) == 0
                and int(failing) == 0 and int(endpoints) > 0):
            raise ValueError(f"{name}: worst slack {worst} ns, {failing}/{endpoints} failing")
    clock = re.search(
        r"^\s*clk_kernel_00_unbuffered_net\s+\{[^}]+\}\s+[\d.]+\s+([\d.]+)\s*$",
        report, re.M)
    if not clock or float(clock[1]) != mhz:
        raise ValueError(f"routed report does not constrain the kernel clock to {mhz} MHz")

    data_clock = re.search(
        r"Name:\s+DATA_CLK\s+Index:\s+\d+\s+Type:\s+DATA\s+Frequency:\s+([\d.]+) MHz",
        image_info)
    system_clock = re.search(
        r"Name:\s+ulp_ucs_aclk_kernel_00\s+Type:\s+SCALABLE\s+"
        r"Default Freq:\s+[\d.]+ MHz\s+Requested Freq:\s+([\d.]+) MHz\s+"
        r"Achieved Freq:\s+([\d.]+) MHz", image_info)
    if not data_clock or not system_clock or Decimal(system_clock[1]) != mhz:
        raise ValueError(f"missing xclbin clock metadata for the {mhz} MHz request")
    achieved = Decimal(system_clock[2])
    packaged = Decimal(data_clock[1])
    if not int(fields[2]) and achieved == packaged == mhz:
        return f"{mhz} MHz. Routed setup WNS {fields[0]} ns and hold WHS {fields[4]} ns with zero failing endpoints."

    scaled = re.search(
        r'\[AUTO-FREQ-SCALING-04\].*?ulp_ucs/aclk_kernel_00 has an original frequency equal to '
        r'([\d.]+) MHz\. The frequency has been automatically changed to ([\d.]+) MHz.*?clock Id is 0\.',
        link_log)
    if (not scaled or Decimal(scaled[1]) != mhz or Decimal(scaled[2]) != achieved
            or not 0 < packaged == int(achieved) <= achieved < mhz):
        raise ValueError('xclbin does not record a supported Vitis kernel clock reduction')

    intra = report.split('| Intra Clock Table', 1)[1].split('| Inter Clock Table', 1)[0]
    kernel_rows = [line.split()[1:4] for line in intra.splitlines()
                   if line.split()[:1] == ['clk_kernel_00_unbuffered_net']]
    if kernel_rows != [fields[:3]] or int(fields[2]) <= 0 or Decimal(fields[0]) >= 0:
        raise ValueError('setup failures are not confined to single-domain kernel timing')

    # The report prints slack to three decimals. Account for its rounding.
    scaled_margin = Decimal(1000) / achieved - Decimal(1000) / mhz + Decimal(fields[0])
    if scaled_margin < Decimal('0.0005'):
        raise ValueError('Vitis clock reduction does not cover the reported kernel setup slack')
    return (f"Vitis scaled the {mhz} MHz target to {achieved} MHz and packaged DATA_CLK at {packaged} MHz. "
            f"Routed setup WNS at {mhz} MHz was {fields[0]} ns, confined to the kernel clock. "
            f"Hold and pulse-width checks passed.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    parser.add_argument("image_info", type=Path)
    parser.add_argument("config", type=Path)
    parser.add_argument('--link-log', type=Path)
    args = parser.parse_args()
    try:
        print(check(args.report.read_text(), args.image_info.read_text(), args.config.read_text(),
                    args.link_log.read_text() if args.link_log else ''))
    except (ValueError, OSError, IndexError) as exc:
        parser.exit(1, f"U55C timing check failed: {exc}\n")
