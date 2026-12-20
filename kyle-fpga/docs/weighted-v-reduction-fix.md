# Weighted-V reduction fix

Branch `weighted-v-reduction-fix` replaces serial weighted-V accumulation with
reversed adjacent pairs inside 512-token FP32 blocks, then adds block totals.
This fixes the captured layer-7/position-15 rounding mismatch in RTL simulation
and the previous synthetic context-4096 CPU differences. The complete arithmetic
and stream contract is in [weighted V](weighted-v.md).

The new `0x7fff` firmware is deployed, with passing 100 MHz routed timing.
Physical attention and isolated layers now match the captured CPU regression.
The new full-model context profile still returns token 720 at position 133 on
the same prefix for which the existing independent CPU audit selects 578.
The layer-7 regression is fixed, but the full-model correctness issue remains.
The fresh independent audit confirms that divergence. The next
[softmax correction](softmax-normalization.md) passes simulation and standalone
synthesis; do not merge either as a complete fix yet.

## Validation

- Directed CPU regression: all 20 captured heads pass; expectations are unchanged.
- Weighted-V: 200 commands, 104422 tokens, 25600 outputs; captured checkpoint,
  block boundaries, malformed markers, non-finite cases, stalls and resets pass.
- Complete attention: 233 cases; attention DMA: 265 commands including faults,
  aliases and canaries.
- Public layer: 20 commands, 126 stages, 434560 exact BF16 intermediates.
- Independent CPU tests: three test methods pass, including the captured failure
  and randomized pair/block boundaries through context 4096. The original
  cached-attention audit now passes at 128, 512 and 4096.
- Standalone synthesis: 2143 LUTs, 501 registers, two RAMB18s, two DSPs;
  +0.929 ns setup slack at 100 MHz.
- Full routed build: +0.010 ns setup and +0.011 ns hold at 100 MHz;
  83,577 LUTs, 52,426 registers, 51.5 BRAM tiles, 48 DSPs, no URAM.
- Deployed control smoke: 1024 MMIO round trips, measured 100.003 MHz, IRQ,
  and 39 arithmetic packets / 3857 beats pass.
- Resident model readback after deployment passes all 1,179,783,168 bytes and
  542 tensor hashes on the unchanged boot.
- Physical attention: all 227 fixtures pass, including 20 captured regression
  heads; 14 invalid descriptors are rejected.
- Physical isolated layers 0–8, positions 0–15: all 144 commands and 368,640
  BF16 output values match the unchanged CPU trace. Layer 7, position 15 now
  has zero mismatches (previously 1786).
- Autonomous generation: five commands pass 23 token choices and 7680 exact
  final hidden values across normal generation, pause/resume and a second prompt.
- The 16-token FIFO hold/drain test passes again on this firmware, followed by
  full model verification on the unchanged boot.

The contract was checked against the pinned PyTorch 2.8.0 CPU/oneDNN 3.7.1
behavior. The observed kernel is `brg_matmul:avx512_core_bf16`.
The pinned [oneDNN kernel](https://github.com/oneapi-src/oneDNN/blob/8d263e693366ef8db40acc569cc7d8edf644556d/src/cpu/x64/brgemm/jit_brgemm_kernel.cpp)
uses BF16 dot-product instructions, while its
[blocking code](https://github.com/oneapi-src/oneDNN/blob/8d263e693366ef8db40acc569cc7d8edf644556d/src/cpu/x64/matmul/brgemm_matmul_utils.cpp)
selects reduction blocks. Pair reversal alone left four old context-4096
mismatches; accumulating separate 512-term blocks removes them in the tested
geometry. The CPU oracle has not been changed or replaced by this model.

[Directed regression](results/weighted-v-fix-2026-09-12/directed.json),
[weighted-V](results/weighted-v-fix-2026-09-12/weighted.json),
[attention head](results/weighted-v-fix-2026-09-12/attention-head.json),
[attention DMA](results/weighted-v-fix-2026-09-12/attention-dma.json),
[public layer](results/weighted-v-fix-2026-09-12/public-layer.json),
[cached CPU attention](results/weighted-v-fix-2026-09-12/cached-attention.json),
[host tests](results/weighted-v-fix-2026-09-12/contract-tests.log), and
[synthesis timing](results/weighted-v-fix-2026-09-12/synthesis-timing.rpt)
are archived with the source hashes recorded by the verifiers.

Physical evidence: [control smoke](results/weighted-v-fix-2026-09-12/smoke.log),
[model readback](results/weighted-v-fix-2026-09-12/model-before.json),
[attention results](results/weighted-v-fix-2026-09-12/attention-results.json),
[attention log](results/weighted-v-fix-2026-09-12/attention.log), and
[isolated layer comparison](results/weighted-v-fix-2026-09-12/isolated-layer-comparison.json),
[autonomous generation](results/weighted-v-fix-2026-09-12/autonomous-results.json),
[FIFO backpressure](results/weighted-v-fix-2026-09-12/backpressure.jsonl), and
[post-test model verification](results/weighted-v-fix-2026-09-12/model-after.json).
Raw layer captures remain in `build/weighted_v_fix/layers` on the host and board;
their hashes and the unchanged CPU trace hash are bound by the comparison.

## Completed routed build and deployment

A full build completed from frozen commit `732eb31` in detached worktree
`.cache/weighted-v-worktree`. Log: `.cache/weighted-v-worktree/build-control.log`;
project: `.cache/weighted-v-worktree/build/control/project/bitnet_control.xpr`.
Execution session 72537 exited successfully. `tools.control_build verify` and
`tools.package_control` pass. The source-bound
[build receipt](results/weighted-v-fix-2026-09-12/build-receipt.json),
[routed timing](results/weighted-v-fix-2026-09-12/routed-timing.rpt),
[utilization](results/weighted-v-fix-2026-09-12/routed-utilization.rpt),
[raw build log](results/weighted-v-fix-2026-09-12/routed-build.log), and
[package manifest](results/weighted-v-fix-2026-09-12/firmware-manifest.json)
are archived. The manifest SHA-256 is
`b2ec8fafba6d92d7e4eceaa7234b3116472d4896572ee90fb3042794ddd7f228`;
the installed board manifest matches. Deployment activated `/dev/uio4` at
`0xa4000000` on boot `fbe16a3c-05d1-484e-bddb-3183a73c37be`.
The deployed source is on `weighted-v-reduction-fix`; the completed detached
worktree holds the corresponding build and package. The prior parallel-head
package remains available in `.cache/parallel-head-worktree` for rollback.

## Remaining physical validation gate

The [fresh context profile](results/weighted-v-fix-2026-09-12/context-power-profile.json)
passes transport invariants and repeats exactly at 8/32/128 tokens. Continuation
is approximately 1.554/1.402/1.009 tokens/s. At context 128 its prompt and output
prefix through position 133 match the earlier failing history, including PL
token 720 where CPU selects 578. Its last measured output changes from 16 to
791, which is not evidence of improved accuracy. The independent audit of this
fresh profile completed with the same divergence in host session 96262, output
`build/weighted_v_fix/context_reference`; log `build/weighted_v_fix/context-reference.log`.

Normal autonomous/FIFO regressions and post-test model verification passed;
session 46631 exited. New prefix replay/capture completed in session 36500,
output `build/weighted_v_fix/kv_capture`. Comparison with the validated CPU trace
isolates the [remaining softmax differences](softmax-normalization.md).
All physical probes/model checks have exited; preserve their evidence unchanged.
