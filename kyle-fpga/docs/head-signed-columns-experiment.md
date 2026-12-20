# Signed-column exact LM-head accumulation

The narrow-sign variant saves only 472 LUTs per dot. This alternative keeps
shifted magnitudes unsigned and adds or subtracts each 32-bit column directly
into signed DSP accumulators. It eliminates the 315-bit product negation and
sign-expanded shift. Signed carry/borrow propagation during folding preserves
the exact 315-bit result. Accumulators grow from 42 bits per lane to 45 bits
for eight lanes, sufficient for 320 beats of 32-bit unsigned magnitudes per
lane. The final signed carry is 13 bits. No precision or operand-range change.

All 564 exact-dot cases pass, including 414 checkpoint-derived cases,
subnormals, extremes, cancellation, faults and stalls. Full-length latency
remains 341 cycles. Synthesis, DMA validation and routing remain pending;
no resource savings or board speedup is claimed yet.

All 58 parallel-head DMA commands pass, including five checkpoint-backed
commands, packed logits, argmax, stalls, fault draining and descriptor
boundaries. Source hashes match; synthesis is still running.

Source-verified isolated synthesis completes at 5,521 LUTs, 1,248 fabric
registers and 158 DSPs, saving 3,776 LUTs versus the matched original dot.
Three engines suggest roughly 11,328 LUT savings before integration.
Isolated routing is running. The combined candidate also sets projection
DMA read bursts to 64 beats, based on the accepted production-pattern probe;
four-port DMA and full-layer validation are running before full synthesis.

All 190 shared-quantizer four-port projection DMA commands pass with
64-beat reads: CPU-reference sums, padding, canaries, bounds, errors and
reset. Source hashes verified. The complete layer simulation is running.

Isolated signed-column routing passes at 100 MHz: setup +1.569 ns,
hold +0.055 ns. Synthesis-input hashes still match. Full combined synthesis
is running with four projection ports, shared quantization, 64-beat reads,
two-query attention and three signed-column head engines.

A subsequent four-head candidate may fit by moving the second projection
reduction level from DSPs to LUTs: the earlier hybrid comparison saved about
128 DSPs at a cost of 2,966 standalone LUTs. Adding a fourth 158-DSP head
would otherwise exceed the current 1,197-DSP core budget. The combined
estimate is 1,227 DSPs, but LUT fit, timing and performance require fresh
validation. Keep this as a follow-up experiment, not an accepted design.

Complete public-layer simulation passes with four projection ports, shared
quantization, 64-beat reads and two-query attention. All source hashes match
the archived receipt. Full-chip synthesis is still running.

Integrated control-core synthesis uses 99,133 LUTs, 55,351 fabric registers,
134 BRAM tiles and 1,197 DSPs. This saves 10,832 core LUTs versus hybrid3,
including the new 64-beat projection readers. Source inputs verified.
Interconnect and physical packing remain outside this result; full project
synthesis and placement/routing must still establish deployable fit.

Full project synthesis completes successfully with unchanged build-input
hashes. Placement/routing is now running as the full-chip fit and timing
gate. There is no accepted new firmware or board performance result yet.
