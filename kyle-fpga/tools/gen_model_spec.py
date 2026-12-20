#!/usr/bin/env python3
"""Generate common memory-layout and RTL constants from the pinned model contract."""
import argparse
import json

from tools.model_spec import ROOT, config, layout, sv_package, layer_sv_package, validate_header


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    cfg = config()
    validate_header(json.loads((ROOT / 'model/checkpoint_header.json').read_text()), cfg)
    memory = layout(cfg)
    outputs = {ROOT / 'model/layout.json': json.dumps(memory, indent=2) + '\n',
               ROOT / 'rtl/bitnet_model_pkg.sv': sv_package(cfg, memory),
               ROOT / 'rtl/bitnet_layer_pkg.sv': layer_sv_package(cfg, memory)}
    for path, data in outputs.items():
        if args.check:
            if not path.exists() or path.read_text() != data:
                raise SystemExit(f'Stale generated model specification: {path}')
        else:
            path.write_text(data)
    print('PASS: model specification is consistent')


if __name__ == '__main__':
    main()
