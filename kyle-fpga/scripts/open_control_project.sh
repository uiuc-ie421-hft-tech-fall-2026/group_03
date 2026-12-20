#!/bin/sh
# Default: verify and open this checkout's completed firmware project.
# --working/--recreate operate on the separate development project.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
vivado="${VIVADO_BIN:-/tools/Xilinx/2025.2/Vivado/bin}/vivado"
mode=${1:---deployed}
case "$mode" in
    --deployed|--verify-only)
        frozen="${BITNET_DEPLOYED_BUILD:-$root}"
        project="$frozen/build/control/project/bitnet_control.xpr"
        [ -f "$project" ] || {
            echo 'Completed deployed project is absent; see docs/vivado-handoff.md for rebuilding.' >&2
            exit 1
        }
        (cd "$frozen" && PYTHONPATH="$frozen" "$root/.venv/bin/python" - "$frozen" <<'PYCODE'
import sys, json, hashlib
from pathlib import Path
from tools.control_build import verify
frozen = Path(sys.argv[1])
receipt = verify(frozen)
package = frozen/'build/firmware/bitnet-control'
manifest = json.loads((package/'manifest.json').read_text())
if manifest['sources'] != receipt['sources'] or manifest['build_artifacts'] != receipt['artifacts']:
    raise SystemExit('Firmware package does not match completed build')
for name, entry in manifest['files'].items():
    path = package/name
    if path.stat().st_size != entry['bytes'] or hashlib.sha256(path.read_bytes()).hexdigest() != entry['sha256']:
        raise SystemExit(f'Firmware checksum mismatch: {name}')
print('Verified completed build and matching firmware:', frozen)
PYCODE
        )
        [ "$mode" != --verify-only ] || exit 0
        ;;
    --working|--recreate)
        project="$root/build/control/project/bitnet_control.xpr"
        if [ "$mode" = --recreate ] || [ ! -f "$project" ]; then
            mkdir -p "$root/build/logs"
            "$vivado" -mode batch -nojournal -notrace \
                -log "$root/build/logs/create-control-project.log" \
                -source "$root/scripts/create_control_project.tcl"
        fi
        ;;
    --help|-h)
        echo 'Usage: scripts/open_control_project.sh [--deployed|--verify-only|--working|--recreate]'
        echo 'Default: verified completed deployed project. --recreate regenerates only the development project.'
        exit 0
        ;;
    *) echo "Unknown option: $mode" >&2; exit 2 ;;
esac
exec "$vivado" -mode gui "$project"
