#!/usr/bin/env bash
set -euo pipefail
root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
binary="$(mktemp)"
trap 'rm -f "$binary"' EXIT
iverilog_bin="${IVERILOG_BIN:-iverilog}"
vvp_bin="${VVP_BIN:-vvp}"
base_args=()
if [[ -n "${IVERILOG_BASE:-}" ]]; then base_args=(-B "$IVERILOG_BASE"); fi
"$iverilog_bin" "${base_args[@]}" -g2012 -s axi_bandwidth_monitor_tb -o "$binary" \
    "$root_dir/rtl/axi_bandwidth_monitor.sv" "$root_dir/tests/axi_bandwidth_monitor_tb.sv"
"$vvp_bin" "$binary"
