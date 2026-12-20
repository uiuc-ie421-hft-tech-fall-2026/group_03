# SLEEF exponential integrated in RTL

The branch now implements the full pinned SLEEF FP32/FMA exponential sequence
in `rtl/fp32_exp_negative.sv`, using the independently tested fused operator.
The QK pair-order and reciprocal normalization corrections are also present.
The superseded Q48 package and generator have been removed, and project and
simulation source lists include the new FMA dependency.

## Acceptance before the full build

All results below bind the current source hashes and are archived under
[`results/sleef-rtl-2026-09-12`](results/sleef-rtl-2026-09-12/):

- 77,859 exponential RTL comparisons against pinned native SLEEF outputs and
  error cases; 169,359 broader exponential cases also pass. Reset is exercised
  throughout the entire fused-operation sequence, including the nested engine.
- 140 directed softmax rows / 11,740 probabilities, including all five remaining
  CPU failures; 222 broad rows / 107,241 probabilities.
- 18 combined QK/softmax commands / 8397 probabilities.
- 373 complete attention heads / 21,106 probabilities / 47,744 outputs,
  including 100 additional heads from the remaining CPU failures.
- 405 attention DMA commands with exact DDR output, canaries, faults, aliases
  and reset.
- 20 public-control layer commands with real weights/scales, complete intermediate
  comparisons, cache/alias semantics, AXI-Lite ownership/IRQs and AXI faults.
- All 4020 host attention-trace comparisons pass with the default current-RTL
  model: zero differing logits, probabilities or attention outputs. This is a
  host trace audit, not a physical full-model result.
- All 50 host tests pass.

The enlarged attention fixture set required more testbench vector storage and
a watchdog proportional to fixture volume. Numerical comparisons were retained.

Standalone softmax synthesis estimates 5381 LUTs, 1262 registers, six BRAM tiles
and four DSPs, with +0.389 ns setup slack at 100 MHz. Compared with the reciprocal
normalization checkpoint, this adds 1345 LUTs and removes 19 DSPs. It retains
BRAM inference. The sequence has a different latency from the Q48 approximation;
measure full inference again after deployment before making performance claims.
Standalone timing does not establish full-design routed timing.

## Build and physical acceptance

The completed `c07146e` package remains a preserved checkpoint; it predates this
exponential and QK correction. The installed SLEEF package includes all of
these corrections and the earlier weighted-V fix.

The full build from frozen commit `01b8d88` completed successfully on
2026-09-12 at 09:15:09 host local time. Session 65087 exited with status 0;
no build remains active. The completed project is
`.cache/sleef-worktree/build/control/project/bitnet_control.xpr`.

Final 100 MHz routed timing passes: WNS +0.014 ns, WHS +0.009 ns. Utilization
is 85,310 LUTs, 52,682 registers, 51.5 BRAM tiles and 31 DSPs. Source/artifact
verification and packaging pass. The package is
`.cache/sleef-worktree/build/firmware/bitnet-control`, with manifest SHA256
`f1cb1b626fa34eb555af6e07ecef8130844a5d6fea97b1c4918c2686aea1e70f`.
The intermediate routing violations were closed by physical optimization;
only the final reports establish timing acceptance.

[Verification receipt](results/sleef-rtl-2026-09-12/full-build/verification.json),
[timing](results/sleef-rtl-2026-09-12/full-build/timing.rpt),
[utilization](results/sleef-rtl-2026-09-12/full-build/utilization.rpt) and
[raw Vivado log](results/sleef-rtl-2026-09-12/full-build/vivado.log) are archived.
Preserve this frozen checkout and the prior rollback packages. The new package
is now deployed with passing control smoke and a matching installed manifest;
model reload/readback and all 367 physical attention fixtures pass, together
with 14 rejected descriptors. All 30 isolated layers match all 134 positions
each (10,291,200 exact BF16 outputs). All 27 choices from fresh 8/32/128-token
histories pass the independent CPU/exact-head audit through position 135.
Longer-context coverage and broader acceptance remain open.
[Physical receipts](results/sleef-physical-2026-09-12/) include the hash-bound
[all-layer comparison](results/sleef-physical-2026-09-12/all-layer-comparison.json).

Kria has recovered on boot `060ac51f-b4a9-4268-afc5-7ca966ff99e8`. Follow
[board recovery](board-recovery.md): restore the safe diagnostic source, activate
verified firmware, reload the volatile model and verify all DDR data. Repeat
physical attention, isolated layers, autonomous/FIFO tests, context profiling
and independent CPU comparisons through and beyond position 133. The remaining
performance, capacity/fault and reproducibility gates remain in
[current finish plan](../PERF_GOALPLANsep25.md).

Reproduction commands and current algorithm details are in [softmax.md](softmax.md).

[Prepared physical validation bundle and runbook](sleef-physical-validation.md).
