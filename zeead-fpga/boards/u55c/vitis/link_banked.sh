#!/usr/bin/env bash
set -euo pipefail

scripts=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(cd -- "$scripts/../../.." && pwd)
mode=${1:-image}
case "$mode" in
    xo|image) [[ $# -le 1 ]] || exit 2 ;;
    link) [[ $# == 2 ]] || exit 2; xo=$(realpath -e "$2") ;;
    *) echo "Usage: $0 [xo|image|link /path/to/bitnet_u55c.xo]" >&2; exit 2 ;;
esac
if [[ $mode != xo ]]; then
    platform=$(realpath -e "${PLATFORM:?Set PLATFORM to the U55C development .xpfm}")
fi

cd "$root"
python3 -m tools.gen_u55c_kernel --check
python3 -m tools.gen_board_spec --board u55c --check
build="$root/build/u55c-vitis"
mkdir -p "$build/ip-cache"
work=$(mktemp -d "$build/run.XXXXXX")
cd "$work"
echo "Build directory: $work"

if [[ $mode != link ]]; then
    mkdir package repair
    (
        cd package
        vivado -mode batch -nojournal -source "$scripts/package_kernel.tcl"
    )
    (
        cd repair
        unzip -q ../package/bitnet_u55c.xo
        cp "$scripts/kernel.xml" kernel.xml
        vivado -mode batch -nojournal -source "$scripts/u55c_repair_xo.tcl"
    )
    xo="$work/repair/bitnet_u55c.xo"
    echo "Packaged kernel: $xo"
fi
if [[ $mode == xo ]]; then exit 0; fi

platforminfo -p "$platform" > platforminfo.log
unzip -q "$(dirname "$platform")/hw/hw.xsa" 'iprepo/ipdefs/other_ipdefs/*'
# AlternateCLBRouting: 559af42 stalled at 1-2 overlaps inside dense CLB logic. Set
# U55C_PLACE_DIRECTIVE (e.g. AltSpreadLogic_high) only if placement itself congests.
v++ -l -t hw --platform "$platform" --config "$scripts/connectivity.cfg" \
    --vivado.synth.jobs "${U55C_SYNTH_JOBS:-2}" --vivado.impl.jobs 1 \
    --remote_ip_cache "$build/ip-cache" \
    --vivado.prop "run.impl_1.STEPS.OPT_DESIGN.TCL.PRE=$scripts/u55c_kernel_clock.tcl" \
    --vivado.prop run.impl_1.STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE=${U55C_ROUTE_DIRECTIVE:-AlternateCLBRouting} \
    ${U55C_PLACE_DIRECTIVE:+--vivado.prop run.impl_1.STEPS.PLACE_DESIGN.ARGS.DIRECTIVE=$U55C_PLACE_DIRECTIVE} \
    --vivado.prop run.impl_1.STEPS.POST_ROUTE_PHYS_OPT_DESIGN.IS_ENABLED=true \
    --vivado.prop run.impl_1.STEPS.POST_ROUTE_PHYS_OPT_DESIGN.ARGS.DIRECTIVE=AggressiveExplore \
    --user_ip_repo_paths "$work/iprepo/ipdefs/other_ipdefs" \
    -o bitnet_u55c.xclbin "$xo" 2>&1 | tee link.log
xclbinutil --info --input bitnet_u55c.xclbin > xclbin-info.log
python3 "$root/tools/check_u55c_timing.py" \
    _x/reports/link/imp/impl_1_hw_bb_locked_timing_summary_routed.rpt \
    xclbin-info.log "$scripts/connectivity.cfg" --link-log link.log
python3 "$root/tools/check_u55c_banked_image.py" bitnet_u55c.xclbin | tee banked-metadata.json
sha256sum bitnet_u55c.xclbin | tee bitnet_u55c.xclbin.sha256
