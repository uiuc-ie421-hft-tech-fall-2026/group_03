#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
xilinx_bin="${XILINX_VIVADO_BIN:-/tools/Xilinx/2025.2/Vivado/bin}"
work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

git -C "$repo_dir" show 850b3eb:rtl/bitnet_fp32_pkg.sv \
    | sed 's/^package bitnet_fp32_pkg;/package bitnet_fp32_baseline_pkg;/' \
    > "$work_dir/bitnet_fp32_baseline_pkg.sv"

cd "$work_dir"
"$xilinx_bin/xvlog" -sv bitnet_fp32_baseline_pkg.sv \
    "$repo_dir/rtl/bitnet_fp32_pkg.sv" \
    "$repo_dir/tests/order_add_equiv_tb.sv"
"$xilinx_bin/xelab" order_add_equiv_tb -s order_add_equiv
"$xilinx_bin/xsim" order_add_equiv -runall
