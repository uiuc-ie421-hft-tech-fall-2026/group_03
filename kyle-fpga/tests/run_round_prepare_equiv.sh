#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
xilinx_bin="${XILINX_VIVADO_BIN:-/tools/Xilinx/2025.2/Vivado/bin}"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

git -C "$repo_dir" show 7e86cd0:rtl/bitnet_fp32_pkg.sv \
    | sed 's/^package bitnet_fp32_pkg;/package bitnet_fp32_baseline_pkg;/' \
    > "$work_dir/bitnet_fp32_baseline_pkg.sv"

cd "$work_dir"
"$xilinx_bin/xvlog" -sv bitnet_fp32_baseline_pkg.sv \
    "$repo_dir/rtl/bitnet_fp32_pkg.sv" \
    "$repo_dir/tests/round_prepare_equiv_tb.sv"
"$xilinx_bin/xelab" round_prepare_equiv_tb -s round_prepare_equiv
"$xilinx_bin/xsim" round_prepare_equiv -runall
