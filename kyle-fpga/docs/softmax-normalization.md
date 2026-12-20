# Remaining divergence: softmax normalization

**Follow-up:** QK ordering and the SLEEF exponential are now corrected in RTL;
see the [current integration and build status](sleef-integration.md). This page
preserves the earlier reciprocal-normalization checkpoint.

## Completed build; broader correctness remains open

Frozen commit `c07146e` completed the full Vivado build in
`.cache/softmax-worktree` on 2026-09-12. Session 52982 exited successfully.
100 MHz routed timing passes: WNS +0.051 ns, WHS +0.010 ns; utilization is
83,920 LUTs, 52,481 registers, 51.5 BRAM tiles and 50 DSPs. Source/artifact
verification and packaging pass. The package is
`.cache/softmax-worktree/build/firmware/bitnet-control`; it is not deployed.
[Receipt](results/softmax-normalization-2026-09-12/build-receipt.json),
[timing](results/softmax-normalization-2026-09-12/timing.rpt), and
[raw build log](results/softmax-normalization-2026-09-12/full-vivado.log).

A subsequent [full attention trace audit](attention-trace-audit.md) finds
additional QK accumulation and exponential rounding differences. This package
is a completed checkpoint, not a numerically accepted final implementation.
Preserve its frozen inputs and the weighted-V rollback package in
`.cache/weighted-v-worktree`.

Kria remains unreachable following the invalid-MMIO incident; follow
[recovery steps](board-recovery.md). After the additional arithmetic corrections,
require full trace and integration checks, a verified routed package, model
integrity checks, physical attention and isolated layers, autonomous/FIFO tests,
and a fresh context profile with independent CPU audit.

## Diagnosis and correction

The deployed weighted-V fix closes the original layer-7/position-15 failure,
but a fresh independent full-model audit still stops at position 133: CPU and
exact head select 578, PL selects 720. The preceding 24 choices match. The new
physical history is not accepted as numerically correct.

The new valid KV capture matches CPU in layers 0–3. The first differing layer
is layer 4 at position 133; the earliest differing position is 29 in layer 29.
Isolated layer sequences on unchanged CPU inputs narrow these to:

- Layer 28, position 29: 2210 BF16 output differences; earlier positions match.
- Layer 3, position 133: 70 BF16 output differences; earlier positions match.

CPU module hooks reproduce the validated layer trace exactly. In both isolated
cases the first physical difference is attention output before its subnorm.
QK logits match CPU. The current softmax contract differs in one probability
at layer 28 (head 18, token 26), and two at layer 3 (head 17, tokens 53 and 67).
Those probabilities explain all 12 and 6 respective attention-output differences;
weighted-V accumulation on the CPU probabilities matches CPU in both cases.

The pinned [PyTorch 2.8.0 softmax kernel](https://raw.githubusercontent.com/pytorch/pytorch/v2.8.0/aten/src/ATen/native/cpu/SoftMaxKernel.cpp)
computes one reciprocal of the FP32 sum, then multiplies every exponential by
it. The current RTL divides each exponential directly by the sum. These have
different intermediate rounding. Using the existing RTL exponential model and
16-lane sum, reciprocal-then-multiply matches all 40 captured CPU rows, whereas
direct division reproduces the three probability differences. NumPy FP32 exp
also differs near a relevant rounding boundary, so verification must retain
the actual polynomial exponential contract when testing this change.

## Reproducer and evidence

`python -m tools.sim_softmax_repro` runs 40 unchanged CPU probability rows
through the real softmax RTL, with the existing protocol, stall and reset tests.
It fails on the deployed arithmetic, as expected. The branch now implements
reciprocal once per row followed by separately rounded FP32 multiplication.
It passes the captured regression, 222 broad softmax rows / 107241 probabilities,
273 complete attention heads, 305 DMA commands, and 20 public-layer commands /
434560 exact intermediate comparisons. Two independent host test methods and
the cached-attention audit through context 4096 also pass.

The first revision mapped the exponential buffer to LUTRAM. The final structure
uses a dedicated synchronous-memory boundary with `keep_hierarchy`, preserving
all six BRAM tiles without LUTRAM. Standalone synthesis passes +0.745 ns setup
at 100 MHz, with 4036 LUTs, 1079 registers and 23 DSPs. The interface and
reset/stream semantics are unchanged. Full routed and physical validation remain.
Keep the CPU reference unchanged and preserve the old failure evidence.

Validation receipts: [directed RTL](results/softmax-normalization-2026-09-12/rtl-after.json),
[broad softmax](results/softmax-normalization-2026-09-12/softmax.json),
[attention](results/softmax-normalization-2026-09-12/attention-head.json),
[DMA](results/softmax-normalization-2026-09-12/attention-dma.json),
[public layer](results/softmax-normalization-2026-09-12/public-layer.json),
[cached CPU audit](results/softmax-normalization-2026-09-12/cached-attention.json),
[host tests](results/softmax-normalization-2026-09-12/contract-tests.log), and
[synthesis receipt](results/softmax-normalization-2026-09-12/synthesis.json).

[Full-model audit](results/softmax-normalization-2026-09-12/cpu-audit.json),
[KV comparison](results/softmax-normalization-2026-09-12/kv-comparison.json),
[layer-28 stages](results/softmax-normalization-2026-09-12/layer28-stages.json),
[layer-3 stages](results/softmax-normalization-2026-09-12/layer3-stages.json),
[captured CPU fixture](results/softmax-normalization-2026-09-12/softmax-case.npz),
[fixture provenance](results/softmax-normalization-2026-09-12/fixture-provenance.json),
[failing RTL receipt](results/softmax-normalization-2026-09-12/rtl-before.json),
[raw RTL log](results/softmax-normalization-2026-09-12/rtl-before.log), and
[post-probe model verification](results/softmax-normalization-2026-09-12/next-layers-model-after.json)
are archived. Raw captures remain in `build/weighted_v_fix/kv_capture` and
`build/weighted_v_fix/next_layers`. CPU audit session 96262 and board probe/model
session 38575 have exited; no physical test is active.
