"""Check autonomous generation scheduling against latency-stalled child models."""
import argparse
import json
import re
import subprocess
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--quick', action='store_true', help='Use a 32-token context and check pending append reset')
    parser.add_argument('--latch-decoder-fault', action='store_true',
                        help='LATCH_DECODER_FAULT=1 (the U55C build): decoder errors stay un-acked until the next command')
    args = parser.parse_args()
    out = ROOT / (('build/generation_sim_quick' if args.quick else 'build/generation_sim') +
                  ('_latch' if args.latch_decoder_fault else ''))
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    names = ['rtl/generation_controller.sv', 'tests/generation_controller_tb.sv', 'tools/sim_generation.py']
    sources = {n: sha256(ROOT / n) for n in names}
    passed = None
    for command in [['xvlog', '--sv', *[str(ROOT / n) for n in names[:2]]],
                    ['xelab', 'generation_controller_tb', *(['-generic_top', 'CONTEXT=32'] if args.quick else []),
                     *(['-generic_top', 'LATCH_DECODER_FAULT=1'] if args.latch_decoder_fault else []), '-s', 'generation_sim'],
                    ['xsim', 'generation_sim', '-runall', *(['-testplusarg', 'CHECK_APPEND_PIPELINE'] if args.quick else [])]]:
        result = subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/' + command[0], *command[1:]],
                                cwd=out, capture_output=True, text=True)
        text = result.stdout + result.stderr
        print(text, end='', flush=True)
        if result.returncode or 'Fatal:' in text or 'FATAL' in text:
            raise SystemExit('Generation simulation failed')
        if command[0] == 'xsim':
            passed = re.search(r'PASS: (\d+) generation commands', text)
    if not passed or sources != {n: sha256(ROOT / n) for n in names}:
        raise SystemExit('Incomplete simulation or source drift')
    (out / 'results.json').write_text(json.dumps(dict(passed=True, commands=int(passed[1]), quick=args.quick,
        **({'latch_decoder_fault': True} if args.latch_decoder_fault else {}),
        context=32 if args.quick else 4096, sources=sources,
        scope=('Standalone 32-token generation scheduler with mocked children, including consecutive appends, immediate start, pending-write cancellation on reset, clear/fault/reuse and generated push; no DMA, physical, or board verification'
               if args.quick else 'Standalone generation scheduler with mocked children, including consecutive appends, immediate start, clear/fault/reuse and generated push; no DMA, physical, or board verification')), indent=2) + '\n')


if __name__ == '__main__':
    main()
