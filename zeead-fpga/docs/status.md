# Historical development log

This log records earlier experiments. Current product/setup: [README](../README.md)
and [handoff](../progress.md). Statements about running jobs are historical.

## 2026-09-12 — interleaved-QK physical validation bundle ready

Seven appended head fixtures cover paired rows and 511/512/513-token boundaries.
All 380 simulated heads and 412 DMA commands pass. The board has all 408 prepared
input files with matching hashes, including 374 physical attention fixtures,
30 isolated-layer sequences, autonomous-generation data and the FIFO prompt.
The installed SLEEF firmware passes all 374 attention fixtures and 14 rejected
descriptors, followed by full model readback. These baseline timings await a
matching run on the future package; no new deployment or speedup is claimed.
The frozen build's accelerator synthesis has completed; the complete build
remains active. [Preparation and baseline receipts](results/qk-validation-preparation-2026-09-12/).

## 2026-09-12 — interleaved QK passes pre-build verification

Two independent dot products now share a fully occupied arithmetic pipeline
while preserving each row's exact accumulation order. Registered key buffers
avoid excessive LUTRAM inference. All 9949 QK scores and probabilities, 373
heads, 405 DMA commands and 20 public-layer commands pass. Standalone synthesis
uses 5233 LUTs, 6517 registers and four DSPs with +1.969 ns setup at 100 MHz.
The 4096-token head simulation falls from 2,060,719 to 1,530,239 cycles (25.7%).
No physical speedup is established; full route/package/deployment checks are
next. The full build is running from frozen `8fb2d3b` in
`.cache/qk-interleaved-worktree` (session 32091), with all 62 input source hashes
verified. [Evidence](qk-interleaved.md).

## 2026-09-12 — 512-token histories pass; QK profiling identifies next target

Both 512-token runs produce the same nine choices and measure approximately
0.46647 decode tokens/s and 585.624 seconds to first token. The independent CPU
and exact-head audit passes all nine choices through position 519. The completed
profile validates both repeats against that audited history, and full model
readback passes afterward. [Acceptance receipt](results/sleef-physical-2026-09-12/context-512-acceptance.json).

Passive phase profiling retains all existing head checks: 373 commands, 21,106
probabilities and 47,744 outputs pass. QK reaches its final score at 56.4% of
the 4096-token simulated active window. Investigate interleaving independent dot
products to improve throughput without changing accumulation order. No speedup
or new hardware deployment is claimed. [Measurements and optimization plan](performance-measurements.md).

## 2026-09-12 — all 30 physical layer sequences match

All 4020 isolated layer/position commands match the unchanged CPU trace:
10,291,200 exact BF16 outputs. Full model readback passes afterward.
[Hash-bound layer comparison](results/sleef-physical-2026-09-12/all-layer-comparison.json).
Fresh 8/32/128-token profiles repeat exactly at 1.551/1.397/0.999 decode tokens/s.
The previous failure position now selects 578, agreeing with the earlier CPU
trace. The fresh independent full-history audit passes all 27 choices through
position 135; two 512-token profile repeats are underway. This does not yet establish long-context
full-model equivalence or near-DDR-limit performance.

## 2026-09-12 — physical attention, priority layers and autonomous generation pass

The deployed SLEEF firmware passes all 367 attention fixtures (364 successful
commands and three expected errors), plus 14 rejected descriptors. Layers 3
and 28 each match all 134 CPU-trace positions: 686,080 exact BF16 outputs.
Autonomous generation passes all five scenarios, 23 output-ID comparisons and
7680 captured final hidden values, including pause/resume and a second prompt.
The complete 1,179,783,168-byte model readback passes before and after generation.
These results are from recovered boot `060ac51f-b4a9-4268-afc5-7ca966ff99e8`.
The 16-slot FIFO holds stable for two seconds and drains to the same 32 tokens
as immediate streaming. Remaining isolated layers, the fresh context CPU audit,
performance and final acceptance are still open. [Physical receipts](results/sleef-physical-2026-09-12/).

## 2026-09-12 — board recovered; SLEEF firmware deployed

The user rebooted Kria. SSH works at `10.42.0.67` on boot
`060ac51f-b4a9-4268-afc5-7ca966ff99e8`. The safe backpressure diagnostic is
restored and rebuilt, and the SLEEF package is active as `/dev/uio4` with
capabilities `0x7fff`. Its installed manifest matches the verified package;
control smoke and all 401 transferred fixture-file hashes pass. Model reload
and readback verification are underway before physical numerical tests.
[Board/package identity](results/sleef-physical-2026-09-12/board.json);
[control smoke](results/sleef-physical-2026-09-12/control-smoke.log).

## 2026-09-12 — SLEEF full build and package pass

Frozen commit `01b8d88` completed its full build in `.cache/sleef-worktree`
at 09:15:09 host local time; session 65087 exited successfully. Final 100 MHz
routed timing is +0.014 ns setup and +0.009 ns hold, using 85,310 LUTs, 52,682
registers, 51.5 BRAM tiles and 31 DSPs. Source/artifact verification and
packaging pass. No build remains active; no new firmware is deployed. Kria
still needs recovery before physical numerical and performance acceptance.
[Completed build evidence and package identity](sleef-integration.md).

## 2026-09-12 — all 54 tests pass from a fresh source export

A tracked-source export of `d0dfb78` passes all 54 Python tests without skips.
It uses the existing pinned virtualenv, explicit tokenizer assets and five
hash-verified upstream reference files. An initial run without those documented
reference prerequisites failed four tests; both runs are preserved. This is
source-export validation, not a fresh dependency install or board acceptance.
[Receipt](results/source-export-2026-09-12/results.json),
[test log](results/source-export-2026-09-12/tests.log).
The full build remains in placement; all 62 frozen source hashes still match.

## 2026-09-12 — build in implementation; counter report added

The frozen SLEEF build completed synthesis and entered implementation/placement.
A new attention-counter report checks transfer geometry and units, excludes
expected-error fixtures and distinguishes command-average bandwidth from
unmeasured compute utilization. It summarizes 224 successful historical physical
commands; three focused tests pass. No new firmware measurement is claimed.
[Measured baseline and remaining instrumentation](performance-measurements.md).

## 2026-09-12 — physical validation prepared; comparator exit status corrected

Prepared 367 attention fixtures, 30 × 134 isolated-layer inputs, an autonomous
generation fixture and the FIFO prompt, with a hash-bound preparation receipt.
The isolated-layer comparator now exits nonzero on numerical mismatch while
preserving its JSON evidence; a regression checks both match and mismatch exits.
All 51 host tests pass, and the relevant PS utilities compile with warnings as
errors. The frozen build remains in synthesis; Kria is still unreachable.
[Prepared bundle and execution steps](sleef-physical-validation.md).

## 2026-09-12 — SLEEF exponential integrated; pre-build regressions pass

The FPGA exponential now preserves the pinned SLEEF FP32/FMA boundaries. Native
exponential, directed/broad softmax, combined QK, 373 complete heads and public
layer tests pass, alongside all 4020 host trace comparisons and 50 host tests.
Standalone softmax synthesis retains six BRAM tiles and passes +0.389 ns at
100 MHz (5381 LUTs, 1262 registers, four DSPs). The unused Q48 package/generator
are removed. All 405 expanded DMA commands pass. The frozen full build from `01b8d88`
is active in `.cache/sleef-worktree` (session 65087 / observed PID 951281),
with project generation underway. Kria remains unreachable; no new firmware is deployed.
[Integration and evidence](sleef-integration.md).

## 2026-09-12 — QK RTL corrected; full SLEEF host trace passes

The QK pair-order correction passes 22 captured failing heads / 1783 scores,
broad QK and 273 complete attention heads. With current Q48 exponential the
full trace has zero logit differences but five remaining softmax cases. The
SLEEF host candidate eliminates all differences across all 4020 comparisons.
A standalone fused RTL operator passes 48,859 native comparisons and synthesis
(2170 LUTs, 198 registers, two DSPs, +0.239 ns at 100 MHz). All 50 host tests
pass. Next integrate and regress the SLEEF exponential RTL; no new package
is deployed and Kria remains unreachable. [Evidence and next steps](qk-sleef-correction.md).

## 2026-09-12 — softmax build completed; wider attention audit fails

The frozen `c07146e` build passes 100 MHz routed timing (+0.051/+0.010 ns),
source/artifact verification and packaging. It is not deployed; Kria remains
unreachable. A host audit of 4020 layer/position combinations finds 27 failing
cases: 22 logits, 129 probabilities and 196 attention output values differ.
QK pair ordering and SLEEF exponential rounding are the next corrections.
[Audit and next steps](attention-trace-audit.md);
[completed build](softmax-normalization.md). Earlier running-build notes below
are historical.

## 2026-09-12 — host tests pass; board recovery needed

All 47 host tests pass, and 267 updated physical attention fixtures are staged
under `build/softmax_fix` on the board. During a subsequent invalid-append
diagnostic, Kria stopped answering ARP/ping/SSH despite Ethernet carrier staying
up. The attempted append maps to AXI SLVERR; a bus-error abort is suspected but
no console traceback is available. The unsupported test was removed locally,
the stale SSH clients/master closed, and the user asked to power-cycle the board.
The remote diagnostic source must be restored and the model reloaded/verified
after recovery. The frozen Vivado build continues independently.
[Recovery steps](board-recovery.md); [host test log](results/softmax-normalization-2026-09-12/all-host-tests.log).

## 2026-09-12 — remaining divergence isolated; softmax fix passes integration

The fresh full-model audit confirms CPU 578 versus PL 720 at position 133 after
24 matching choices. New KV captures and isolated layer sequences identify
softmax probability rounding at layer 28/position 29 and layer 3/position 133.
A 40-row unchanged CPU fixture reproduces the RTL failure. Branch
`softmax-normalization-fix` now uses one rounded reciprocal followed by FP32
products, matching the pinned CPU normalization sequence. Final tests pass:
40 directed rows, 222 broad softmax rows, 273 attention heads, 305 DMA commands,
20 public-layer commands / 434560 intermediate comparisons, two independent host
tests and the cached-attention CPU audit. A dedicated synchronous-memory boundary
preserves six BRAM tiles; synthesis is 4036 LUTs, 1079 registers, 23 DSPs and
+0.745 ns setup at 100 MHz. The CPU reference is unchanged. The board retains
the previous firmware; full routing and physical validation are next.
[Diagnosis, source contract and evidence](softmax-normalization.md).

## 2026-09-12 — weighted-V fix routed, deployed and passes physical layers

Frozen commit `732eb31` completed the full Vivado build at 100 MHz with
+0.010 ns setup and +0.011 ns hold. Resources: 83,577 LUTs, 52,426 registers,
51.5 BRAM tiles and 48 DSPs. Source-bound receipt/package verification passes;
the new package is deployed on the unchanged board boot. Control/IRQ/arithmetic
smoke and full model readback pass. All 227 attention fixtures pass, followed by
144 isolated layer commands / 368,640 exact BF16 outputs, including the former
layer-7/position-15 failure. The previous package is preserved for rollback.
The fresh physical context profile completed and repeats exactly, but still
returns 720 at position 133 on the history where the CPU audit selects 578.
The local layer fix is insufficient for full-model correctness. Fresh CPU audit
session 96262 and board autonomous/FIFO/model-verification session 46631 are
running. Capture the new KV prefix after the board workflow exits and locate
the next arithmetic divergence.
[Evidence and remaining gates](weighted-v-reduction-fix.md).

## 2026-09-12 — physical output FIFO backpressure passes

Added a dedicated token-register-only diagnostic. The existing firmware holds a
full 16-token FIFO and stable append/processing/KV cursors for 2.000718 seconds,
then resumes to the same 32 IDs as immediate draining. Completion leaves the
last selected token appended but unprocessed, as required. Both runs clear
context afterward. Full 1179783168-byte model readback and all 542 tensor hashes
pass on the same boot. This validates transport flow control, not the pending
weighted-V numerical fix. The diagnostic has exited; the separate frozen Vivado
build has reached routing. [Reproduction and evidence](generation-backpressure.md).

## 2026-09-12 — weighted-V fix passes integration simulation

Branch `weighted-v-reduction-fix` implements reversed adjacent pairs inside
512-token FP32 blocks and then merges block totals. It passes the unchanged
captured CPU regression, 200 weighted-V commands, 233 attention cases, 265 DMA
commands and 20 public-layer commands / 434560 exact BF16 intermediates.
The earlier context-4096 CPU differences are resolved in the tested contract;
three independent host test methods pass. Standalone synthesis is 2143 LUTs,
501 registers, two RAMB18s and two DSPs, with +0.929 ns setup slack at 100 MHz.
The deployed firmware is unchanged; routed and physical validation remain.
[Contract, evidence and remaining gate](weighted-v-reduction-fix.md).

## 2026-09-12 — weighted-V regression isolated in hardware and RTL

The CPU layer/KV trace over 134 agreed tokens reproduces the audited final
hidden exactly. Physical KV comparison finds an early difference at position
15 in layer 8. Of 144 isolated physical layer commands (layers 0–8, positions
0–15), only layer 7 at position 15 differs from CPU. Stage capture locates
one BF16 mismatch in weighted-V output, head 10 element 84, before error
propagation through projection/FFN. A directed RTL regression using captured
CPU expectations fails at the same coordinate: RTL 0x3fa2, CPU 0x3fa1.
The reference logits/probabilities match the serial model; its weighted sum
matches PL. The reduction fix remains open. Both model readbacks pass and
firmware is unchanged; all diagnostic jobs have exited.
[Methods, regression, evidence and next steps](weighted-v-divergence.md).

## 2026-09-12 — longer-context correctness failure isolated before head

An independent CPU/exact-head audit matches 24 choices, then diverges at
position 133 in the 128-token prompt case: CPU/exact choose 578, PL chooses 720.
It stops immediately. Physical replay reproduces the prefix and captures a
final hidden vector with 2487/2560 BF16 differences (maximum absolute 0.03125).
An independent full-vocabulary exact head on the physical vector selects 720,
placing the observed difference before the head. Model readback remains exact.
Two adapter tests and a tampered-history rejection check pass. The audit is
recorded as failed, and its remaining choices are unverified. Root cause remains
open; trace layer outputs/KV state before further throughput optimization.
[Failure, reproduction and diagnostic evidence](context-reference-audit.md).

## 2026-09-12 — context and SOM power measured

Added a reproducible physical generation profiler, installed by `push-chat`.
Six runs at 8/32/128 prompt tokens pass transport/context checks and repeat
all output IDs. Continuation rates are 1.562/1.413/1.024 tokens/s; first-token
latencies are 3.364/13.854/71.945 s. Head time stays near 225.735 ms, so
context-dependent decoder work needs stage/stall profiling next. All 2157
read-only SOM power samples succeed; decode averages 3.65–3.82 W and sampled
idle averages 3.34 W. Full model checks pass before and after. Seven focused
host tests pass and the board compiles the transport with warnings as errors.
Firmware is unchanged; no physical job remains active.
[Methods, limitations, source hashes and receipts](context-performance.md).

## 2026-09-12 — parallel head deployed and merged

Firmware `0x7fff` passes routed 100 MHz timing (+0.061 ns setup, +0.011 ns hold),
using 83,418 LUTs, 52,472 registers, 51 BRAM tiles and 48 DSPs. Full-vocabulary
head latency falls from 451.465 to 225.735 ms (2.00×); tested autonomous
continuation rises from 1.162 to 1.575 tokens/s (35.6%). All 1,667,328 captured
logits, 23 autonomous output IDs and 7680 hidden values pass. A two-turn chat
matches all 21 previously CPU-audited IDs; the full model remains unchanged.
The implementation is merged into main, whose package matches the installed
firmware. Main's generated GUI project is refreshed; no job is active.

An exported checkout also passes all 37 Python tests in a fresh venv and
reproduces the exact packed model/manifest, with all 542 tensors independently
verified. README now includes the missing pinned-reference fetch prerequisite.
Broader context/fault checks, context-dependent profiling and final acceptance
remain. [Current contracts, evidence and commands](parallel-lm-head.md).

## 2026-09-12 — autonomous PL chatbot deployed

Firmware `0x3fff` passes 100 MHz timing (+0.218 ns setup, +0.010 ns hold).
Autonomous tests pass 23 output IDs and 7680 hidden elements across generation,
pause/resume and a second prompt. A text greeting and a two-turn name-recall chat
work on Kria with PS tokenization only. Full model readback passes after chat.
The branch is merged into main; broader independent CPU/prompt/context checks,
performance work and clean-checkout audit remain.
[Evidence and measured limits](autonomous-deployment.md).

## 2026-09-12 — physical decoder/head and generated tokens verified

Merged `lm-head-arithmetic` into main after deployment and physical verification.
Firmware `0x1fff` passes 100 MHz timing (+0.249 ns setup, +0.010 ns hold).
Standalone head: 1,667,328 exact logits. Actual decoder/head feedback: eight
matching generated tokens, 1,026,048 exact logits and 20,480 hidden values.
Model readbacks and independent downloaded-capture comparisons pass. PS still
schedules commands; autonomous PL generation and chatbot remain next.
[Deployment, performance limits and archived evidence](lm-head-deployment.md).

## 2026-09-12 — resident LM-head DMA verified

Isolated branch `lm-head-arithmetic`, commit `47c8d4f`, reads the hidden vector
from scratch, streams the resident embedding-weight range, and optionally
captures packed BF16 logits while selecting argmax. All 42 commands pass:
model cases, disabled/in-place/partial-beat capture, padding/canaries, unchanged
weights, invalid descriptors, busy-command isolation, read/write and last-marker
faults, phase-specific read errors, stale inactive-writer status, and joint reset.
Completion waits for all required AXI responses and suppresses selection on error.

Synthesis estimates 19,008 LUTs, 11,590 registers, two BRAM tiles, no DSPs and
+4.201 ns internal slack at 100 MHz. Routed and integrated timing remain unproven.
Next add public control/AXI ownership, integrated tests and physical full-vocabulary
verification. The deployed thirty-layer decoder remains unchanged.

## 2026-09-12 — cached LM-head stream and argmax verified

Isolated branch `lm-head-arithmetic`, commit `dd415c2`, adds one-time hidden
loading, synchronous cache replay, contiguous vocabulary-row sequencing,
backpressured logits and lowest-index argmax. All 23 commands / 73 logits pass,
including model ranges, signed-zero ties, negative values, the final vocabulary
row, invalid descriptors/operands, marker faults, stalls and active reset.
Selection is suppressed on any error while accepted streams continue draining.

Synthesis infers two RAMB36 cache tiles and estimates 18,052 LUTs, 10,680
registers, zero DSPs and +4.201 ns internal slack at 100 MHz. This is not routed
or external-I/O timing. Next add AXI reading, optional packed-logit writing and
complete DMA error handling before physical verification. Main's deployed
decoder and receipt are unchanged.

## 2026-09-12 — exact LM-head dot core verified in isolated worktree

Branch `lm-head-arithmetic`, commit `50dcfb0`, adds eight parallel BF16 products,
315-bit exact lane accumulators, a registered reduction tree and the verified
BF16 rounder. All 564 commands pass, including 414 sampled model rows, finite
extremes, cancellation, signed zero, invalid operands/descriptors, markers,
stalls and reset. A full 2,560-element row takes 331 no-stall simulation cycles.

Out-of-context synthesis estimates 17,917 LUTs, 10,454 registers, no BRAM or
DSPs, and +4.201 ns internal setup slack at 100 MHz. This is not routed timing
or integrated fit. Main and its deployed decoder receipt remain unchanged.
Next connect hidden-row caching, DDR streaming, argmax and diagnostic logits.

## 2026-09-12 — corrected decoder passes on physical KV260

The deployed cascade reduction removes the layer-17 defect. Its independent
probe matches 58,880 BF16 elements, and the five-token decoder suite passes
985,600 comparisons across embeddings, thirty layers, final norm and KV state.
No errors or missed captures occur; complete model readbacks pass before and
after. All five captured hidden-state traces independently match the CPU NPZ.
PL execution is 382.393–393.622 ms per token at contexts 1–5, excluding LM head.

Final 100 MHz timing is WNS +0.320 ns / WHS +0.012 ns, with 43,391 LUTs,
28,399 registers, 45 BRAM and 48 DSPs. Installed firmware matches its receipt.
The build and physical tests are terminal and successful.
[Deployment evidence](decoder-cascade-deployment.md).

In the isolated `lm-head-arithmetic` worktree, a three-stage exact-sum-to-BF16
rounder passes 14,407 boundary/random/stall/reset cases. It is not merged into
the deployed design; product accumulation, DMA and token selection remain next.

## 2026-09-12 — eight autoregressive LM-head choices match

The new host audit verifies prompt-layer outputs and KV continuity against the
existing CPU trace, then compares the complete vocabulary at eight generated
steps. CPU and exact accumulation choose identical tokens at every step;
164 BF16 logits differ. The CPU itself differs at 16 logits between batched
and single-token calls for the initial hidden vector, with the same winner.
Exact integer accumulation and one BF16 rounding are now the initial hardware
contract, with CPU comparisons preserved. A 315-bit signed bound covers any
finite BF16 hidden input with the pinned table. PL implementation, broader
prompt coverage and hardware validation remain unfinished.
[Contract and evidence](lm-head.md).

## 2026-09-12 — full-vocabulary LM-head exact-sum audit completed

Exact integer accumulation matches the CPU winner at all five recorded prefixes
across the entire 128,256-row vocabulary. It differs at 106 / 641,280 BF16
logits. The bounded two-limb implementation agrees with 2,505 scalar exact-sum
crosschecks; three focused unit tests pass. This is teacher-forced evidence,
not autoregressive agreement or an accepted hardware arithmetic contract.
[LM-head results and next gate](lm-head.md).

## 2026-09-12 — RMSNorm correction integrated; fresh build running

The vector core now feeds the CPU-order reducer through an elastic square
pipeline. Both stages hold pending data while reduction banks merge, and
normalization waits for the final sum before division. Software goldens use
the same order; upstream CPU traces remain unchanged.

Core simulation passes 396 commands / 392,328 BF16 elements with the layer-0
trace and 364 commands / 258,184 elements with the independent layer-17 trace.
The expanded cases cover short tails and 512-element chunk boundaries.
Vector DMA passes 104 commands including canaries, bounds, faults and reset;
all 26 host tests pass. The complete public-layer simulation passes 20 commands
and 126 stages / 434,560 BF16 intermediate values, including cache, public
ownership/IRQs and AXI fault recovery.
Fresh Vivado build: `build/rms-cascade-vivado.log`. Physical firmware remains
the previous numerically failing version until build and deployment succeed.
[Layer-0 vector evidence](results/vector-cascade-2026-09-12.json),
[layer-17 vector evidence](results/vector-layer17-cascade-2026-09-12.json).
[Complete layer evidence](results/layer-control-cascade-2026-09-12.json).

## 2026-09-12 — CPU-order square reduction passes standalone RTL simulation

`fp32_cascade_sum` matches pinned PyTorch for all 1,021 tested rows, covering
every supported aligned length, 155 full-model hidden vectors and zero/constant
inputs. Protocol tests include stalls, busy start rejection, held completion
and reset during a command. The module shares one two-stage adder across its
two accumulator banks. It is not yet connected to the vector core or deployed;
integration and physical layer-17 verification are next.
[Evidence and workflow](rms-reduction-fix.md).

## 2026-09-12 — layer-17 failure traced to RMSNorm reduction order

The independent physical probe reproduces the full decoder's layer-17 output
exactly and localizes the first 17 BF16 differences to input RMSNorm. Its input
equals the verified physical layer-16 output. The hardware norm matches the
serial software model; the pinned CPU uses a different reduction order.
Full model comparisons pass before and after the probe.

A candidate implementing the CPU cascade matches all FP32 sums and BF16 norm
outputs in 287 tested rows; the serial model has 46 BF16 differences across
those cases. Next implement this correction in RTL, verify vectors and the
independent layer, rebuild and repeat the full-token physical suite.
[Root cause, evidence and probe workflow](rms-reduction-fix.md).

## 2026-09-12 — decoder deployed; first mismatch isolated to layer 17

The completed design passes 100 MHz timing (WNS +0.332 ns, WHS +0.012 ns)
with 42,019 LUTs, 26,261 registers, 45 BRAM and 48 DSPs. It is active on Kria
with capabilities `0xfff`; the installed manifest matches the build receipt.
Physical control/IRQ smoke and 67 dot packets pass.

The first token completes all thirty layers and final norm in 38,170,239 cycles
without engine errors, but fails numerical verification. Embedding and layers
0–16 match exactly; layer 17 is the first mismatch (935 BF16 elements). There
are no missed capture windows, and model memory passes complete before/after
comparison. Context was cleared and the failing output capture archived.
Next isolate layer 17's first divergent intermediate using the exact incoming
layer-16 output. [Deployment evidence](decoder-deployment.md).

## 2026-09-12 — physical decoder benchmark prepared; placement running

The token-ID-only benchmark builds with warnings as errors on host and Kria.
Five fixtures and benchmark source hashes match across machines. It checks
embeddings, all thirty layers, final norm, complete processed KV prefixes,
canaries and unchanged future cache slots, with full model comparisons before
and after. It preserves actual output dumps on mismatch and distinguishes a
missed Linux capture window from a numerical comparison. Four synthetic MMIO
transport cases pass. No physical decoder result is claimed yet.

Vivado has reached placement in the existing `decoder-vivado-build.log` build.
All recorded RTL/build inputs still match current sources. Wait for routed
timing and the completed receipt before packaging/deploying, then run
`python -m tools.kria_control decoder-test`. [Workflow](decoder-control.md).

## 2026-09-12 — decoder children and public control integrated

`decoder_engine` connects embedding, layer/cache and final-norm sequencing to
shared arithmetic engines, reusing one layer/cache controller for diagnostics.
All 140 integrated-controller commands and 4,621 diagnostic-layer commands
pass. Public control at `0x600` adds capability bit 11 and IRQ bit 7, with
exclusive ownership, rejected competing clients, latched fields and drained
embedding-error recovery. Public component tests and 67 checkpoint dot packets
pass; all 26 host tests pass.

The complete-layer real-DMA regression through the new public hierarchy passes
20 commands, 126 stages and 434,560 exact BF16 intermediate elements, including
AXI faults, recovery and ownership/IRQ checks. The full Vivado build has started;
track `build/decoder-vivado-build.log`. Do not start a replacement while its
worker is live. The decoder design has not passed routed timing or been deployed.
Five full-model comparison fixtures are prepared and independently parsed;
the token-ID-only physical benchmark is the next software step.
[ABI, workflow and evidence](decoder-control.md).

## 2026-09-12 — all-layer sequencing and full-model CPU targets

The one-token controller sequences embedding, thirty resident layers and final
RMSNorm, with scratch ping-pong buffers and context invalidation after any
execution failure. It passes 4,282 control commands, including all 4,096
positions, every stage failure and active-reset recovery. Standalone synthesis
uses 132 LUTs and 130 registers, estimating +8.250 ns at 100 MHz without child
engines or routing. Actual child/arithmetic/MMIO integration is next.

The pinned CPU reference now covers the entire model. For the five reference
tokens, causal batch and token-at-a-time KV execution match all 384,000 layer
outputs, 12,800 final-norm values and 641,280 BF16 logits. Layer 0 matches the
previous baseline. These are teacher-forced host targets, not FPGA inference.
[Sequencer](decoder-controller.md), [reference](model-reference.md).

## 2026-09-12 — PL embedding lookup verified independently

The new embedding controller computes resident BF16 row addresses from token
IDs and issues vector COPY commands into bounded scratch. Control simulation
checks all 128,256 vocabulary addresses, descriptor bounds, stalled commands,
all copy error bits, retries and active reset. It passes 128,279 commands.
Nineteen real-vector-DMA commands pass with queued/stalled AXI memory,
bit-exact synthetic rows, canaries, transport faults and recovery.

This is not deployed or integrated with layer control yet. The next step is
one token sequencer around embedding lookup and all 30 resident layers, with
actual checkpoint traces. [Contract and evidence](embedding-controller.md).

## 2026-09-12 — complete layer verified on physical KV260

The resumed implementation completed with routed WNS +0.175 ns and WHS
+0.011 ns at 100 MHz, using 41,608 LUTs, 26,063 registers, 45 BRAM tiles
and 48 DSPs. The packaged design is active with capabilities `0x7ff`.
The installed firmware manifest matches the completed build receipt.

All five sequential layer-0 tokens pass: 294,400 exact BF16 preserved
intermediates, cache prefixes, canaries, alternating in-place output and
twelve invalid descriptors. Layer latency is 12.722–13.128 ms for context
lengths 1–5. Component regressions pass (24 DDR, 82 scratch vector, 20
resident normalization, 128 scratch matvec, 112 resident matvec and 207
attention fixtures). The final 1,179,783,168-byte model readback passes in
33.653 s on the same boot. [Deployment and evidence](layer-deployment.md).

This supersedes the pending deployment and timing state in the historical
entries below. The next milestone is PL embedding lookup and all-layer
sequencing, followed by final norm, BF16 LM head and token generation.
Full-model inference and the chatbot remain unfinished.

## 2026-09-12 — implementation resumed after laptop reboot

The development host rebooted during placement, terminating the build process
and its execution session. Synthesis and `system_wrapper_opt.dcp` survived.
Current sources match the original `build-inputs.json`. The new resume script
uses Vivado's supported reset-from-placement flow; the optimized checkpoint
has reopened and placement is running again. No live build was cancelled and
no synthesis was repeated. Track `build/layer-vivado-resume.log`.

The script rejects a still-existing recorded worker PID or changed inputs,
and gates artifact publication on routed 100 MHz setup/hold and the original
receipt verification. Kria also rebooted: its boot ID is now
`fbe16a3c-05d1-484e-bddb-3183a73c37be`. Its layer benchmark and fixtures remain
prepared, but no `bitnet-control` UIO device is active (only four `axi-pmon`
devices). Firmware must be activated and the resident DDR model reloaded and
verified before testing. Physical layer verification is still pending.

## 2026-09-12 — public layer control and PS benchmark

The resident layer is connected to `bitnet_control` at `0x500`, with capability
bit 10 and IRQ bit 6. It takes exclusive ownership of the arithmetic engines,
rejects competing diagnostic/engine commands and ACKs, clears old DMA status
on acceptance, and suppresses intermediate IRQs. Public configuration remains
latched independently from an executing layer.

The complete layer passes 20 commands / 126 stage comparisons / 434,560 BF16
elements through actual AXI-Lite control and DMA. Additional checks exercise
every real engine's admission exclusion, repeated competing starts/ACKs,
stale completions, queued configuration and layer-only IRQ. Existing control
and component tests including 67 dot packets pass; all 26 host tests pass.

The PS layer benchmark and five transferred fixtures compile on host and Kria.
They are prepared to compare 294,400 preserved BF16 intermediates, cache
prefixes, untouched next slots, canaries and full resident model readback.
Physical layer execution is pending. The board boot ID is unchanged.

Standalone integrated synthesis estimates WNS -0.337 ns at 100 MHz in the
vector core, with 36,470 LUTs, 19,713 registers, 45 BRAM tiles and 48 DSPs.
The full routed build is running; no new bitstream has been deployed.
[Public ABI and workflow](layer-control.md).

## 2026-09-11 — complete resident layer in simulation

The PL layer controller sequences all 18 decoder stages, including the two
residuals, PL-generated Q/K RoPE, cache append/all 20 attention heads, and seven
projections using resident scales and weights. It validates scratch bounds and
per-layer position order before DMA, preserves a completed-layer prefix, and
requires a context clear after any execution failure.

Control simulation passes 4,621 commands across all layers/positions and every
stage/copy/head failure point. The real-DMA suite passes 20 commands with
126 intermediate comparisons / 434,560 exact BF16 elements. All five sequential
layer-0 reference tokens match at every stage. It also checks in-place output,
cache prefixes, memory canaries, unchanged model bytes, queue ownership,
input-norm RRESP, resident-scale RLAST and final-residual BRESP failures, and
clear/retry behavior. All 26 host tests pass.

Standalone controller synthesis, including cache/multi-head control, estimates
+6.178 ns at 100 MHz with 1,611 LUTs, 1,590 registers, three DSPs and no BRAM.
This is not a routed design or physical complete layer. Next integrate the
layer ABI and engine/MMIO arbitration, add PS fixture transport, then build,
deploy and verify the layer on Kria. [Contract](layer-controller.md).

## 2026-09-11 — resident scales and generated layer addresses

Matvec can fetch its weight scale from the low BF16 lane of an aligned model
beat before projection DMA. The existing reader is reused. Failed scalar reads
drain and stop before output writes; descriptor bounds reject non-model scale
addresses and output overlap. The public MMIO path keeps immediate scales;
the internal mode is ready for the PL layer sequencer.

Simulation passes 113 matvec DMA commands, 59 core matrices / 294 row results,
and full control regression including 67 dot packets. Actual scales from all
seven layer-0 projections are exercised. Standalone synthesis estimates
+0.670 ns at 100 MHz, 6635 LUTs, 2670 FFs, 34 BRAM tiles and two DSPs.

The common model generator also emits a layer tensor package and verifies all
540 decoder tensor offsets against a uniform per-layer layout. Shape, format,
size and address drift are rejected. All 26 host tests pass. The new matvec
mode and private sequencers are not deployed; the next task is the complete
PL layer controller and shared-engine/MMIO arbitration.
[Contract and evidence](resident-scale.md).

## 2026-09-11 — PL multi-head attention sequencing

`multihead_attention_controller` appends the current K/V token, performs all
20 grouped-query attention heads, and writes the full BF16 attention vector.
It supports in-place Q or reuse of consumed K/V source storage. Copy failure
permits retry without advancing the valid prefix; attention failure after
cache commit faults the context until an explicit clear.

Control simulation passes 4,295 commands, including every layer/position and
every copy/head failure point. The real vector-DMA/cache/attention-DMA path
passes 61 commands and compares 30 full vectors / 76,800 output elements to the
pinned trace, with preserved cache prefixes, aliasing, nonfinite/AXI faults,
exact traffic counters and reset recovery. Standalone synthesis including cache
control estimates +6.178 ns at 100 MHz, 627 LUTs, 1068 FFs and two DSPs.

This remains simulation work; Kria still runs the verified single-head
attention deployment. Next provide PL reads of resident matvec scale values
and integrate the full layer with shared-engine ownership/MMIO arbitration.
[Contract and evidence](multihead-attention.md).

## 2026-09-11 — transactional PL cache controller

`kv_cache_controller` owns per-layer valid prefixes and emits vector COPY
descriptors for all five K and five V heads. Only ten successful completed
transfers commit a position; faults leave the previous prefix usable and the
new position invalid. Lookup maps all 20 query heads to five KV heads and
returns only the requested committed prefix. Clear invalidates all metadata
without clearing DDR.

Simulation passes 9,125 metadata commands and 1,219 commands with the actual
vector DMA/queued AXI memory. It covers all layer/head/position mappings,
descriptor limits, all ten failure positions, complete DDR prefix contents,
late AXI faults, retry, clear and global reset. Standalone synthesis estimates
+6.178 ns at 100 MHz: 434 LUTs, 686 FFs, two DSPs, no BRAM. The first integrated
test exposed a testbench inline-comparison evaluation issue; explicit captured
operands preserve the exact comparison, and a deliberate bit corruption is
detected by the checker.

This module is not yet in the deployed design. Next integrate it with PL
multi-head attention and the layer sequencer, with exclusive shared-engine
ownership. [Contract and evidence](kv-cache.md). Adding the new RTL invalidates
packaging against current sources until the next full build; the existing
physical attention result remains a valid historical baseline.

## 2026-09-11 — attention deployed and prefix behavior verified

The full design passes routed 100 MHz timing (WNS +0.308 ns, WHS +0.011 ns),
using 39,168 LUTs, 24,275 FFs, 45 BRAM tiles and 45 DSPs. The completed receipt,
package and installed Kria firmware manifest match. Physical capabilities are
`0x3ff`; the board boot ID is unchanged.

All 207 attention fixtures and 14 invalid descriptors pass, including 100
full-row and 100 shortened-prefix checkpoint heads, two 4096-token cases,
in-place Q, canaries, errors, exact traffic counters and IRQ. Prefixes use only
processed tokens and match the full causal reference. Expanded simulations pass
213 head commands / 9,046 probabilities / 27,264 outputs and 245 DMA commands.

The same bitstream passes control/IRQ and 67 dot packets, 24 DDR commands,
82 scratch vector/RoPE and 18 rejected vector descriptors, 20 resident
normalization, 128 scratch matvec and 112 resident matvec fixtures. Full model
verification and a final 1,179,783,168-byte readback after all tests pass.
[Deployment evidence](results/attention-deployment-2026-09-11.json) records the
build, software, fixtures and physical results; [build notes](attention-build.md)
explain the accepted generation warnings.

The full-context head takes 19.13 ms; this is a component measurement, not a
decoder token rate. Next implement PL cache lifecycle and complete-layer
sequencing, then full-model prefill/decode. The former NEW_GOAL.md focused on those
unfinished gates. The separate five weighted-V CPU differences at context 4096
remain open; the project is not yet a complete transformer or chatbot.

## 2026-09-11 — attention control integration

Attention now has MMIO at `0x400`, capability bit 9, IRQ bit 5 and an HP3 AXI
path. Integrated XSim passes attention descriptors/IRQ/data and the existing
engines, including 67 checkpoint dot packets. The 22 existing host tests and two
new fixture-transfer tests pass. The PS C11 build passes on host and Kria.
Vivado validates the expanded block design and control-module
synthesis completes with zero critical warnings/errors. Full routed timing is
still pending; Kria still runs the verified RoPE design (`0x1ff`).

The PS attention runner and fixture packer are ready for physical testing:
107 payloads (100 checkpoint heads), 14 invalid descriptors, in-place Q,
canaries, counters and IRQ. The runner and fixtures have been transferred to
Kria, whose boot ID is unchanged. Model/DDR/vector/matvec clients also guard
against an active attention engine. See [attention DMA](attention-dma.md) for the ABI and
commands and [integration evidence](results/attention-control-2026-09-11.json).
No complete layer, KV management or chatbot is claimed.

At that historical checkpoint the broader GOAL.md objective remained active. See [`progress.md`](../progress.md)
for the engineering handoff and ordered path to a working chatbot.

The product end state is a fully working chatbot on the physical KV260. The
complete transformer inference engine must execute in FPGA programmable logic;
PS software is limited to tokenization, chat I/O, token transport, and
detokenization. Current work has not reached that product boundary.

Board control, BF16 ternary projections and reserved-DDR transfers work on
physical hardware. The BF16 vector/RMSNorm datapath now passes scratch tests on physical hardware.
Transformer inference (attention, FFN, KV cache, logits, tokenizer/chatbot)
remains unimplemented. The legacy root Vivado prototype and
`transformer_decode_WIP` were removed.

## 2026-09-11: vector timing closure and first physical tests

Attention DMA follow-up: Q/K/V reads and result writes now pass 145 queued-AXI
commands, including exact checkpoint outputs, in-place Q, protected K/V cache,
overflow/boundary rejection, read/write/RLAST faults, omitted ACK and reset.
The shared AXI memory model still passes the 67-command vector/RoPE regression.
Standalone synthesis estimates +1.137 ns at 100 MHz (10,333 LUTs, 6,661 FFs,
6.5 BRAM tiles, 27 DSPs). MMIO/IRQ, Vivado wiring and PS runner integration are
next; the deployed firmware remains the verified RoPE-enabled baseline.
See [attention DMA](attention-dma.md).

Complete attention-head follow-up: QK, causal masking, softmax and weighted V
now run as one stream pipeline. XSim passes 113 commands, 8,746 internal
probabilities and 14,464 output elements, including every captured head. Tests
cover full contexts, all Q/K/V marker faults, non-finite operands, latched
descriptors, independent stream stalls and reset across processing stages.
Standalone synthesis estimates +1.069 ns at 100 MHz (9,862 LUTs, 6,025 FFs,
6.5 BRAM tiles, 27 DSPs). DDR/control integration and physical validation are
next; no full layer or physical attention inference is claimed. See
[attention head](attention-head.md). The separate long-context weighted-V
CPU differences remain unresolved.

Weighted-V follow-up: the pipelined per-dimension FP32 accumulation engine
passes 174 commands / 99,494 cached tokens / 22,272 BF16 outputs. All 100
checkpoint heads match. The synthetic CPU comparisons match at contexts 128
and 512; five output elements still differ at 4096, explicitly reported
separately from RTL/model correctness. Tests cover marker faults, invalid
descriptors, stalls, reset, non-finite values and BF16 overflow. Standalone
synthesis estimates +2.899 ns at 100 MHz (1,533 LUTs, 512 FFs, half a BRAM tile,
two DSPs). Connect the probability and weighted-V streams next; no physical
attention deployment is claimed. See [weighted V](weighted-v.md).

Complete softmax follow-up: the row engine passes 182 rows / 103,961 outputs,
including the checkpoint, full-context decode, partial lane groups, exceptional
input handling, marker faults and reset across processing stages. Standalone
synthesis estimates +1.263 ns at 100 MHz (3,897 LUTs, 1,026 FFs, six BRAM tiles,
21 DSPs). The QK-to-softmax stream integration also passes 18 commands / 8,397
probabilities. Weighted V and DDR/multi-head sequencing remain missing; none of
these new attention blocks is physically deployed. See [softmax](softmax.md).

Softmax follow-up: the Q48 range-reduced negative exponential primitive passes
169,359 XSim inputs. All 169,154 valid sampled outputs match the FP64-derived
FP32 reference. Host normalization preserves 500 checkpoint probabilities and
94,720 probabilities across contexts 128/512/4096. Standalone synthesis estimates
+5.251 ns at 100 MHz (1,125 LUTs, 204 FFs, 21 DSPs). This is not a full softmax
engine or a physical deployment. See [softmax](softmax.md) for the numerical
scope and remaining row-buffer/reduction/division work.

QK stream follow-up: `attention_qk_engine` reuses one query across up to 4,096
streamed K heads and emits a causally masked score row. It passes 17 commands /
8,395 scores, including full-context rows, six checkpoint commands, separate
Q/K marker errors, invalid descriptors, latched commands, stalls, and reset
during Q loading, K loading, dot execution and blocked output. Standalone
synthesis estimates +2.068 ns at 100 MHz using 4,407 LUTs, 4,486 FFs and four
DSPs. This is stream-level evidence; DDR cache addressing, multi-head sequencing,
softmax and weighted V are still missing. Evidence:
[`attention-qk-2026-09-11.json`](results/attention-qk-2026-09-11.json).

Attention score follow-up: `bf16_attention_score` now passes 1,540 simulated
heads / 197,120 input pairs, including all 500 checkpoint QK combinations.
Both raw BF16 dot and scaled score match the pinned CPU matmul for those
checkpoint pairs. Tests also cover finite random/special inputs, separate
early/missing markers, stalls, sustained one-pair-per-two-cycle acceptance, and
reset during partial/blocked work. Standalone synthesis estimates +1.872 ns at
100 MHz using 2,052 LUTs, 249 FFs, and four DSPs. This is not a DDR-integrated
or physically deployed attention engine. See [attention score](attention-score.md).

R&D resumed: RoPE firmware now passes full routed timing (WNS +0.128 ns,
WHS +0.011 ns, 100 MHz), validated packaging, and physical deployment with
capabilities `0x1ff`. Control/IRQ and 67 dot packets pass, as do all 82 scratch
vector fixtures and 24 DDR commands. The first RoPE fixture exposed an invalid
benchmark assumption that cycles must exceed element count; RoPE processes
pairs. The corrected check retains the output-beat lower bound and diagnostics,
and every reference element, canary, interrupt, and DMA count passes.
The board rebooted; full model reload/readback, all 20 resident normalization,
128 scratch matvec, and 112 resident matvec fixtures now pass. Live no-map DDR
reservation is verified. Six additional RoPE descriptor-limit cases pass,
bringing rejected descriptors to 18. Final independent model-integrity
verification passes for all 1,179,783,168 bytes after these regressions.
Current deployment receipts are under `docs/results/rope-*-2026-09-11.json`.
Earlier build-running statements below are historical.

Attention follow-up: the host candidate now sums softmax exponentials through
16 interleaved FP32 accumulators and an explicit reduction tree, using
`tools.numerical.lane_sum`. Four focused tests pass, including long and partial
rows, and the five-token checkpoint trace still matches exactly. The repeated
decode audit now matches all probabilities at 128/512/4096 and all outputs at
128/512. Five weighted-V outputs still differ at 4096; the audit intentionally
remains failing. This improves the numerical candidate without claiming hardware
softmax or universal CPU equivalence. Current evidence:
[`attention-lane-sum-2026-09-11.json`](results/attention-lane-sum-2026-09-11.json).
The earlier serial audit below is preserved as historical evidence.

While the full RoPE build runs, a longer-context attention audit found a gap in
the serial host candidate. Synthetic decode matches at context 128. At 512,
two probabilities and 16 outputs differ from the pinned CPU backend; at 4096,
14 probabilities and 31 outputs differ. QK dots and scaled logits match in all
three cases. With reference probabilities, serial weighted-V still differs in
five elements at 4096. `tools.audit_attention_decode` records the deterministic
breakdown and intentionally exits nonzero. This is an unresolved numerical
issue for attention implementation, not a RoPE failure or a completed long-
context verification. Evidence:
[`attention-decode-audit-2026-09-11.json`](results/attention-decode-audit-2026-09-11.json).

RoPE DMA/control integration now passes simulation: operation 5 uses the HP2
vector path, position is latched from `0x340`, and capability bit 8 advertises
the feature. Eighty-three DMA commands pass, including checkpoint rotations,
exact in-place results, position/head bounds, partial-overlap rejection, AXI
faults, and the existing vector regressions. The integrated AXI-Lite test checks
position readback/strobes, changing position while busy, position-one output,
counters, rejection and IRQs; all 67 dot packets / 9,425 beats still pass.
Evidence: [`rope-dma-2026-09-11.json`](results/rope-dma-2026-09-11.json).

A full build is running from these sources; preserve its live process and
inspect `build/rope-control-build.console.log`. Its routed timing is not yet
known. PS `vector_bench` now accepts position-bearing RoPE fixtures and checks
capability bit 8; compilation with warnings as errors passes. Generated hardware
fixtures total 82 commands / 260,168 elements, including 12 RoPE cases at
positions 0–4 and 4095. They have not run on physical RoPE hardware yet. The
currently deployed `0xff` firmware remains the verified vector baseline.

Combined RoPE head engine: `rtl/rope_head_engine.sv` accepts 1–25 contiguous
128-element heads through a 128-bit stream, computes coefficients in PL,
caches them by position, and rotates each head with the pipelined pair unit.
Twenty-one commands pass (2,880 beats / 23,040 elements), covering checkpoint
Q/K heads, high context positions, repeated-position cache hits, invalid
descriptors, input-last errors, non-finite results, and backpressure. Three
additional recovery commands verify reset during coefficient generation,
rotation, and blocked output. NaN payloads follow the canonical project
encoding; finite values and infinities match the upstream bits.
Standalone synthesis estimates WNS +3.149 ns at 100 MHz, 7,947 LUTs, 4,796 FFs,
one RAMB18 and 10 DSPs. DMA/control integration, routed timing and physical
RoPE tests remain pending. Evidence:
[`rope-head-2026-09-11.json`](results/rope-head-2026-09-11.json).

RoPE coefficient generation: `rtl/rope_coefficients.sv` now computes the BF16
sine/cosine pair from position and half-head dimension using FP32 angle
multiplication, ten range-reduction steps, and forty Q40 CORDIC iterations.
It stores only 64 static model frequencies and 40 arctangent constants, with no
per-position host table. XSim exhaustively matches all 524,288 coefficient
values against the pinned upstream model, including backpressure and reset
during computation and with output blocked. The constants regeneration check
also passes. Standalone synthesis estimates +3.597 ns slack at 100 MHz, 2,500
LUTs, 270 FFs, one RAMB18, and two DSPs. Integration, routed timing and physical
coefficient testing remain to be done. Evidence:
[`rope-coefficients-2026-09-11.json`](results/rope-coefficients-2026-09-11.json).

Next-layer implementation: `rtl/bf16_rope_pair.sv` implements half-split RoPE
with four pipeline stages, separate BF16 product/add rounding, ready/valid
backpressure, last markers, and non-finite output reporting. XSim passes 28,000
pairs (20,000 synthetic bit patterns and 8,000 checkpoint pairs), output-stall
stability, and reset with work in flight. Standalone synthesis uses 4,076 LUTs,
342 FFs, and 8 DSPs, with estimated WNS +3.149 ns at 100 MHz. This is not routed
timing or physical evidence. The block needs a hardware coefficient generator
and DDR/layer integration before deployment. See
[`rope-pair-2026-09-11.json`](results/rope-pair-2026-09-11.json).

The new RTL is not part of the currently deployed build receipt. A future
package must come from a fresh full build; retain the deployed build's recorded
hashes as historical physical evidence.

The completed Vivado build passes 100 MHz timing: WNS +0.137 ns, WHS +0.010 ns,
19,595 LUTs, 11,279 FFs, 38 BRAM tiles, and 8 DSPs. Package source/artifact
hash validation passes. Kria activated the firmware as `/dev/uio4`, reports
capabilities `0xff`, and passes 1,024 MMIO round trips, IRQ delivery, measured
100.002 MHz fabric clock, and 67 dot packets / 9,425 beats.

All 70 scratch DDR vector fixtures pass, including checkpoint normalization,
ReLU², gate multiplication, residuals, in-place operations, canaries, and
non-finite results. Hardware testing caught a PS benchmark mapping error:
fixture core errors need three shifts to reach MMIO status (one DMA descriptor
bit plus busy/done), not two. Fixed that mapping and scratch operand reporting;
rebuilt on host and Kria with warnings as errors, then reran all 70 successfully.
RMSNorm runs at about 31.3–31.7 Melements/s for model dimensions; ReLU² at about
87 Melements/s. These are vector kernel rates, not chatbot tokens/s.

Follow-up: the full model load and 1,179,783,168-byte readback pass on boot
`1de761f4-cb4f-45a5-9cf2-4304ccc5415a` (99.270 s copy, 76.730 s readback).
The vector benchmark now rejects 12 malformed descriptors before any DMA;
all 70 valid fixtures then pass again. All 24 DDR checks pass, with about
1.506 GB/s reads and 1.347 GB/s writes. Evidence is in
[`vector-regression-2026-09-11.json`](results/vector-regression-2026-09-11.json).
The PS model loader and vector benchmark now check all three DMA engines for
abandoned busy commands; host/board compilation passes. The normal idle path
is exercised on hardware; an abandoned-busy condition was not injected.

All 20 resident normalization fixtures now pass, with all 12 descriptor
rejections and a full model comparison before execution. The final file hash
also passes; see [`vector-resident-2026-09-11.json`](results/vector-resident-2026-09-11.json).
All 128 scratch and 112 resident matvec fixtures pass on this vector-enabled
firmware, including the resident test's final image-hash check. Evidence:
[`matvec-resident-vector-2026-09-11.json`](results/matvec-resident-vector-2026-09-11.json).
The final independent model-integrity check passes: all 1,179,783,168 DDR bytes
match after vector and matvec tests (40.121 s readback), and all 542 tensor/file
hashes pass. See [`model-after-vector-2026-09-11.json`](results/model-after-vector-2026-09-11.json). See [`matvec-vector-regression-2026-09-11.json`](results/matvec-vector-regression-2026-09-11.json).

The next-layer arithmetic audit independently reconstructs all 500 attention
probabilities and 12,800 weighted-V output elements from the five-token trace
with zero BF16 mismatches. Two focused tests pass against analytic causal/group
mapping and pinned upstream prefill/decode functions. RoPE coefficients and exp
are still host reference operations; attention RTL remains to be implemented.
Earlier status entries below are historical and superseded by this result.

## 2026-09-10: health check after vector-engine handoff

Follow-up implementation: `tools/control_build.py` now snapshots build inputs
before project creation and records artifact hashes after the batch timing gate
and XSA export succeed. Packaging validates that receipt before copying any
artifacts and uses its source hashes, including all vector/FP32 RTL. Three new
tests cover missing/interrupted receipts, changed inputs, replaced artifacts,
and newly added RTL. Existing unreceipted outputs are rejected. Vector timing
closure and physical verification remain pending.

Timing follow-up: the old worst path crosses 35 logic levels (26 carry stages)
from the vector square partial exponent to its rounded result. FP32 rounding
now uses guard/sticky tests instead of a wide shifted-mask subtraction and
comparison, with bounded 13-bit exponent arithmetic. XSim passes 1,603,601 FP32
cases, 221 vector-core commands (42,041 result beats), 60 vector-DMA commands,
and integrated AXI-Lite/IRQ/DDR/matvec/vector control tests. Full implementation
is being measured; these simulation passes do not establish timing closure.
The build receipt hooks now explicitly use the project virtualenv because
Vivado's bundled Python fails to load when its library environment is cleared.

Board-test preparation found that the vector fixture header's resident-tensor
flag incorrectly made scratch-mode normalization tests require resident mode.
`vector_bench` now uses the embedded operand in scratch mode and the verified
model operand in resident mode. The PS build passes; physical validation awaits
the new firmware. The board has rebooted (boot ID
`5e9c5204-a1d8-49a1-a8a5-b256b036685e`): its no-map reservation is valid and its
model file passes all 542 tensor hashes, but no bitnet-control UIO device is
present yet. Deploy firmware before reloading the resident model.

- The vector/RMSNorm work is productive: 15 host Python tests pass, PS programs
  compile with `-Wall -Wextra -Werror`, and XSim passes 181 vector-core commands
  plus 48 vector-DMA commands covering reference arithmetic, in-place writes,
  bounds, faults, and reset.
- `scripts/create_control_project.tcl` successfully regenerates the live
  `build/control/project/bitnet_control.xpr` and block design with HPM0 control,
  HP0 DDR, HP1 matvec, and HP2 vector paths. The generated project is ignored;
  the Tcl files are the source of truth.
- The vector-enabled routed implementation is not timing-closed: the current
  report has WNS `-2.717 ns`, TNS `-73.986 ns`, and 122 failing setup endpoints.
  The old `build/control/timing.rpt` still reports the pre-vector WNS `+0.794 ns`
  design and must not be used to package the vector bitstream.
- No vector bitstream has been deployed to the KV260 and no physical vector
  result receipt exists. Timing closure, packaging provenance, and physical
  vector validation are the next gates.
- Project generation emits avoidable critical warnings for read-only AXI
  properties, HP user-width mismatches, and the deprecated `xlconcat` IP. Track
  their resolution as project hygiene work before using this design as the
  stable integration baseline.

See the [current RC3 plan](../PERF_GOALPLANsep25.md) and
[`progress.md`](../progress.md) for the concise handoff.

## 2026-09-10: resident model loading and physical projections

- Added standard-library model manifest/image validation and a C loader using
  generated model geometry, live reservation checks, the shared UIO lock and
  aligned Device-memory access. The image magic stays invalid until complete
  body readback succeeds. Result receipts include image hashes and boot IDs;
  they are not reused as memory-validity tokens.
- Regenerated the packed manifest after validation caught stale reference-source
  metadata. The image hash is unchanged, and independent comparison confirms
  all 542 tensors still match the pinned original checkpoint.
- Loaded all 1,179,783,168 image bytes into reserved DDR. Copying took 75.288 s;
  complete readback took 64.339 s. These are initialization costs, distinct from
  PL bandwidth and projection execution time.
- Added a resident benchmark path that verifies the whole image under the UIO
  lock, compares fixture weights with resident tensors, reads resident BF16
  scales and programs PL with manifest-derived weight addresses. No fixture
  weight copy to scratch occurs on this path.
- All 112 resident projections pass: 364,544 outputs, including 113,920 final
  BF16 outputs from original BF16 inputs. BF16 execution sustains 5.419–5.963
  Gterms/s at 100 MHz with zero compute stalls. All 128 scratch fixtures, 24 DDR
  commands and 67 dot packets/9425 beats also pass with the updated PS software.
- A separate read-only comparison after those regressions verifies every model
  byte again in 33.990 s, confirming the resident image was preserved.
- Eleven Python tests and the full-size C memory test pass. Negative cases
  cover provenance/layout/hash failures, invalid headers, chunk-boundary and
  final-word corruption, and deferred header publication.
- Extended the layer oracle to capture normalization and activation inputs;
  all 199 existing arrays remain bit-identical in a regenerated trace. RMSNorm
  and full-layer hardware remain the next arithmetic milestone.

See [resident model loading](resident-model.md) and the
[physical result record](results/resident-model-2026-09-10.json).

## 2026-09-10: complete BF16-input projections in PL

- Implemented vector absmax, the FP32 floor/reciprocal/multiply scale, FP32
  activation multiplication and nearest-even quantization. Compact ROMs preserve
  BF16 dequantization rounding and produce exact shared int16 coefficients.
  The scale/dequantization table audit covers all 32,640 finite absmax encodings
  and 4,177,920 reconstructed values without a mismatch.
- Added a cached vector quantizer to matrix DMA. Format bit 2 selects BF16 input;
  the output scaler automatically uses its shared exponent. Capability bit 6
  and error bit 8 expose support and invalid-input failures. No intermediate
  activation array is written to DDR.
- Passed 32,768 parameter cases, 2,319,576 scalar cases, 54 vector cases, 52 core
  matrices and 66 DMA commands. Control simulation exercises all eight format
  combinations, deliberate wrong manual scales, descriptor latching and reset.
- Corrected a synthesis inference failure that initially mapped the activation
  cache into about 110,000 flip-flops. It now uses four block RAM primitives;
  the board build rejects failed requested-RAM inference before implementation.
- Routed and deployed at 100 MHz: WNS +0.794 ns, WHS +0.011 ns; 11,520 LUTs,
  7,766 FFs, 34 BRAM tiles, two DSPs and zero unconstrained internal endpoints.
- All 128 physical fixtures pass, verifying 364,616 outputs. This includes
  113,920 reference BF16 outputs using the original BF16 inputs, with complete
  activation quantization and projection in PL. These sustain 5.422–5.963
  Gterms/s with zero compute stalls. Tiny, zero, floor-boundary, large and
  nonfinite inputs also pass their expected-result/error checks.
- The same firmware passes 1024 MMIO round trips, 67 dot packets/9425 beats and
  24 DDR regression commands. Measured PL clock is 100.004 MHz; large DDR reads
  and writes remain at 1.506 and 1.347 GB/s. The live no-map reservation was
  reverified after a board reboot.
- At this earlier milestone the full model image and manifest had been transferred
  to board storage and verified by SHA-256, but resident DDR loading was still
  pending. The later resident-model milestone above supersedes that state;
  normalization, complete transformer layers and inference remain unimplemented.

See the [activation quantizer](activation-quantizer.md),
[matrix interface](matvec-bringup.md), and
[physical result record](results/activation-quantization-2026-09-10.json).

## 2026-09-09: BF16 output scaling in PL

- Added an elastic four-stage pipeline preserving int32-to-FP32 rounding,
  binary exponent scaling, BF16 linear rounding and BF16 weight multiplication.
  Signed zero, gradual underflow and canonical NaNs are supported; nonfinite
  operands/results set a command error.
- DMA now optionally packs eight BF16 results per DDR beat. Format bit 1 and
  scaling register `0x240` are latched with each command. Capability bit 5
  advertises this extension; existing integer modes retain their behavior.
- Passed 502,269 output-scaling cases and 1,707,328 BF16 multiplication pairs,
  including all 113,920 reference projection outputs and full-pipeline reset.
  Matrix/core and DMA simulations pass 43 and 56 cases respectively; AXI-Lite
  exercises all four input/output format combinations.
- Routed and deployed at 100 MHz: WNS +1.369 ns, WHS +0.010 ns; 9989 LUTs,
  7348 FFs, 14.5 BRAM tiles, one DSP and zero unconstrained internal endpoints.
- All 250,666 physical outputs match across 87 fixtures, including 113,920
  final BF16 reference values. BF16 projections sustain 5.929–6.015 Gterms/s
  with zero compute stalls. Dedicated physical cases pass for subnormals,
  negative zero, overflow, the FP32 integer-rounding tie, and combined trit/NaN
  errors.
- Coefficients and shared exponents are still prepared on the host. PL input
  quantization and a complete transformer layer remain unimplemented.
- The same firmware passes 1024 MMIO round trips, all 67 dot packets/9425 beats,
  and 24 DDR regression commands. The measured clock is 100.003 MHz; large DDR
  transfers remain at 1.506 GB/s read and 1.347 GB/s write.

See the [output arithmetic contract](numerical-contract.md),
[matrix interface](matvec-bringup.md), and
[physical result record](results/projection-scale-2026-09-09.json).

## 2026-09-09: physical int16 matrix computation

- Extended the DDR matrix engine with a latched int16 coefficient mode. Int8
  inputs sign-extend into the same wider cache and dot-product core. Activation
  buffer bounds and overlap checks account for the selected element size.
- Added capability bit 4 and format register `0x23c`; reset preserves int8 mode.
  Existing control/register ABI remains 1.
- Passed 34 core matrix cases and 47 DMA commands, plus both formats through
  AXI-Lite, including mode changes, byte strobes, buffer boundaries, extreme
  values, response errors, backpressure and reset.
- Routed and deployed at 100 MHz: WNS +2.109 ns, WHS +0.011 ns, zero unconstrained
  internal endpoints; 8466 LUTs, 7150 FFs, 14.5 BRAM tiles and one DSP.
- All 136,719 physical result rows match independent references across 47
  fixtures. This includes 113,920 int16 sums from all seven projections in the
  five-token BF16 layer trace. These projections sustain 5.926–6.015 Gterms/s
  with zero compute stalls.
- The same firmware passes 1024 MMIO round trips and 67 dot packets/9425 beats;
  measured PL clock is 100.003 MHz. All 24 DDR regression commands pass, with
  large-transfer rates of 1.506 GB/s read and 1.347 GB/s write.
  Host code still supplies coefficients and
  computes BF16 scaling. Full BF16 projections in PL remain unimplemented.

See [matrix bring-up](matvec-bringup.md) and the
[physical result record](results/matvec-int16-2026-09-09.json).

## 2026-09-09: BF16 reference and shared-exponent conversion

- Established a hash-pinned, CPU PyTorch 2.8.0 reference using original decoder
  layer numerical bodies and actual checkpoint tensors. Captured BF16 layer
  intermediates and independent integer projection candidates.
- Confirmed that activation dequantization rounds to BF16 before the ternary
  dot. Int8 accumulation with later scaling differs in 35,869 of 113,920 output
  values for the five-token layer-0 case.
- Represented those dequantized values exactly with int16 coefficients and a
  common binary exponent. All 113,920 projection outputs match bitwise, both
  with eager and compiled reference quantization. A separate single-token run
  also matches all 22,784 projection outputs.
- Passed nine Python tests and 655,360 RTL converter cases, including stalls,
  invalid values and reset. The registered converter fixture routes at 200 MHz:
  WNS +2.654 ns, WHS +0.046 ns, 42 LUTs and 64 FFs including fixture registers.
- The converter is not integrated into the deployed int8 matrix engine. PL
  quantization/scaling and a hardware layer comparison remain to be implemented.

See the [numerical contract](numerical-contract.md) for reproduction, the precise
scope of numerical equivalence, and the recorded results.

## 2026-09-08: checkpoint matrix-vector computation

- Added a 64-lane core with a synchronous activation cache, elastic weight/cache
  staging and row-result stream. It reuses each int8 vector across all matrix
  rows and consumes the full 128-bit packed-weight beat every cycle when ready.
- Added DDR activation/matrix fetching and int32 result writing, including
  partial-output padding, buffer bounds/overlap validation, sticky errors,
  counters and completion after all AXI responses.
- Passed 17 core matrix cases, 28 DMA commands and AXI-Lite integration tests.
  Coverage includes source packing planes, 6912-column accumulation, -128,
  invalid trits, stalls, row boundaries, padding/canaries, bad descriptors,
  response errors and reset recovery.
- Connected matrix DMA to HP1 and retained the diagnostic on HP0. Both masters
  map the generated reservation and use 128-bit data/eight outstanding bursts.
- Routed at 100 MHz: WNS +2.823 ns, WHS +0.011 ns, zero TNS/THS and zero
  unconstrained internal endpoints; 7634 LUTs, 6605 FFs, 7.5 BRAM tiles, one DSP.
- Deployed and verified every row in all seven complete layer-0 checkpoint
  matrices plus two edge fixtures: 22,790 rows match independent int32 references
  computed from original HF packing. Full matrices sustain 5.966–6.018 Gterms/s
  with zero compute backpressure. The PS loads fixtures into reserved scratch;
  loading the full resident model image remains to be implemented.
- Shared the live reservation validator and Device-memory mapper between PS
  applications. The 24-command DDR regression passes on the matrix firmware.
- The same firmware passes 1024 MMIO round trips and all 67 arithmetic packets
  (9425 beats); the measured PL clock is 100.005 MHz.

See [matrix bring-up](matvec-bringup.md) and the
[physical result record](results/matvec-2026-09-08.json). Next work is the BF16
numerical reference, activation quantization and scale application, followed by
normalization and complete layer computation. Integer sums alone do not implement
the model's floating-point projection behavior.

## 2026-09-08: physical DDR transfers

- Added reusable 40-bit-address, 128-bit-data AXI read/write streams. Passed 81
  queued-memory command cases across burst/outstanding geometries 16/8, 1/2,
  and 256/16, including stalls, errors, boundary splits and fabric reset.
- Integrated a bounded DDR pattern/checksum engine with AXI-Lite registers and
  sticky IRQ completion. Integration simulation passes data, canaries, invalid
  commands, busy rejection, latched arguments and error propagation, alongside
  all 67 real-checkpoint/arithmetic packets.
- Connected HP0, mapped exactly the 2 GiB reservation, and generated PL/PS/Tcl
  addresses from the board and model contracts. A missing high-DDR segment in
  the initial build caused a reported decode error on hardware. The corrected
  build models the SOM's actual DDR capacity, enables high addressing, checks
  the mapped segment and explicitly advertises eight outstanding requests.
- Added a repository-owned 10 ns clock constraint to match physical PL0. Routed
  at 100 MHz with WNS +4.864 ns, WHS +0.019 ns, zero TNS/THS, zero unconstrained
  internal endpoints, 3766 LUTs, 3603 FFs and no BRAM/DSP.
- Deployed on physical KV260. All 24 DDR diagnostic commands pass: independent
  CPU-to-PL and PL-to-CPU pattern checks, checksum comparisons, deliberate data
  corruption, canaries, and rejected out-of-range/unaligned/empty commands.
- For 16769024-byte transfers, measured 1505.84 MB/s reads and 1347.34 MB/s
  writes at 100 MHz, using PL counters. The corresponding single-port maxima
  are 1600 MB/s; this baseline is not transformer inference throughput.
- On the same firmware, passed 1024 MMIO round trips, measured 100.015 MHz,
  received interrupts, and matched all 67 packets / 9425 arithmetic beats.

Commands and semantics: [DDR bring-up](ddr-bringup.md). Artifact/source hashes,
timing and every measured command are tracked in
[the DDR result record](results/ddr-2026-09-08.json).

Checkpoint matrix streaming is now verified above. BF16 numerical reference and
scaling remain next steps toward full-layer verification. Higher clocks and
parallel compute streams remain performance work.

## 2026-09-08: reserved DDR and physical PS/PL control

Implemented and verified since the model checkpoint:

- Generated a boot-time `no-map` reservation for `[0x800000000, 0x880000000)`
  from the installed FIT. Validation proves no unrelated DT changes. Installed
  the override with a backup and rebooted the physical board. Live DT and
  privileged `/proc/iomem` confirm exclusion from Linux allocation.
- Built a new PS/PL design entirely from repository-owned Tcl and SV sources.
  A generated Verilog wrapper connects the control block through SmartConnect.
  Added `--no-project` to the existing wrapper generator for this Tcl workflow.
- Passed AXI-Lite address/data ordering, response backpressure, byte strobe,
  invalid access, reset, interrupt, and arithmetic integration tests in XSim.
- Routed the complete control design with a requested 100 MHz: 1267 LUTs, 1282 FFs, no
  BRAM/DSP, WNS +5.276 ns, WHS +0.023 ns, TNS/THS zero.
  Later review found the generated PS constraint was actually 10.312 ns; those
  historical slack numbers are at 96.974 MHz. DDR builds correct the timing
  assumption to the measured 100 MHz with a repository-owned 10 ns XDC.
- Packaged `.bit.bin` + `.dtbo` + `shell.json`, verified hashes, and loaded the
  design using the board's `xmutil`/DFX manager. UIO appeared at `0xa4000000`.
- On physical PL, passed 1024 MMIO round trips, measured 100.004 MHz, received
  UIO interrupts, and matched all 67 packets / 9425 beats, including 28 actual
  checkpoint rows. The diagnostic MMIO arithmetic run took 0.029153 seconds;
  this is not transformer throughput.
- Added the C UIO smoke application and host commands for transfer, deployment,
  testing, and reservation verification. Five model/memory tests and five
  wrapper tests pass.

Hardware bring-up caught a PS/PL width mismatch that simulation of the 32-bit
peripheral alone could not expose. The final design uses the running PS's 128-bit
HPM0 interface and converts it to 32-bit AXI-Lite in SmartConnect. No PS init
script or global PS register reset is executed during deployment.

Evidence and commands: [board bring-up](board-bringup.md),
[control bring-up](control-bringup.md), `build/control/timing.rpt`,
`build/control/utilization.rpt`, `build/board/control-smoke.txt`, and
`build/board/iomem-reserved.txt`.

At that milestone, still required: PL DDR read/write engines and bandwidth
measurements (now verified above), model loading, floating-point/scaling primitives, full-layer reference comparison,
all transformer operations and sequencing, correct context/KV lifecycle,
prefill/decode, LM head, tokenizer/chatbot, and full inference benchmarks.

## Initial model/arithmetic verification

Verified:

- Downloaded the pinned 1178623988-byte Microsoft checkpoint and verified its
  SHA-256 against the upstream LFS object ID.
- Validated every checkpoint tensor's shape, dtype, payload size, and offset.
- Packed all 542 tensors into a relocatable image. Independent full verification
  proves each BF16 tensor and every ternary row/column agrees with the checkpoint.
- Four model-contract tests pass; four existing wrapper-generator tests pass.
- XSim passes 67 arithmetic packets / 9425 beats, including 28 real checkpoint
  rows, all scalar ternary codes, signed extremes, 6912-term accumulation,
  backpressure, invalid-code propagation, and reset of partial/pending results.
- Vivado 2025.2 synthesized and routed the 16-lane primitive for
  `xck26-sfvc784-2LV-c`: 323 LUTs, 83 FFs, zero DSP/BRAM. Target 200 MHz; routed
  WNS +0.558 ns, WHS +0.025 ns, TNS/THS zero. The timing fixture adds 199 boundary
  FFs, for 282 FFs total. All DUT paths, including reset and ready, are timed
  between real registers. Only the fixture's external ports are false-pathed;
  there are zero unconstrained internal endpoints. The assumed OOC clock source
  is BUFGCE_X0Y0. This is a primitive feasibility result, not integrated system
  timing signoff. Reports: `build/synth_dot/`. The timing fixture is not a
  functional stream adapter and must not be used for deployment.
- SSH and sudo access verified; live board/software/DDR inventory collected.

Current implementation boundaries:

- `rtl/ternary_dot.sv` performs integer dot products only. Activation scaling,
  BF16 projection behavior in PL, and a hardware layer numerical comparison
  remain unimplemented. The CPU layer oracle is now available.
- The model packer emits metadata for a future loader/controller; those consumers
  are not implemented. The layout's scratch area is reserved but not subdivided.
- Legacy Vivado sources and WIP transformer are prototypes, not a working
  implementation of the pinned model. The new control/arithmetic RTL is connected
  to PS and deployed. A DDR datapath has since been added; the transformer
  sequencer remains unimplemented.

## Next milestones and completion gates

1. Implement RMSNorm and connect the verified BF16 projection path toward a
   complete layer using resident tensor addresses. Preserve and compare every
   normalization and projection intermediate with the pinned layer reference.
2. Extend the measured single-HP baseline with compute overlap and parallel
   streams, choosing datapath width and clock from actual timing/bandwidth evidence.
3. Use the numerical reference and actual checkpoint vectors to implement
   RMSNorm, remaining BF16 operations, RoPE, attention, softmax, residuals,
   and the exact FFN. Verify a full layer's intermediates.
4. Implement shared embedding/LM head, GQA KV addressing, full
   layer sequencing, prefill, decode, argmax, and context lifecycle. Track append,
   processing, prompt boundary, output consumption, and KV validity separately.
5. Integrate PS tokenization/chat template, MMIO/interrupt driver, output tokens,
   chatbot, and benchmark mode. Verify inference numerics on physical hardware.
6. Close full-design timing, report resources and measured DDR/compute stalls,
   prefill/decode rates, TTFT, context scaling, and power where practical.
7. Audit the then-current goal deliverables from a fresh checkout, including build,
   deployment, model reconstruction, numerical verification, demo, and benchmark.

Historical initial-worktree note: the old changes included `GOAL.txt` deleted, `GOAL.md` untracked, and
the local SSH skill untracked. The implementation does not rewrite the user's
goal text or the nested WIP repository.

Physical scratch vector evidence: [`vector-scratch-2026-09-11.json`](results/vector-scratch-2026-09-11.json), including build hashes, timing, and all 70 fixture measurements.
