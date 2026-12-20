"""Bounded continuous-row and blocked-output LM-head stream check."""

import os
from pathlib import Path
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
VIVADO_BIN = Path(os.environ.get("VIVADO_BIN", "/tools/Xilinx/2025.2/Vivado/bin"))
SOURCES = [ROOT / path for path in (
    "rtl/bitnet_model_pkg.sv", "rtl/lm_head_round.sv", "rtl/lm_head_stream_dot.sv",
    "rtl/lm_head_engine.sv", "tests/lm_head_stream_engine_tb.sv")]
PASS = "PASS: continuous 3-row stream and blocked-output row boundary"


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="lm-head-stream-") as directory:
        for name, arguments in (
            ("xvlog", ["-sv", *map(str, SOURCES)]),
            ("xelab", ["work.lm_head_stream_engine_tb", "-timescale", "1ns/1ps",
                        "-mt", "off", "-s", "stream_head_tb_sim"]),
            ("xsim", ["stream_head_tb_sim", "-R"]),
        ):
            result = subprocess.run([str(VIVADO_BIN / name), *arguments], cwd=directory,
                                    text=True, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, check=False)
            if result.returncode or "Fatal:" in result.stdout or "ERROR:" in result.stdout:
                print(result.stdout)
                raise SystemExit(f"{name} failed")
            if name == "xsim" and PASS not in result.stdout:
                print(result.stdout)
                raise SystemExit("stream test did not finish")
    print(PASS)


if __name__ == "__main__":
    main()
