"""Bounded one-beat-per-cycle BODY INPUT and 512-element flush check."""

import os
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
VIVADO_BIN = Path(os.environ.get("VIVADO_BIN", "/tools/Xilinx/2025.2/Vivado/bin"))
SOURCES = [ROOT / path for path in (
    "rtl/bitnet_fp32_pkg.sv", "rtl/fp32_cascade_sum.sv",
    "tests/fp32_cascade_body_ii_tb.sv")]
PASS = "PASS: two 512-beat BODY chunks, II=1"


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="cascade-body-ii-") as directory:
        for name, arguments in (
            ("xvlog", ["-sv", *map(str, SOURCES)]),
            ("xelab", ["work.fp32_cascade_body_ii_tb", "-timescale", "1ns/1ps",
                        "-mt", "off", "-s", "cascade_body_ii_sim"]),
            ("xsim", ["cascade_body_ii_sim", "-R"]),
        ):
            result = subprocess.run([str(VIVADO_BIN / name), *arguments], cwd=directory,
                                    text=True, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, check=False)
            if result.returncode or "Fatal:" in result.stdout or "ERROR:" in result.stdout:
                print(result.stdout)
                raise SystemExit(f"{name} failed")
            if name == "xsim":
                if PASS not in result.stdout:
                    print(result.stdout)
                    raise SystemExit("BODY II test did not complete")
                print(next(line for line in result.stdout.splitlines() if PASS in line))


if __name__ == "__main__":
    main()
