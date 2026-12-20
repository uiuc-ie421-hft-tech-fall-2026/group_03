#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out_dir="${1:-$repo_dir/build/round-prepare-probe}"
mkdir -p "$out_dir"
git -C "$repo_dir" show 7e86cd0:rtl/bitnet_fp32_pkg.sv \
    > "$out_dir/bitnet_fp32_baseline_pkg.sv"

vivado_bin="${VIVADO_BIN:-/tools/Xilinx/2025.2/Vivado/bin/vivado}"
for top in round_prepare_probe round_prepare_full_probe; do
    for variant in baseline candidate; do
        run_dir="$out_dir/$top/$variant"
        mkdir -p "$run_dir"
        if [[ "$variant" == baseline ]]; then
            package_file="$out_dir/bitnet_fp32_baseline_pkg.sv"
        else
            package_file="$repo_dir/rtl/bitnet_fp32_pkg.sv"
        fi
        "$vivado_bin" -mode batch -nojournal -notrace \
            -source "$repo_dir/scripts/round_prepare_probe.tcl" \
            -tclargs "$top" "$package_file" "$run_dir" \
            > "$run_dir/vivado.log" 2>&1
    done
done
