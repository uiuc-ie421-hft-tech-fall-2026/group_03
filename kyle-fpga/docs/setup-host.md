# Rebuild the KV260 control firmware on a host

This reproduces the repository-generated Vivado project, routed bitstream and
`xmutil` firmware package from a clean checkout. It requires a Linux host with
AMD Vivado **2025.2**, including Zynq UltraScale+ MPSoC device support. The
project targets the KV260 K26 part
`xck26-sfvc784-2LV-c`. The part and PS configuration are set by the checked-in
Tcl; no separate Vivado board preset is selected. The KV260 clock and memory
contract is in `boards/kv260/`.

Vivado placement and routing needs substantial memory and local scratch space.
The checked-in synthesis settings limit OOC synthesis parallelism, but do not
cap all Vivado implementation memory.

## Prepare a clean checkout

Install Python 3.11 or newer with `venv` and `pip`, Git, and the host libraries
required by your Vivado Linux installation. Set `VIVADO_BIN` to the directory containing
`vivado`, `bootgen`, and `dtc` (the default below is the installed 2025.2
location). For example:

```bash
git clone https://github.com/kyleStadler1/fpga_transformer.git fpga_transformer
cd fpga_transformer
export VIVADO_BIN=/tools/Xilinx/2025.2/Vivado/bin
test -x "$VIVADO_BIN/vivado"
test -x "$VIVADO_BIN/bootgen"
test -x "$VIVADO_BIN/dtc"

python3 -m venv .venv
.venv/bin/python -m pip install --upgrade pip
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python -m tools.gen_board_spec --check
.venv/bin/python -m tools.gen_quant_tables --check
```

If `python3 -m venv .venv` fails because this host Python lacks `ensurepip`,
use these commands in place of the venv and pip commands above. The first
command downloads the repository's SHA-256-pinned pip zipapp using only the
Python standard library; the zipapp then installs the project requirement into
the pip-free virtual environment:

```bash
python3 -c 'from pathlib import Path; from tools.prepare_release_assets import _download_pip; _download_pip(Path(".cache/pip.pyz"))'
python3 -m venv --without-pip .venv
.venv/bin/python .cache/pip.pyz install -r requirements.txt
```

After either setup path, run the two generated-file checks shown above.

`requirements.txt` pins NumPy, used to check the generated quantization ROMs.
Both `--check` commands are validation-only. A clean clone contains the
generated board headers/Tcl and quantization `.mem` files; if a check fails,
inspect the source and generated-file changes instead of building from stale
or hand-edited outputs. The model layout and quantization metadata are source
inputs. Model weights and tokenizer files are not needed to synthesize or
package the control bitstream; they are loaded on the KV260 at runtime.

## Build and package

Run from the checkout root. Full synthesis and implementation are resource
intensive and can take hours. The default flow requires nonnegative setup,
hold, and pulse-width slack:

```bash
"$VIVADO_BIN/vivado" -mode batch -source scripts/build_control.tcl \
  -log build-control.log -journal build-control.jou
.venv/bin/python -m tools.control_build verify
.venv/bin/python -m tools.package_control --vivado-bin "$VIVADO_BIN"
```

The project is generated at `build/control/project/bitnet_control.xpr`. Final
reports and the control bitstream/XSA are written under `build/control/`; the
firmware package is `build/firmware/bitnet-control/`. `control_build verify`
checks that the final artifacts still match the RTL, board files, model
metadata and build receipt before packaging. Packaging runs Vivado's `bootgen`
and `dtc` from `VIVADO_BIN` and records hashes, clock settings and timing in
`manifest.json`.

## If the normal timing gate rejects the route

At 200 MHz, the previously board-validated RC4 candidate had WNS **-0.208 ns**,
WHS **+0.010 ns**, and pulse-width slack **+1.000 ns**. That result is a
board-validated setup exception, not timing closure. A rebuild can route
differently and is not guaranteed to reproduce those margins.

If the full implementation completes but `build_control.tcl` rejects only its
negative setup slack, inspect `build/control/timing.rpt` and the run log. To
export and package a candidate with at most 0.25 ns negative setup slack, use
the explicit allowance in both steps:

```bash
"$VIVADO_BIN/vivado" -mode batch \
  -source scripts/export_control_candidate.tcl \
  -log export-control-candidate.log -journal export-control-candidate.jou \
  -tclargs 0.25
.venv/bin/python -m tools.control_build verify
.venv/bin/python -m tools.package_control --vivado-bin "$VIVADO_BIN" \
  --allow-negative-setup-ns 0.25
```

The export script still requires nonnegative hold slack and checks the
configured generated clock. Packaging rechecks all reported timing limits and
marks an exception as `setup_exception` with board validation required. This
path preserves the negative setup result in the report and manifest; it must
not be described as a timing-closed build. The command fails if the new route
exceeds the allowance or violates another timing check.

The commands above use only checkout-relative build paths. Keep the checkout
in place while using its generated Vivado project because the XPR references
RTL and constraint files in that checkout.
