# Exact grouped LM-head rounding candidate

Base: `96544b4`, isolated branch `performance-rc6-round-groups`. Only the
315-bit signed accumulator-to-BF16 rounder and its directed oracle vectors
change. The six elastic stages, `in_ready`/`out_ready` behavior, output format,
and exact round-to-nearest-even result remain the same.

Stage 1 now registers a local 4-bit leading index for each of the 20 real
16-bit magnitude groups in parallel with the 5-bit winning group. Stage 2
selects the registered nibble. Group 19 pads bits 319:315 with zeros, so the
valid signed minimum magnitude at bit 314 is covered.

For a valid value, `shift2` is 37..307. Let `t=shift2-1`, `g=t>>4`, and
`b=t&15`. Stage 3 registers the 16-bit guard group, `b`, and one occupied flag
for each whole group below `g`. Stage 4 computes guard as group bit `b` and
sticky as the OR of all lower-group flags and group bits strictly below `b`.
This is exactly the old 315-bit shifted guard/sticky reduction. The 8-bit
fraction extraction is unchanged.

Bounded XSim checks passed:

- 15,273 independent 315-bit-to-BF16 oracle cases, including ±2^314 range
  endpoints, subnormal and signed-zero behavior, ties and ±1 neighbors,
  leading-group boundaries, every valid 16-bit guard-group boundary, stalls,
  and active reset. See `round-simulation.json`.
- 20 head-engine commands covering 60 logit rows, exact argmax and faults.
  See `engine-simulation.json`.
- 37 head-DMA commands covering exact logits/argmax, canaries, faults, and
  reset. See `dma-simulation.json`.

The same Vivado 2025.2 OOC script synthesized the original `96544b4` source
and this candidate for xck26-sfvc784-2LV-c at 4.000 ns with two threads:

| Standalone rounder | Original | Candidate | Change |
| --- | ---: | ---: | ---: |
| CLB LUTs | 2,461 | 1,283 | −1,178 (−47.9%) |
| CLB registers | 1,082 | 1,162 | +80 (+7.4%) |
| CARRY8 | 54 | 54 | 0 |
| Worst setup slack | +0.894 ns | +1.600 ns | +0.706 ns |
| Worst path data delay | 3.103 ns | 2.235 ns | −0.868 ns |

The original worst path was `magnitude_reg[277]` to
`selected_group1_reg[10]`; the candidate worst path is `fraction4_reg[2]` to
`out_value_reg[0]`. Original RTL SHA-256:
`a9019b6cd3a4d73dc44cd423a3082442b4f29d6ec27db348b2feaa9b1884f6c6`.
Candidate RTL SHA-256:
`5e93c4beb9366478cfcb331cdb9b596a0fdf4cbd896a01e935d49eb0747dad9b`.

These are **unplaced OOC estimates**. Inputs and outputs have no timing delay
constraint, and clock-source skew is unavailable outside the full design.
They show a smaller, faster isolated rounder; they do not establish routed
250 MHz closure or satisfy the project's bounded negative-setup allowance
(0.20 ns at 250 MHz). No full-system build or board run was performed for this
candidate.
