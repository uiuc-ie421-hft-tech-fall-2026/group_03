# Performance measurements and remaining instrumentation

Correctness remains the first gate. The SLEEF deployment now passes the prepared
physical attention fixtures, priority isolated layers and autonomous-generation
checks. Its fresh 8/32/128-token histories pass the independent CPU audit; historical throughput
on the older failing history is not an accepted product performance result.

## Existing physical attention counters

`tools/attention_profile.py` checks the physical result's completion, boot ID,
clock, transfer geometry and counter ranges. It excludes expected-error fixtures
and reports each successful command separately. It does not merge different
causal positions or infer a compute/memory bottleneck.

```bash
.venv/bin/python -m tools.attention_profile build/sleef_validation/attention-results.json --output build/sleef_validation/attention-profile.json
```

Applied to the archived weighted-V physical run, it profiles 224 successful
commands and excludes three non-finite error fixtures. Two 4096-token cases:

| Causal position | Accelerator duration | Read bytes | Read MB/s | Accepted read cycles / command cycles | Outstanding reads without RVALID / command cycles |
| --- | --- | --- | --- | --- | --- |
| 4095 | 19.77767 ms | 2,097,408 | 106.05 | 6.628% | 0.419% |
| 0 | 18.16020 ms | 2,097,408 | 115.49 | 7.218% | 0.456% |

Each case writes 256 bytes. MB/s uses decimal megabytes and **whole accelerator
command duration**, not active burst duration or PS wall time. A transfer is one
accepted 128-bit AXI beat (16 bytes); read and write directions can overlap.
The reader increments `memory_wait` when it has outstanding requests but RVALID
is low. It does not establish how long arithmetic waits for memory, nor does
its complement establish compute utilization. Causal masking affects arithmetic
work while these two cases transfer the same bytes.

[Derived report and source hash](results/attention-counter-analysis-2026-09-12/weighted-v-profile.json)
bind the [original physical input](results/weighted-v-fix-2026-09-12/attention-results.json).
No new physical run was performed for this report.

## SLEEF physical attention measurements

The new run profiles 364 successful commands and excludes three expected errors.
At 4096 tokens and causal position 4095, one head takes **20.33058 ms**, transfers
2,097,408 read bytes and averages **103.17 MB/s** over the complete command.
Accepted read beats occupy 6.448% of command cycles; outstanding reads without
RVALID occupy 0.407%. At position zero, the same transfer volume takes 18.16026 ms.
These are isolated-head measurements, not full-model throughput or DRAM limits.
[Source-bound derived report](results/sleef-physical-2026-09-12/attention-profile.json).

## Fresh SLEEF context baseline

Two repeats each at 8/32/128 prompt tokens produce identical output IDs. Mean
continuation rates are 1.551/1.397/0.999 tokens/s; first-token times are
3.387/14.011/73.601 seconds. The former failure at position 133 now emits 578,
matching the earlier CPU trace. The fresh independent audit passes all 27
choices through position 135; this proves these histories, not all contexts. These are baseline measurements, not a near-DDR-limit claim.
[Physical profile](results/sleef-physical-2026-09-12/context-profile.json) and
[repeat means](results/sleef-physical-2026-09-12/context-summary.json).

## Longer-context gate and timing triage

The first 512-token run takes 585.623 seconds to first token and measures
0.46647 continuation tokens/s. Its nine choices pass the independent CPU and
exact-head audit through position 519. Both repeats now complete with identical histories and essentially identical
timing; subsequent full model readback passes. [First-history evidence](results/sleef-physical-2026-09-12/long-context-first/reference/results.json)
binds the unchanged CPU reference and the completed history extracted from an
explicitly incomplete benchmark snapshot.

Existing physical layer counters provide another measured view. Summing the
30 independently executed layers gives 0.384677 s at position 0, 0.406503 s at
position 7, 0.477747 s at position 31 and 0.762818 s at position 127.
[Per-position sums and raw-result hashes](results/sleef-physical-2026-09-12/layer-timing-summary.json).
These are isolated CPU-input layer commands, excluding embeddings, final norm,
head and autonomous scheduling; they must not be relabeled as token latency.

The next profiling target is the context-dependent layer work. RTL inspection
shows QK accepts one element every two cycles, while weighted-V issues one
output dimension per cycle. Their exact rounding and accumulation orders must
survive any parallelization. Measure their phase costs before choosing how to
spend the remaining FPGA resources; these observations alone do not establish
physical compute utilization or attainable speedup. Retain the generation-wide
counter and utilization requirements below.

## Attention phase profiling and first optimization target

The instrumented existing head regression passes all 373 commands, 21,106
probabilities and 47,744 output elements, retaining descriptor, stall and reset
checks. It also asserts exactly 128 weighted-V issue cycles per cached token.
[Simulation receipt](results/attention-phase-2026-09-12/results.json) and
[per-command cycle observations](results/attention-phase-2026-09-12/phase-profile.jsonl).

For 4096 tokens at causal position 4095, the active-driver window is 2,060,719
cycles. The final QK score transfers at cycle 1,161,630 (56.4% of that window),
and the first probability transfers at cycle 1,403,304. Weighted-V issues on
524,288 cycles. Randomized stream stalls are included; counters overlap and
are not physical engine utilization. The corresponding physical command took
2,033,058 cycles, under different transport conditions.

Start with QK throughput. The current dot pipeline accepts one pair every two
cycles. Investigate interleaving two independent cached-key dot products through
the existing arithmetic pipeline, preserving each dot's adjacent-pair order,
FP32 product/sum rounding and BF16 score boundary. This could fill otherwise
unused pipeline slots without reassociating one dot. Validate odd-length tails,
causal masks, backpressure, nonfinite inputs and resets; compare every existing
score, probability and head output before integration. Synthesis/route and
physical correctness/performance must validate any claimed improvement.

## Matched physical comparisons

`tools.attention_profile --baseline BASELINE_RESULTS` adds per-fixture before/after
latencies and speed ratios to the normal report. It requires identical fixture
and reference manifest hashes, ordered fixture identities, geometry, placement
and error outcomes. Each cycle count is converted using its recorded clock;
a lower cycle count at a lower frequency can still be slower. Expected-error
fixtures remain excluded, and no average over unlike contexts is produced.
Preserve both package/boot receipts alongside the hash-bound comparison.
See the [QK runbook](qk-interleaved.md) for the ready-to-run command.

## Current visibility and missing measurements

| Engine | Existing public counters | Limitation during full generation |
| --- | --- | --- |
| Matvec | `0x224` cycles; `0x228/0x22c` read/write beats; `0x230` read wait; `0x234` weight-stream backpressure | Reset per engine command; the final snapshot is not a layer or token aggregate. |
| Vector/RoPE | `0x328` cycles; `0x32c/0x330` read/write beats; `0x334` read wait | Reset per command; no public compute-active breakdown. |
| Attention | `0x430` cycles; `0x434/0x438` read/write beats; `0x43c` read wait | Last head only after a multihead invocation; no exposed QK/softmax/weighted-V phase totals. |
| Layer/decoder | `0x528` layer cycles; `0x610` decoder cycles; stage/completion IDs | No retained duration histogram for the 18 stages across 30 layers. |
| LM head | `0x720` cycles; `0x72c/0x730` read/write beats; `0x734` rows | Latest head command; no command-level read-wait or compute-active total. |
| Generator | `0x824` cycles; existing token/cursor/completion registers | 32-bit cycles wrap at 42.95 s at 100 MHz; long prefill uses monotonic wall time. |

The matvec `compute_stalls` name means `WEIGHTS && rd_valid && !weight_ready`;
it is downstream backpressure on available weight data, not all inactive compute
cycles. Preserve these exact definitions when labeling results.

After physical numerical acceptance:

1. Repeat 8/32/128 context profiles and independent CPU token audits, then extend
   contexts and continuation lengths. Preserve clock, boot, firmware, workload
   and model provenance with every result.
2. Add passive, sufficiently wide cumulative counters or coherent snapshots for
   generation phases, layer stages and engine invocations. Capture accepted read
   and write beats, address backpressure, available-data backpressure,
   outstanding-without-data cycles, and clearly defined compute-active/starved
   cycles. Count direct and autonomous paths explicitly; document overlapping
   categories rather than pretending they partition elapsed time.
3. Verify counter clear/snapshot behavior, overflow semantics, stalled commands,
   fault/reset recovery, and unchanged numerical outputs. A profiling-enabled
   implementation needs its own source-bound routed build and physical checks.
4. Use those measurements to choose and validate optimizations. Do not multiply
   a single-head latency into a full-inference prediction or classify the model
   bottleneck from the counters currently exposed.

The [context/power profiler](context-performance.md) already provides wall-time
TTFT, prefill-plus-overhead and continuation rates, with sampled SOM power. It
does not satisfy the remaining stage, compute-utilization or stall attribution
gates in the then-current project plan.
