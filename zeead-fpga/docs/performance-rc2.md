# Performance development after RC1

Historical RC2 objectives; current finish status is in the [RC3 plan](../PERF_GOALPLANsep25.md).
Development branch: `performance-rc2`. Protected correctness/performance baseline:
`rc1` / `weighted-v-four-lanes` at `eb18650`. The protected board baseline is
`~/bitnet-v1-rc1`; startup experiments run in `~/bitnet-performance`. The live
FPGA now runs the timing-passing `6dd836c` candidate from the independent
`~/bitnet-performance-abi2` installation. MMIO/IRQ/clock smoke, full ABI-2 reload/readback and all 128 physical
projection fixtures pass, as do layer and full-model generation fixtures.
Matched contexts 8/32/128 show 30–47% higher decode throughput and 41–49%
lower first-token time. Independent CPU auditing passes all 27 output choices;
512/1024 profiles are running. Wider-head implementation remains experimental.

## First change: fast resident-model startup

`./chat.sh` initializes FPGA state, then attempts resident reuse. On the first
launch or after a reboot/identity mismatch it performs the original full model
load and validation. `./chat.sh --full-validation` explicitly forces that path.
All chat arguments and per-interaction statistics remain available.

The fast path checks the model manifest against the compiled layout/source lock,
file size and file identity (path, inode, timestamps), the Linux boot ID, and a
4096-byte identity marker at the final page of the accelerator reservation.
The marker includes model and manifest SHA-256 values and a random validation
nonce. The same marker must match the root-owned `/run/bitnet-resident-model.json`
record. The existing 4096-byte model header must also match. The C helper checks
the live no-map reservation and takes the existing UIO ownership lock.

The marker is outside model/KV/scratch; the C loader rejects an overlapping
scratch layout. Full load/verify invalidates it before memory operations, and
publishes it only after successful model validation under the same UIO lock.
Changing model packing/layout, boot, source-file identity or marker forces a full
load. A failed wrapper validation leaves no usable cache record. The startup
wrapper serializes itself with `/run/lock/bitnet-model-init.lock`.

**Scope:** fast reuse probes 8 KiB and does not scan the model body. It cannot
detect arbitrary silent corruption outside those pages. Use full validation
after any suspected corruption, external writes, or DDR configuration changes,
and for numerical acceptance. Never count a probe as a full readback; its
`verified_bytes` is zero. RTL-only reloads that preserve DDR can reuse residency.
The legacy full loader remains supported and invalidates the reuse marker.

Physical verification on 2026-09-20 passes in the separate experiment directory:
full model preparation took 335.619 seconds; warm preparation after FPGA
reinitialization took 0.054 seconds. Both runs generated identical greeting
tokens, with approximately 1.597 decode tokens/s. These startup times exclude
FPGA activation, tokenizer startup and inference. All 69 host tests passed,
followed by seven focused cache tests including an additional file-identity case.
[Raw receipts and acceptance](results/performance-startup-2026-09-20/acceptance.json).

## Performance experiment sequence

1. Measure full startup versus warm reuse and test identity invalidation. Preserve
   the original short-chat output and interface.
2. Derive useful traffic from the actual layout and engine requests, including
   KV reuse and prefill weight rereads. Calculate interface and measured DDR
   ceilings. The pinned model hidden size is 2560 (the earlier conversation's
   2048 answer was incorrect); it has 20 Q heads, five KV heads and 30 layers.
3. Implement/verify five-trit packing and throughput-matched decode; start with
   two-port row-partitioned projections. Measure fit/timing before wider routing.
4. Explore shared/grouped attention, wider weighted-V and vocabulary partitions,
   fast AXI domains and token-tiled prefill. Preserve exact numerical boundaries.
5. Combine compatible winners, profile contexts 8/32/128/512/1024 against RC1,
   measure the remaining DDR/compute/dependency gap, and document larger-device
   opportunities. End-to-end tok/s and TTFT remain co-equal acceptance metrics.

No throughput improvement is claimed from the startup change: it reduces the
development loop outside inference. Full goal completion requires the measured
hardware improvements and acceptance gates for that historical objective.

Five-trit candidate packing now verifies every checkpoint tensor and reduces
the image by 103,464,960 bytes. The 80-weight/clock streaming decoder passes
simulation and standalone routed timing at 200 MHz, using four BRAM tiles and
four LUTs. [Format, evidence and integration next steps](radix3-packing.md).
The candidate image and decoder are not yet validated in board inference.

The 80-term matvec core now passes 74 matrices plus reset recovery, 337 exact
row results, sustained one-beat/clock issue and standalone 100 MHz routing.
It uses 4,081 LUTs and 22 BRAM tiles including its activation cache/decoder.
[Core evidence and dual-port integration plan](radix3-matvec.md). DMA and ABI-2
integration have since passed simulation; physical validation remains next.

Radix-3 projection DMA now passes the same 113-command numerical, scaling and
AXI-fault regression as the baseline. A two-port row partition controller passes
83 scheduling/bounds/error cases with synthetic children. [DMA evidence and
remaining integration](radix3-dma.md).

Two real concurrent DMA children now pass 180 commands, including one-sided
failures and exact partition output checks. On identical 128-row BF16 fixtures,
the dual engine shows a 1.45–1.49× cycle speedup over the single engine, depending on
projection shape. This is a behavioral simulation result, not a board speedup.
[Implementation, measurements and next integration](matvec-parallel.md).
Full-design timing and physical numerical/throughput validation remain required.

The complete dual DMA now closes standalone 100 MHz timing (+0.085 ns setup,
+0.010 ns hold), using 83 BRAM tiles. The production packer reproduces the
verified ABI-2 candidate exactly, and the public control RTL now connects both
matvec ports with tested diagnostic/LM-head exclusion. The default model ABI is
now 2, projection board fixtures are migrated, and complete-layer validation
passes 126 stages and 434,560 exact BF16 intermediate values with a shared
four-port memory model. The full candidate build is running in an isolated
checkout; the model and native clients are staged separately on Kria.
[Current integration status and next gates](abi2-integration.md).

[ABI-2 traffic bounds](performance-traffic.md) now separate packed weight bytes,
AXI interface limits, hypothetical DDR rates and context-dependent KV reuse.
These analytical bounds are not physical performance measurements. Fresh CPU
and exact-head audits reproduce the saved reference arrays and generated tokens
without changes; generation fixtures are ready for the board candidate.

## Matched context and energy comparisons

`tools.context_performance_compare` accepts one or more profiler files per side,
requires identical contexts, prompt IDs, output IDs and stop reasons, and derives
rates from command wall times. It reports repeat means/ranges and approximate
SOM energy from raw phase power samples. Changed clocks are supported; raw
generation cycle counts are not used for long prefill timing. Numerical audits
and firmware/model provenance remain separate acceptance gates.

```bash
.venv/bin/python -m tools.context_performance_compare \
  --baseline docs/results/weighted-v-four-lanes-2026-09-12/context-profile.json \
             docs/results/weighted-v-four-lanes-2026-09-12/context-512-profile.json \
             docs/results/weighted-v-four-lanes-2026-09-12/context-1024-profile.json \
  --candidate build/abi2-context-profile.json build/abi2-context-512-profile.json \
              build/abi2-context-1024-profile.json \
  --output build/abi2-context-comparison.json
```

The candidate filenames above are future physical outputs. Applying the tool
to the existing RC1 archive gives the baseline below; no new inference was run.

| Context | Repeats | TTFT (s) | Decode tok/s | Estimated decode SOM J/token |
| --- | ---: | ---: | ---: | ---: |
| 8 | 2 | 3.318 | 1.599 | 2.262 |
| 32 | 2 | 13.217 | 1.506 | 2.382 |
| 128 | 2 | 62.113 | 1.221 | 2.857 |
| 512 | 2 | 406.656 | 0.694 | 4.831 |
| 1024 | 1 | 1237.205 | 0.441 | 7.530 |

Energy is mean sampled SOM watts times command duration divided by actual
output count, without idle subtraction. It includes PS/PL/DDR power and is not
an integrated wall-input measurement. Sensor cadence and phase boundaries limit
precision. One repeat at context 1024 gives no run-to-run variation estimate.

## Separate eight-lane attention experiment

Branch `performance-attention-eight`, commit `d8127d8`, evaluates four versus
eight weighted-V dimensions with identical generated fixtures. Both pass 380
head commands and 48,640 exact output elements. At 4096 tokens, whole-head
simulation gains are 1.059x at causal position 4095 and 1.073x at position zero.
This is not physical inference performance.

Eight lanes synthesize to 14,722 LUTs, 1,544 registers, eight BRAM tiles and
16 DSPs; estimated setup slack is -0.155 ns at 100 MHz. The approximately
7,257 extra LUTs make this expensive for the modest whole-head gain. Preserve
the experiment separately while fixing the dual-matvec full-design timing;
revisit after reducing arithmetic cost or combining grouped-query reuse/wider
QK. Detailed evidence and reproduction commands are in `docs/weighted-v-eight.md`
on that branch. It has not been integrated or deployed.

## Separate PL/AXI clock experiment

Branch `performance-clock-config`, commit `ee4221c`, prepares a common
configurable compute/AXI clock, with 125 MHz as its first candidate. The PS
input remains nominally 100 MHz; a Clocking Wizard drives the accelerator,
all four HP ports and control interconnect. Reset waits for MMCM lock.

Generated-IP simulation passed 512 output periods including reset/relock.
Standalone IP synthesis derives the expected 8.000 ns clock from a 10 ns
input. The public control simulation checks the reported clock register and
rejected writes; host tests reject inconsistent package clock records and
wrong physical input clocks. Build receipts include the propagated clock
period, packaging validates it, and deployment checks the physical input.

This is preparation only: no full 125 MHz implementation, deployment or
chatbot speed measurement has occurred. Complete routed timing at 100 MHz
first, then evaluate a source-matched 125 MHz build and physical correctness
plus matched-context throughput/TTFT and energy. Detailed reproduction and
evidence are in `docs/clock-frequency-experiment.md` on that branch.

## Separate LM-head width preparation

Branch `performance-head-width`, latest arithmetic validation `64d26f6`, parameterizes the existing
LM-head controller and DMA wrapper for two to four ports. Its scheduling tests
pass 199/200/201 commands for two/three/four ports, including contiguous aligned
partitions, capture overlap, delayed peers, argmax ties and faults. The existing
two-port controller regression passes 94 commands; the two actual DMA engines
pass 53 synthetic numerical/AXI tests.

The subsequent real-DMA test passes 40 identical commands at each width,
including five checkpoint-derived cases, exact logits/argmax, shared-memory
capture ownership, traffic counts and global AXI faults. On 256-row simulation
workloads, three ports improve cycles by 1.45x and four ports by 1.97–1.99x
relative to two ports. These independent AXI queues do not model shared DDR
contention; the results are not complete-vocabulary or chatbot benchmarks.

Standalone three/four-port synthesis completed from `64d26f6`: 58,286 / 76,975
LUTs respectively, with +4.201 ns estimated setup slack at 100 MHz. Full-design
synthesis, board ownership and physical performance remain unverified. The
routed earlier design uses about 19,100 LUTs per head DMA child, so adding an
unchanged third child likely exceeds available full-design LUTs. Reduce exact
arithmetic cost and measure complete configurations before integration.
Reproduction, evidence and next steps are in `docs/head-width-experiment.md`
on that branch.

## Separate DSP mapping experiment

Branch `performance-head-dsp`, commit `324ede3`, applies DSP mapping attributes
to the unchanged exact LM-head arithmetic. The standalone dot operator drops
from 17,917 to 13,772 LUTs, using 57 DSPs instead of zero. Its 564-case exact
dot regression passes with unchanged 331-cycle no-stall row latency. Estimated
synthesis slack is +3.050 ns at 100 MHz; complete-head and full-design routed
timing, power and physical throughput remain unverified. This saving makes
three head ports more plausible, but does not itself establish that they fit.
Evidence and next steps are in `docs/head-dsp-experiment.md` on that branch.

The complete three-port DSP-backed head now synthesizes to 45,304 LUTs,
34,491 registers, six BRAM tiles and 171 DSPs (+3.050 ns estimated setup slack
at 100 MHz). Commit `cfe220b` on `performance-head-dsp` records the evidence.
Vivado leaves the wide feedback accumulators in LUTs and warns that mapped
reduction DSP cascades are not fully pipelined. Full-design routed timing and
physical validation are required before combining this with the deployed
two-port projection candidate.

## First accepted physical RC2 performance

The 100 MHz arithmetic candidate at 6dd836c passes full model readback, all
128 projection fixtures, five sequential layer-0 tokens (294,400 BF16 values),
and all five autonomous full-model generation scenarios with zero hidden-state
errors. Context profiles match RC1 prompts, generated token IDs, and stop
reasons across both repeats at contexts 8, 32, and 128.

| Context | Decode tok/s | Decode speedup | TTFT seconds | TTFT speedup |
| --- | ---: | ---: | ---: | ---: |
| 8 | 2.359 | 1.475x | 1.703 | 1.949x |
| 32 | 2.152 | 1.429x | 6.786 | 1.948x |
| 128 | 1.592 | 1.304x | 36.905 | 1.683x |

Measured SOM energy/token improves by 1.314x, 1.334x, and 1.166x respectively.
These are sampled estimates, not wall-input power measurements. Receipts,
raw power samples, token histories, and the matched comparison are archived in
`results/arithmetic-routing-2026-09-20/`. The independent CPU audit passes all
27 output choices across these contexts, including continuation. This compares
CPU and exact-head token choices against physical histories, not captured PL
hidden states or every PL logit. Physical 512/1024 profiles are running; this
did not complete that historical objective.

The unchanged two-port LM head still takes approximately 0.2257 seconds per
invocation, making wider head processing worthwhile. Separate branch
`performance-head-three`, source ffd201b, integrates the DSP-mapped three-port
head with temporary HP2 ownership and passes public control/ownership/fault
simulation. Full 100 MHz implementation is running. DSP primitive netlist
validation runs separately on `performance-head-dsp`. Neither experiment is
deployed; the board continues using accepted candidate 6dd836c.


### Measured gap to the current weight interface

`tools.decode_bandwidth_bound` derives stream sizes from the ABI2 layout and
combines them with physical context timings. At two 128-bit ports and 100 MHz,
417,546,240 projection bytes plus 656,670,720 head bytes require at least
0.335693 seconds per token, or 2.979 tok/s. This is an optimistic **weight-only
interface** ceiling: KV traffic, norms, scales, embeddings, intermediate writes,
DDR arbitration and compute are excluded. It is not a measured sustainable-DDR
ceiling and must not replace the fuller goal measurement.

Physical decode reaches 79.2%, 72.2%, and 53.5% of that ceiling at contexts
8/32/128. The representative head invocation consumes 53.2%, 48.6%, and 35.9%
of decode time. Its weight payload rate is about 2.909 GB/s. This application
rate includes head stalls; it does not establish a pure DDR maximum. The
remaining non-head time also includes attention and other DDR traffic, so it
cannot all be labeled compute overhead. The receipt is
`results/arithmetic-routing-2026-09-20/decode-bound.json`.

These measurements support wider head bandwidth for short contexts and grouped
attention reuse for long contexts. The three-port experiment is still awaiting
routed timing. Separate branch `performance-head-limbs` tests ten independent
32-bit accumulator columns mapped to native-width DSP additions, with exact
carry reconstruction before unchanged BF16 rounding. This targets enough LUT
savings for four ports; resource savings and physical benefit remain unproven.


The column-accumulator experiment at `performance-head-limbs` / `e90605b`
passes 645 exact arithmetic cases, including full 315-bit sums and 81 explicit
carry-boundary cases. Full-row latency is 341 cycles versus 331. Standalone
synthesis uses 9,297 LUTs and 158 DSPs per dot engine, saving 4,475 LUTs
(32.5%) versus the previous DSP mapping, with +4.192 ns estimated setup slack.
Receipt commit `aec4df1` records the source-matched result. Complete DMA
regression passes 40 cases at each width, including five checkpoint cases.
Four-port head synthesis uses 43,114 LUTs, 18,751 external registers, eight
BRAM tiles and 632 DSPs, with +3.689 ns estimated setup slack. Commit
`0d3897d` archives that result. Mapped arithmetic and routed/physical acceptance
remain pending. Details and arithmetic bounds are documented in
`docs/head-limbs-experiment.md` on that branch.


The full four-port integration is isolated on `performance-head-four` at
`3ee3b36`. The head temporarily owns HP0–HP3, returning HP2 to vector DMA and
HP3 to attention after all children drain. Public control tests pass with
separate read/write fault injection on every port, exact logits and ties,
partition-write canaries, competing-command rejection, four-port active reset,
and attention re-use afterward. See `docs/head-four-integration.md` on that
branch. Full implementation waits for the already-running three-port build;
the mapped column-netlist check is running independently. The board continues
using accepted arithmetic candidate 6dd836c.
