# RC3 performance session — 2026-09-25

## Current experiment

Branch `performance-rc3` starts at `617bb25` (compact signed-column head,
four projection ports). All 74 recorded build inputs match the preserved
candidate synthesis receipt. `release-rc2` at `2079716` remains rollback.

The initial full build failed final setup timing (WNS -0.067 ns; hold
+0.010 ns) and was not deployed. This worktree now builds focused repair
`6ded974`: registered head partition setup and shared weighted-V merge adder.
Its targeted checks passed. Command:

```sh
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch \
  -source scripts/build_control.tcl \
  -log build/rc3-timing.log -journal build/rc3-timing.jou \
  > build/rc3-timing-console.log 2>&1
```

The first gate is full-chip fit and routed setup/hold closure at 100 MHz.
There is no accepted RC3 bitstream or measured speedup yet. Inspect the live
process and log before restarting anything. Repair tool session: `87731`.

## Board baseline

SSH works; the board rebooted before this session. RC2 loaded successfully and
its control smoke check measured 99.996 MHz. Cold validation and short chat
completed successfully in SSH session `28002`:

```sh
cd ~/bitnet-v1-rc2
./chat.sh --prompt Hello --max-new-tokens 8 --results build/rc3-baseline-chat.json
```

All 542 tensor hashes and the 1,076,318,208-byte DDR readback passed. Cold model
startup took 250.844 s; the eight-token reply was "Hello! How can I assist you
today", at 2.915 decode tok/s and 1.419 s to first token. Token IDs and timings
are in `results/rc3-2026-09-25/rc2-chat.json`; full-load evidence is in
`results/rc3-2026-09-25/rc2-cold-model.json`.

A matched baseline profile completed in session `80729`: contexts 8 and 128,
eight decode tokens, one repeat, using `tools.generation_profile`. Receipt:
`results/rc3-2026-09-25/rc2-profile.json`.

| Context | Decode tok/s | TTFT seconds | Head seconds |
| --- | ---: | ---: | ---: |
| 8 | 2.9006 | 1.6033 | 0.15477 |
| 128 | 2.0917 | 31.8534 | 0.15477 |

The model is resident. `~/bitnet-performance-rc3` now contains the candidate's
runtime sources and compiled board utilities; its model/tokenizer/environment
links reuse the RC2 assets. Model layout, source lock and quantization tables
match RC2. Firmware is not yet installed there; deploy only after timing and
source receipt checks pass.

## Decisions for the next measurement

- Current projection readers use 64-beat bursts; the LM-head DMA still uses
  the default 16. Existing contiguous-head probes justify trying 64 after the
  combined candidate establishes a physical baseline.
- The prior combined 125 MHz experiment failed setup at -1.352 ns. Choose
  pipeline repairs from actual new routed paths before another clock trial.
- RC2's measured context-8 head takes about 0.155 s of 0.345 s/token;
  at context 1024 the head is only about 10.5% of decode time. Improving the
  head alone cannot solve long-context performance. Use matched board stage
  measurements to select the next attention/KV change.

Follow [the active plan](../PERF_GOALPLANsep25.md): one implementation attempt
and one focused repair per idea, then keep or park it based on physical results.

## Stage sampling on RC2

`tools.generation_profile --stage-sampling` now optionally observes read-only
UIO status registers at approximately 1 ms intervals. It does not write control
registers, consume interrupts or claim hardware stall/DDR counters. Three
focused tests passed; inconsistent snapshots are classified as unknown.

Physical receipt: `results/rc3-2026-09-25/rc2-stage-profile.json`. No sampling
errors occurred; output tokens matched the unsampled baseline and throughput
changed by less than 0.02% in either case (single repeat, not an overhead bound).

| Decode context | Head | Projection | Attention | Other layer work | Unknown |
| --- | ---: | ---: | ---: | ---: | ---: |
| 8 | 44.88% | 41.67% | 4.70% | 8.46% | 0.25% |
| 128 | 32.43% | 30.26% | 31.33% | 5.68% | 0.27% |
| 512 | 17.21% | 16.20% | 63.55% | 2.97% | 0.06% |

These are sampled occupancy estimates; small idle fractions are omitted. Head
occupancy agrees closely with its existing cycle counter. This supports testing
four head ports after the three-head candidate's physical gate. Prepare the
already functionally checked four-head/DSP-balanced variant plus 64-beat head
reads, then measure the combined change. Attention is the next long-context
target; do not infer its internal stalls from this sampler.

The additional context-512 run passed with 1.1066 decode tok/s and 236.291 s
TTFT (four decode tokens, one repeat). Receipt:
`results/rc3-2026-09-25/rc2-stage-512.json`. This is a matched baseline for a
later candidate, not an improvement. At this context head-only work can affect
at most about 17% of the observed decode time; prioritize attention next.

The first RC3 candidate completed placement at 103,954 LUTs, 134 BRAM tiles
and 1,197 DSPs. Pre-route physical optimization reached +0.012 ns estimated
setup slack, but final routing failed as recorded above. The focused repair
is now synthesizing; its fit, timing and board speed remain unproven.
The prepared follow-on is `performance-rc3-head4` at `9fddf4c` in its own
worktree; its build must wait for the current candidate's physical gate.

Both follow-on branches now include the same focused repair. The two-lane QK
branch is `5c4d94f`. Do not combine both width experiments until the repaired
full-chip utilization establishes enough routing headroom.

## First measured RC3 gain

The focused repair passed final timing (setup +0.268 ns, hold +0.012 ns),
completed source-bound packaging and is now loaded on Kria in
`~/bitnet-performance-rc3`. RC2 remains the preserved rollback installation.
The product startup smoke command reused the validated resident model, passed
control checks and produced exactly the RC2 Hello output at 3.682 tok/s.

Matched sampled profiles (one repeat, eight decode tokens) preserved all
prefill/decode token IDs:

| Context | RC2 tok/s | Repaired RC3 tok/s | Gain | RC3 TTFT |
| --- | ---: | ---: | ---: | ---: |
| 8 | 2.9011 | 3.6578 | 26.1% | 1.027 s |
| 128 | 2.0913 | 2.3985 | 14.7% | 23.285 s |

Evidence: `results/rc3-timing-board-2026-09-25/`, including firmware manifest,
build receipt, final timing, chat tokens and matched comparison. This is a
working performance candidate, not final release acceptance.

Context-512 profiling completed (SSH session 8410). The next full build is
`performance-rc3-head4` at `9fddf4c` (session 33515): four head ports and
64-beat reads with the same timing fixes. Its log is
`.cache/performance-rc3-head4-worktree/build/rc3-head4-console.log` from the root.
QK widening remains a separate follow-on. No combined-width fit is assumed.

Context 512 also preserves all RC2 token IDs: 1.1434 versus 1.1066 tok/s
(+3.33%), TTFT 210.233 versus 236.291 seconds. Four-token sampled decode
projection time fell from 0.5864 to 0.2912 seconds, while attention rose from
2.3003 to 2.4804 seconds (70.82% of candidate decode). These are occupancy
estimates, not internal hardware counters. Compared with RC2, `fp32_fma`
adds a NORMALIZE cycle and weighted-V adds rounding stages; these are plausible
latency contributors, not an isolated causal measurement. The two-lane QK
experiment remains important after the four-port head trial. Evidence:
`results/rc3-timing-board-2026-09-25/profile-512.json`.

At context 8, 417,546,240 projection-weight bytes divided by sampled projection
occupancy gives approximately 5.71 GB/s (5.60 at context 128). This is an
occupancy-based effective-rate estimate, not a DDR counter. The 656,670,720
head-weight bytes divided by hardware head time give 4.243 GB/s. Extra traffic
is excluded from these useful-weight rates. Four 128-bit HP ports at 100 MHz
have a 6.4 GB/s raw interface ceiling; the three active head ports have 4.8.
This supports the fourth head port before more projection width. The ideal
weight-only four-port ceiling is 5.958 tok/s, excluding KV, activations, compute
and latency; the board's nominal 19 GB/s DDR rate is not this interface's limit.

The 23 measured token choices at contexts 8/128/512 also match the preserved
independent CPU/exact-head results in `release-rc2:docs/results/grouped-three-2026-09-20/`.
Reference source hashes, original profile/result receipt hashes, reconstructed
audited input hashes, identical prompt histories and every corresponding CPU,
exact-head and PL token were checked. Receipt:
`results/rc3-timing-board-2026-09-25/reference-reuse.json`. This reuses existing
independent CPU evidence; no new CPU execution or full-model hidden/logit
bit equality is claimed.

## Selection for release (2026-09-25)

Select the repaired three-head RC3, hardware `6ded974`, at 100 MHz. It is
timing-clean and improves measured decode throughput at every tested context.
The four-head trial (`performance-rc3-head4`, `cf20af1`) and QK widening
(`performance-rc3-qk2`, `aea1a94`) were each stopped after their 90-minute
build budget while still unrouted. Neither produced accepted firmware or a
board speed measurement; these are routing-budget decisions, not numerical
failures. The final QK attempt still reported 1,269 routing overlaps.

Stop architecture trials for this release. Projection traffic already sustains
about 5.7 GB/s of the 6.4 GB/s raw port ceiling, while additional head/attention
width exhausts practical routing margin. Prior 125 MHz work also failed timing.
Further gains need area reduction or arithmetic sharing before more width,
or a separately budgeted tiled-prefill design; they are future work, not
release promises. This is the best verified practical candidate from this
round, not a proof of globally optimal throughput.

Release acceptance now includes 374 physical attention fixtures (4096-token
boundary included), invalid-descriptor rejection, exact autonomous-generation
tokens/hidden states, pause/resume, second prompts and model-memory integrity.
All 94 host tests pass with no skips. Full-model capacity/recovery and final
offline installation/interactive reset/quit acceptance passed. See
[final release evidence](results/rc3-release-2026-09-25/README.md).
