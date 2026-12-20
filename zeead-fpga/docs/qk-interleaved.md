# Interleaved QK throughput experiment

**Latest build result:** frozen `8fb2d3b` failed the full 100 MHz timing gate
(WNS -0.162 ns, WHS +0.010 ns); it is not deployable.
[Failure evidence](results/qk-interleaved-2026-09-12/build-failure.json).
Continue with the [combined four-lane candidate](weighted-v-four-lanes.md)
and explicit post-route physical optimization. Earlier build-launch notes below
are historical.

The `qk-interleaved` branch alternates two independent cached-key dot products
through one pipelined FP32 multiplier and accumulator datapath. Each row keeps
its own sum, the reversed adjacent-pair element order, rounded FP32 products
and additions, BF16 dot boundary, and FP32 scaling followed by BF16 score.
There is no reassociation or fused multiply-add substitution.

Two registered key buffers retain the streamed rows. A single odd tail runs a
dummy second dot and emits only the real score. Output order, causal masking,
last-marker validation and sticky non-finite errors remain unchanged. The
standalone `bf16_attention_score` primitive remains available for its public
single-dot diagnostic; this experiment changes the multi-row QK engine only.

The selected register buffers avoid the initial array implementation's costly
LUTRAM inference. Final-source out-of-context synthesis estimates 5233 LUTs,
6517 registers, zero BRAM and four DSPs, with +1.969 ns setup slack at 100 MHz.
This is not full routed timing or fit proof.

## Verification and observed simulation improvement

The final register-buffer source passes 25 QK commands / 9949 scores and the
same 9949 QK/softmax probabilities. Added fixtures cover paired rows, odd tails
and 511/512/513-token boundaries. The direct QK test also resets the paired
pipeline at each delay from 0 through 279 cycles and stalls both result lanes.
All 373 complete heads pass: 21,106 probabilities and 47,744 output elements,
with descriptor, stream-error, backpressure and reset checks retained.
All 405 final-source DMA commands pass, including exact DDR outputs, canaries,
faults, aliases and reset. All 20 public-layer commands pass with real engines, intermediate comparisons,
ownership, IRQ and fault/reset checks.
[Source-bound evidence](results/qk-interleaved-2026-09-12/).

The 4096-token, final-causal-position head takes 1,530,239 simulated active-window
cycles versus 2,060,719 in the archived baseline: 25.7% fewer cycles, or 1.347x
throughput for this fixture. QK busy cycles drop from 1,161,630 to 631,570.
The one-token case remains at 1194 cycles. These measurements include randomized
stream stalls and are not physical chatbot throughput.

## Remaining gates

The pre-build checks and source-bound receipts are complete. A full build is
running from frozen commit `8fb2d3b` in `.cache/qk-interleaved-worktree`
(session 32091, log `build-control.log` under that checkout). Its 62 source
hashes match the recorded build inputs. No completed build/package is claimed. Preserve
the deployed SLEEF firmware and its passing 512-token CPU audit as rollback.
Require full setup/hold closure and package verification before deployment.
Repeat physical attention/layer tests, autonomous/FIFO checks, context profiles,
independent CPU choices and model readbacks on the new package. Compare physical
latencies only on matching workloads; retain the longer-context, utilization,
the then-current capacity/fault and reproducibility requirements.

## Physical validation preparation

The `build/qk_validation` bundle is transferred to the board with all 408 input
file hashes verified. It contains 374 attention fixtures, all 30 isolated-layer
sequences, autonomous-generation fixtures and the FIFO prompt. Seven appended
head fixtures cover paired rows and 511/512/513-token boundaries while retaining
all earlier fixture IDs. All 380 expanded simulated heads and 412 expanded DMA commands pass.

The still-installed SLEEF package passes all 374 physical fixtures and 14 rejected
descriptors. This is the pre-optimization baseline, not a result for the new
package. Boundary head timings are 253994/254497/255367 cycles at
511/512/513 tokens; full 1,179,783,168-byte model readback passes afterward.
[Preparation, expanded simulation and baseline receipts](results/qk-validation-preparation-2026-09-12/).

After verified packaging and activation, use the existing physical-validation
commands with `build/qk_validation` as the result/input root. Store new attention
results as `attention-results.json`, preserving the `baseline-*` receipts.
Compare only corresponding fixture IDs and geometries, then repeat the audited
autonomous/FIFO and 8/32/128/512-token histories on the new firmware. The original
[SLEEF runbook](sleef-physical-validation.md) documents the commands and safe
model/context lifecycle.

A single 1024-token baseline run (eight continuation tokens) is active on the
installed SLEEF firmware, writing `build/qk_validation/baseline-context-1024.json`
on the board (session 39027). It is not yet a passing profile or CPU audit.
Preserve that session and complete its independent audit and model readback;
serialize new-package deployment after active physical work has finished.

After the new physical attention run passes, generate a matched comparison:

```bash
.venv/bin/python -m tools.attention_profile build/qk_validation/attention-results.json \
  --baseline build/qk_validation/baseline-attention-results.json \
  --output build/qk_validation/attention-comparison.json
```

The comparison requires matching fixture/reference hashes, fixture order,
geometry, in-place settings and error outcomes. Ratios use elapsed accelerator
time, accounting for each report's clock. Six focused analyzer tests pass; an
identity comparison over all 371 successful baseline records returns exactly
1.0 for every ratio. That identity run validates the reporting software only.
The result remains an isolated-head comparison; pair it with the independent
full-model audit and measured chatbot rates before claiming a product speedup.
