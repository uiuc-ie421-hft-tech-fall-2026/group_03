# Four-lane weighted-V experiment

The `weighted-v-four-lanes` branch builds on interleaved QK. It processes four
independent output dimensions per issue cycle, using four accumulator/total
banks. Within each dimension, it preserves reversed adjacent-token pairs,
512-token block totals, FP32 product/add rounding and final BF16 rounding.
The odd-token replay, stream framing, causal probabilities and output ordering
are unchanged. This candidate is not deployed.

All 204 weighted-V fixtures pass: 104,430 input tokens and 26,112 outputs,
including independent CPU decode expectations, block boundaries, captured
regressions and a non-finite value in each bank. The test resets at every delay
from 0 through 255 cycles after the final V beat, covering pipeline drain,
block merge, packing and a blocked output. The separate 20-head captured CPU
regression also passes. All 380 complete heads pass, comparing 22,658
probabilities and 48,640 output elements. All 412 DMA and 20 public-layer commands pass, including exact outputs,
canaries, ownership/IRQs, faults, aliases and reset. [Source-bound evidence](results/weighted-v-four-lanes-2026-09-12/).

Standalone synthesis estimates 7465 LUTs, 967 registers, four BRAM tiles and
eight DSPs, with +0.863 ns setup slack at 100 MHz. All eight requested bank
memories infer BRAM. This does not establish full-design fit or routed timing.

For the 4096-token, final-position fixture, the head simulation falls from
1,530,239 cycles for interleaved QK alone to 1,137,868 cycles (25.6% less time).
The original SLEEF baseline was 2,060,719 cycles, so the combined reduction is
44.8%. The one-token fixture falls from 1194 to 616 cycles. All comparisons use
identical data fixtures with randomized stream stalls; these are not physical
chatbot speedups. Profiles explicitly record four dimensions per weighted-V
issue, and assert the complete dimension count rather than comparing unlike
scalar and vector issue counts.

All pre-build numerical checks pass. The QK-only build from `8fb2d3b`
finished with -0.162 ns setup slack and +0.010 ns hold slack at 100 MHz;
it failed the timing gate and is not deployable. Its frozen checkout and
[source-bound failure evidence](results/qk-interleaved-2026-09-12/build-failure.json)
are preserved. The combined build enables Vivado 2025.2 post-route physical
optimization (`AggressiveExplore`), retaining the same 100 MHz setup/hold gate.

The physical board retains validated SLEEF firmware. Its 1024-token baseline
completed at 0.272716 continuation tokens/s and 1950.695 s to first token;
full model readback passes. All nine CPU/exact-head choices match through
position 1031; audit session 91228 exited successfully.
[Acceptance](results/sleef-physical-2026-09-12/context-1024-acceptance.json).

All 408 existing `build/qk_validation` input files were reverified byte-for-byte
on the host and board for this candidate. The original preparation receipt
still identifies the QK-only target; a separate
[reuse receipt](results/weighted-v-four-lanes-2026-09-12/physical-fixture-reuse.json)
binds the unchanged inputs to `bcc052a` without rewriting that historical record.
Use the [physical runbook](sleef-physical-validation.md) with this input root;
keep `baseline-*` results and store candidate outputs separately. Require full
routed timing, verified packaging, physical numerical acceptance and measured
full-model performance before promoting this candidate.

The combined full build is active from frozen `bcc052a` in
`.cache/weighted-v-four-worktree` (session 84033). Its 62 input files are
hash-bound in [the launch receipt](results/weighted-v-four-lanes-2026-09-12/build-start.json).
Poll this build rather than restarting it after an observation timeout.

The accelerator out-of-context synthesis checkpoint uses 85,797 LUTs,
48,727 registers, 54.5 BRAM tiles and 37 DSPs. This excludes the rest of the
block design and is not final routed fit/timing acceptance.
[Report and scope](results/weighted-v-four-lanes-2026-09-12/accelerator-synthesis.json).

The full `bcc052a` build completed successfully: 100 MHz setup +0.001 ns,
hold +0.007 ns, 91,665 LUTs, 55,117 registers, 54.5 BRAM tiles and 37 DSPs.
The package in `.cache/weighted-v-four-worktree/build/firmware/bitnet-control`
verifies against its frozen source and artifacts. Session 84033 has exited.
[Completed build and package evidence](results/weighted-v-four-lanes-2026-09-12/build-completed.json).
Physical deployment and acceptance are next.

The package is deployed on boot `060ac51f-b4a9-4268-afc5-7ca966ff99e8`.
Control smoke, full model readback before/after, all 374 physical attention
fixtures and 14 rejected descriptors pass. The matched 4096-token final-position
head drops from 2,033,061 to 1,108,961 cycles (45.45% less time).
[Physical acceptance and matched comparison](results/weighted-v-four-lanes-2026-09-12/physical-attention-acceptance.json).
All 30 isolated-layer sequences are running as session 18196; full-model
correctness and chatbot speed remain to be validated on this firmware.

All 30 physical layers now match all 134 CPU-trace positions each: 4020
commands and 10,291,200 exact BF16 outputs.
[Hash-bound comparison](results/weighted-v-four-lanes-2026-09-12/all-layer-comparison.json)
binds each raw board result, input and capture. Captures remain in
`build/qk_validation/layers`; raw board JSON is archived alongside the report.
Autonomous/FIFO validation and subsequent model readback are active as session
36196. Context profiling and independent full-model audits remain pending.

Autonomous acceptance passes all five scenarios (23 output IDs, 7680 exact
hidden values and model verification before/after). Holding the full 16-slot
FIFO for two seconds preserves its state and the same 32 output IDs as immediate
streaming; subsequent full model readback passes. Raw generation/capture/FIFO
receipts are archived in the candidate result directory. Fresh 8/32/128-token
profiles with two repeats are active as session 70315, followed by model readback;
independent CPU audits must validate their histories before accepting throughput.

All 27 choices from fresh 8/32/128-token histories pass the independent CPU
and exact-head audit through position 135. Both physical repeats match, and
model readback passes. Continuation rates are 1.599/1.506/1.221 tokens/s;
[matched before/after report](results/weighted-v-four-lanes-2026-09-12/context-comparison.json)
binds identical prompts/output histories and both raw profiles. Candidate
512-token profiling remains active as session 66701; 1024-token candidate
profiling and wider product gates remain open.

The first 512-token candidate history passes all nine independent CPU/exact-head
choices through position 519. It measures 406.656 s TTFT and 0.694112 decode
tokens/s. [First-history evidence](results/weighted-v-four-lanes-2026-09-12/context-512-first/reference/results.json)
is bound to a completed case extracted from an explicitly incomplete two-repeat
profile. The second physical repeat and final readback remain active as session
66701; full repeat acceptance is not yet claimed.

The complete 512-token two-repeat profile is now accepted: both histories
exactly match the independently audited first history, and full model readback
passes. Mean decode is 0.694114 tokens/s versus 0.466471 (48.80% faster), with
406.656 s TTFT versus 585.624 s.
[Hash-bound acceptance](results/weighted-v-four-lanes-2026-09-12/context-512-acceptance.json).
The matched single-repeat 1024-token candidate run is active as session 82594,
followed by model readback and a separate independent CPU audit.

## Final handoff, 2026-09-12

The 1024-token candidate history passes all nine independent CPU/exact-head
choices through position 1031, followed by full model readback. One physical
run measured 0.440689 decode tokens/s and 1237.205 s first-token latency.
[Acceptance](results/weighted-v-four-lanes-2026-09-12/context-1024-acceptance.json).
The fresh packaged launcher also passes FPGA initialization through text chat
with statistics; see [release handoff](release.md). Current optimization work
is stopped at the user's requested deadline; broader release gates remain open.
