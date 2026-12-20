# DSP ternary products

The preceding four-port selective-adder candidate closes isolated timing but
fails full-chip placement at 119,824 logic LUTs, 2,704 over the device limit.
This variant keeps every elastic binary reduction stage and expresses ternary
sign/zero selection as an exact signed activation times a two-bit -1/0/+1
factor. The product register requests DSP mapping. Invalid codes still produce
zero and poison the packet; product width retains the negated minimum integer.
The aim is to trade spare DSP multipliers for LUT negation/multiplexing logic.

Dot tests pass 39 packets / 3,857 beats and 16 reset ages. Four-port shared
quantizer DMA passes 190 commands with independent reference sums, bounds,
padding, canaries, faults and reset. Source-bound receipts are archived.

Isolated synthesis is running to establish the actual mapping/resources.
Full-layer validation, isolated routing, full-chip fit/timing and board speed
remain unproven. No board firmware changed.

Source-verified isolated synthesis: 22,736 LUTs, 13,604 fabric registers,
100 BRAM tiles and 784 DSPs. Saves 8,199 LUTs versus the selective-adder
projection but adds 536 DSPs. A direct substitution into its measured
777-DSP core predicts 1,313 DSPs, above 1,248; this estimate is not a full
core synthesis result. Next test maps the smaller upper reduction levels
to LUTs while retaining DSP products and first-level additions.
