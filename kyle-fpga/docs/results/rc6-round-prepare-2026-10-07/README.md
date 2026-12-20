# RC6 round preparation comparison

The candidate changes only `fp32_finish_prepare_round` in `rtl/bitnet_fp32_pkg.sv`.
For all 6-bit leading indices, `offset = leading - 23` ranges from -23 to 40
and `threshold = 23 - leading` ranges from -40 to 23. Both fit signed 7 bits.
The 12-bit signed weight ranges from -2048 to 2047, so `weight + offset`
ranges from -2071 to 2087 and fits signed 13 bits. Thus
`weight + offset <= 0` is exactly `weight <= threshold`. The subnormal
comparison can proceed in parallel with the exponent sum.

XSim compiled the original package from commit `7e86cd0` under a separate
package name and compared every bit of the packed output against the candidate.
The test covered all 4096 weights, all 64 leading indices, and all eight
special/zero/sign combinations, plus 52 inputs with real classifier leading
bits: **2,097,204 comparisons passed**. Run with
`tests/run_round_prepare_equiv.sh`.

Vivado 2025.2 routed registered input/output wrappers for the finish function
and full `fp32_prepare_round` at 4.000 ns on `xck26-sfvc784-2LV-c`, with two
threads. The baseline package came from commit `7e86cd0`; its SHA-256 was
`25a27e26ac590b627cca44f56858094b1dc8c3961b755098480279373fd21f8f`.
The candidate package SHA-256 was
`f9131cabde699ce4ede41e34ff0180c005fe4f3477f1251c16d662ed871c7cf0`.
Run with `scripts/run_round_prepare_probe.sh`.

| Registered wrapper | Source | Setup slack | Worst data path | CLB LUTs | CLB registers |
| --- | --- | ---: | ---: | ---: | ---: |
| Finish only | Baseline | +1.906 ns | 2.092 ns | 40 | 218 |
| Finish only | Candidate | +2.541 ns | 1.454 ns | 39 | 218 |
| Full prepare | Baseline | +0.322 ns | 3.674 ns | 145 | 211 |
| Full prepare | Candidate | +0.410 ns | 3.586 ns | 108 | 211 |

The full baseline worst path ran from a registered significand bit through
leading detection to `prepared.shift[2]`; the candidate worst path ran from a
registered significand bit to `prepared.exponent[12]`. These are isolated
routed measurements; the shared function's effect on a combined design still
depends on placement and the surrounding logic. The four Vivado logs and the
full timing, path, and utilization reports are archived alongside this note.
