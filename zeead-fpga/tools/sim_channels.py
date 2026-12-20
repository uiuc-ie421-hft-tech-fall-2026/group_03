#!/usr/bin/env python3
"""Simulate bitnet_control with per-channel AXI ports (MVM_PORTS of 8 or more)."""

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
VIVADO_BIN = Path(os.environ.get("VIVADO_BIN", "/tools/Xilinx/2025.2/Vivado/bin"))


def run(command: list[str], cwd: Path) -> str:
    result = subprocess.run(command, cwd=cwd, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, check=False)
    if result.returncode or "ERROR:" in result.stdout or "Fatal:" in result.stdout:
        print(result.stdout)
        raise SystemExit(f"{Path(command[0]).name} failed")
    return result.stdout


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--channels", type=int, default=16)
    parser.add_argument("--shared-quant", type=int, choices=(0, 1), default=1)
    parser.add_argument("--group-heads", type=int, default=2)
    args = parser.parse_args()
    tcl = (ROOT / "scripts/create_control_project.tcl").read_text()
    match = re.search(r"foreach source \{([^}]+)\}", tcl)
    if not match:
        raise SystemExit("Cannot find control RTL source list")
    names = [name for name in match.group(1).split() if name.endswith(".sv")]
    if "axi_bandwidth_monitor.sv" not in names:
        names.insert(names.index("bitnet_control.sv"), "axi_bandwidth_monitor.sv")
    sources = [ROOT / "rtl" / name for name in names]
    sources += [ROOT / "tests/axi_test_memory.sv", ROOT / "tests/bitnet_channels_tb.sv"]
    with tempfile.TemporaryDirectory(prefix="channels-") as directory:
        work = Path(directory)
        for name in ("quant_scale.mem", "quant_coeff.mem", "rope_frequency.mem", "rope_atan.mem"):
            shutil.copyfile(ROOT / "rtl" / name, work / name)
        run([str(VIVADO_BIN / "xvlog"), "-sv", "-d", "BITNET_CHANNEL_PORTS", *map(str, sources)], work)
        run([str(VIVADO_BIN / "xelab"), "work.bitnet_channels_tb", "-timescale", "1ns/1ps",
             "-generic_top", f"CHANNELS={args.channels}",
             "-generic_top", f"SHARED_QUANT={args.shared_quant}",
             "-generic_top", f"GROUP_HEADS={args.group_heads}",
             "-mt", "off", "-s", "channels_sim"], work)
        output = run([str(VIVADO_BIN / "xsim"), "channels_sim", "-R"], work)
        passed = [line for line in output.splitlines() if line.startswith("PASS:")]
        if not passed:
            print(output)
            raise SystemExit("Channel test did not finish")
        for line in output.splitlines():
            if line.split(":")[0] in ("ddr test", "attention", "matvec", "head", "ownership"):
                print(line.rstrip())
        print(passed[-1])


if __name__ == "__main__":
    main()
