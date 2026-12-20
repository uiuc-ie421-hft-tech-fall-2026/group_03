#!/usr/bin/env python3
"""Run the bounded HP3 arbitration test with the control project's RTL sources."""

import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
VIVADO_BIN = Path(os.environ.get("VIVADO_BIN", "/tools/Xilinx/2025.2/Vivado/bin"))
PASS_LINE = "PASS: HP3 head/projection/attention ownership"


def run(command: list[str], cwd: Path) -> str:
    result = subprocess.run(command, cwd=cwd, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, check=False)
    if result.returncode or "ERROR:" in result.stdout or "Fatal:" in result.stdout:
        print(result.stdout)
        raise SystemExit(f"{Path(command[0]).name} failed")
    return result.stdout


def main() -> None:
    tcl = (ROOT / "scripts/create_control_project.tcl").read_text()
    match = re.search(r"foreach source \{([^}]+)\}", tcl)
    if not match:
        raise SystemExit("Cannot find control RTL source list")
    names = [name for name in match.group(1).split() if name.endswith(".sv")]
    # The monitor may be wired into the controller before its project list is updated.
    if (ROOT / "rtl/axi_bandwidth_monitor.sv").exists() and "axi_bandwidth_monitor.sv" not in names:
        names.insert(names.index("bitnet_control.sv"), "axi_bandwidth_monitor.sv")
    sources = [ROOT / "rtl" / name for name in names]
    sources.append(ROOT / "tests/head4_ownership_tb.sv")
    with tempfile.TemporaryDirectory(prefix="head4-ownership-") as directory:
        work = Path(directory)
        for name in ("quant_scale.mem", "quant_coeff.mem", "rope_frequency.mem", "rope_atan.mem"):
            shutil.copyfile(ROOT / "rtl" / name, work / name)
        run([str(VIVADO_BIN / "xvlog"), "-sv", *map(str, sources)], work)
        run([str(VIVADO_BIN / "xelab"), "work.head4_ownership_tb", "-timescale", "1ns/1ps",
             "-mt", "off", "-s", "head4_ownership_sim"], work)
        output = run([str(VIVADO_BIN / "xsim"), "head4_ownership_sim", "-R"], work)
        if PASS_LINE not in output:
            print(output)
            raise SystemExit("HP3 ownership test did not finish")
        print(PASS_LINE)


if __name__ == "__main__":
    main()
