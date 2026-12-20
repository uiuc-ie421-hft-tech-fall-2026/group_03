"""Verify exact LM-head accumulator rounding at every BF16 boundary class."""
import json
import random
import re
import subprocess

from tools.fetch_model import sha256
from tools.lm_head_audit import round_bf16
from tools.model_spec import ROOT


def main():
    out=ROOT/'build/lm_head_round_sim'
    out.mkdir(parents=True,exist_ok=True)
    (out/'results.json').unlink(missing_ok=True)
    values=[0,1,-1,(1<<314)-1,-(1<<314)]
    for v in [(1<<36)-1,1<<36,(1<<36)+1]:
        values.extend([v,-v])
    # Exercise both sides of every 16-bit leading-group boundary, including
    # the partially padded top group and signed 315-bit endpoint.
    for boundary in range(16,315,16):
        for bit in (boundary-1,boundary,boundary+1):
            for delta in (-1,0,1):
                value=(1<<bit)+delta
                if 0<=value<(1<<314): values.extend((value,-value))
        if boundary>=48:
            shift=boundary-7
            halfway=(1<<boundary)+(1<<(shift-1))
            for delta in (-1,0,1):
                values.extend((halfway+delta,-(halfway+delta)))
    # Guard-group boundaries are eight positions below the leading bit.
    # Exercise exact tie, its neighbors, and an odd retained significand at
    # t=16*k-1, 16*k, 16*k+1 (guard position t=shift-1).
    for group in range(3,20):
        for guard in (16*group-1,16*group,16*group+1):
            leading=guard+8
            base=1<<leading
            half=1<<guard
            for value in (base+half-1,base+half,base+half+1,
                          base+(1<<(guard+1))+half):
                values.extend((value,-value))
    for value in ((1<<35)-1,1<<35,(1<<35)+1,(1<<37)-1,
                  1<<37,(1<<37)+1,(1<<314)-2):
        values.extend((value,-value))
    # Probe around rounding midpoints throughout the representable BF16 range.
    for exponent in range(-133,128):
        for significand in [1,127,128,129,254,255]:
            center=significand << (exponent+170)
            half=1 << (exponent+169)
            for offset in [-1,0,1]:
                v=center+half+offset
                if v<(1<<314): values.extend([v,-v])
    rng=random.Random(315)
    for _ in range(5000):
        magnitude=rng.getrandbits(rng.randrange(1,315))
        values.append(-magnitude if rng.randrange(2) else magnitude)
    with (out/'vectors.txt').open('w') as f:
        f.write(f'{len(values)}\n')
        for v in values:
            f.write(f'{v & ((1<<315)-1):079x} {round_bf16(v,-170):04x}\n')
    sources=['rtl/lm_head_round.sv','tests/lm_head_round_tb.sv','tools/sim_lm_head_round.py',
             'tools/lm_head_audit.py']
    hashes={p:sha256(ROOT/p) for p in sources}
    passed=False
    for command in [['xvlog','--sv',*[str(ROOT/p) for p in sources[:2]]],
                    ['xelab','lm_head_round_tb','-s','head_round_sim'],
                    ['xsim','head_round_sim','-runall']]:
        r=subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/'+command[0],*command[1:]],cwd=out,
                         stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        print(r.stdout,end='',flush=True)
        if r.returncode or 'Fatal:' in r.stdout or 'FATAL' in r.stdout:
            raise SystemExit('Rounding simulation failed')
        if command[0]=='xsim':
            match=re.search(r'PASS: (\d+) exact LM-head rounding cases',r.stdout)
            passed=bool(match and int(match[1])==len(values))
    if not passed or any(sha256(ROOT/p)!=h for p,h in hashes.items()):
        raise SystemExit('Incomplete simulation or source drift')
    record=dict(passed=True,cases=len(values),sources=hashes,vectors_sha256=sha256(out/'vectors.txt'),
                scope='Standalone 315-bit signed exact-sum to BF16 rounding; boundary/random values, '
                      'input/output stalls, held output and active reset. No products, accumulation, DMA or deployment.')
    (out/'results.json').write_text(json.dumps(record,indent=2)+'\n')


if __name__=='__main__':
    main()
