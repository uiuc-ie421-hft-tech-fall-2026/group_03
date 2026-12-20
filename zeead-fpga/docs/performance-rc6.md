# RC6: memory-fed decode

Base: accepted RC5 `f22925a`; branch `performance-rc6`. Preserve RC5 and RC4
installations and bitstreams. Main stays stable.

## Current candidate

`performance-rc6-245` tests the exact order-final compute RTL at **245 MHz**.
Only the board clock setting and generated PL/PS/Tcl constants change. The
250 MHz result missed its setup allowance by 0.023 ns across several unrelated
path families; a small clock tradeoff is the next bounded trial before more
RTL changes. Four-port raw capacity is **15.68 GB/s**; the **14.25 GB/s useful
whole-decode target is unchanged** and requires 90.88% of that ceiling.
Board-spec generation/check and ten clock/timing-package tests pass. Actual
MMCM ratio is verified as 100 MHz × 12.25 / 5 = 245 MHz. Core synthesis
passed with 93,078 LUT / 74,931 FF / 136 BRAM / 612 DSP. The full
implementation completed route and local bitstream generation. Its final
strict gate **failed setup** at WNS **−0.125 ns**, TNS −44.426 ns across 941
endpoints; hold was +0.006 ns, pulse-width slack +0.541 ns, and there were zero
unconstrained internal endpoints. The WNS is within the separately selected
−0.200 ns export allowance, but this remains a strict-gate failure and is not
timing closure. The worst path is vector inverse output to AXI read-data,
3.834 ns with 78.5% routing. Final utilization was 96,496 LUT / 83,925 FF /
136 BRAM / 612 DSP. Explicit export and packaging passed with the 0.20 ns
allowance. The exact package is running on Kria: control/arithmetic smoke,
five autonomous scenarios, three exact hidden captures, and full model
readback before/after profiling all passed. This is **short board-validated,
not timing-closed**, and does not establish operation at all temperatures.

Matched decode is **9.286 tok/s at context 8** (+40.46% versus RC5) and
**8.013 tok/s at context 32** (+44.90%). Whole-decode useful weight throughput
is **9.976 / 8.609 GB/s**, or **52.50% / 45.31% of 19 GB/s**: the 75% goal
remains unmet. All four HP counters pass validity checks; raw traffic is
reported separately. [Board evidence](results/rc6-245-board-2026-10-07/README.md),
[route](results/rc6-245-route-2026-10-07/README.md),
[synthesis](results/rc6-245-synthesis-2026-10-07/README.md).

Next bounded work: isolate weight-stage issue/service gaps before widening
compute. Sampled head plus projections already cost ~88 ms/output, exceeding
the 75.384 ms goal even without attention. Projection throughput is ~11 GB/s
and has not scaled with the higher clock. Use stage-specific measurements to
choose a burst/outstanding/buffering repair. Attention costs ~11 / 28 ms at
contexts 8 / 32 and also needs improvement or overlap. Preserve this exact
245 MHz baseline and RC5 rollback; test no more than 32 input tokens.

Parked alternatives if needed: register activation-cache commits (+1 load
completion cycle, steady II1); distribute partition-count preparation across
existing descriptor stages (no extra cycles). Neither has been implemented.

## Previous 250 MHz candidate

`performance-rc6-order-final`, RTL `812aa04`, combines three bounded fixes
from the preceding routed critical paths: parallel FP32 exponent-distance
calculation, registered LM-head finalizer operands, and removal of global
reset from unobservable radix-ROM payload read enables. Arithmetic precision
is unchanged. The order-add QK-like routed probe improved setup slack by
0.324 ns; the head still accepts one beat/cycle despite ten extra finalizer
cycles per row. Isolated and combined exact tests passed, including vector, grouped attention
and DMA, shared four-port radix matvec, and parallel LM head; all 127 recorded
source hashes match. See the [combined receipt](results/rc6-order-final-combined-2026-10-07/README.md).
The radix probe confirms eight ROM primitives and no direct reset-to-ROM-enable
path. The head synthesis comparison preserves RAM/DSP mapping and moves the
selected memory-to-pair path into DSP input registers (2.309 ns to 1.660 ns
for the column-selected path); standalone setup WNS improves +0.936 to +0.987 ns.
These isolated results are not integrated timing signoff.

The combined 250 MHz full build from frozen RTL `812aa04` completed route,
post-route physical optimization, timing reports and local bitstream
generation. It failed the final strict gate: WNS **−0.223 ns**, 0.023 ns
outside the −0.20 ns allowance, with 2,244 setup-failing endpoints and TNS
−164.641 ns in the outer gate report. Hold was **+0.001 ns** with no failing
endpoints; pulse-width slack was **+0.500 ns**, and there were zero unconstrained
internal endpoints. The implementation-run post-route report differs slightly
in TNS/endpoint count (−164.449 ns / 2,240), while confirming the same WNS and
path. The outer gate evaluated WNS −0.223 ns and WHS +0.001 ns. Its worst path
runs from the MVM controller `busy_reg` to lane 3's radix-3 activation-memory
`ENBWREN`, 3.695 ns data delay with 85.576% routing and four logic levels.
Final utilization was 96,649 LUT / 83,813 FF / 136 BRAM / 612 DSP. The
bitstream was not exported or deployed; RC5 remains the accepted board. See
the [terminal route receipt](results/rc6-order-final-route-2026-10-07/README.md)
and the [core synthesis receipt](results/rc6-order-final-synthesis-2026-10-07/README.md).

## Previous full implementation

`performance-rc6-group-dma-check`, combined RTL `e79d3ec`, integrates the
exact shared FMA and prepared multiply split with grouped attention DMA.
The DMA captures full-width descriptors, checks `ends`/bounds and overlap
predicates, and registers admission decisions so live command addresses do not
feed the launch decision. The 2-head production configuration retains one
K/V stream per group and exact arithmetic.

The combined bounded checks passed: grouped attention 15 commands at each
HEADS=2/4 configuration; grouped attention DMA 52 commands at each setting;
vector quick 33 commands/7,248 result beats including synthetic widths 2,048,
2,560 and 6,912; and standalone FMA/exponential 2,957/222 cases. No model
reference fixture was regenerated. See the [combined verification
receipt](results/rc6-group-dma-combined-2026-10-07/README.md).

Candidate-only OOC synthesis used 19,960 LUT / 17,337 FF / 22 BRAM / 6 DSP.
At 250 MHz, setup WNS is +0.323 ns; measured descriptor paths are address→ends
1.005 ns, address→predicate 1.475 ns, ends→predicate 1.765 ns, and
predicate→decision 1.901 ns. Live-address→decision has `NO_PATH` with 160
source and 11 target cells. This is an unplaced probe, and hold WNS is −0.183 ns
with 1,513 failing endpoints, so it is not timing signoff. The probe's whole-
DMA worst path remains softmax reciprocal→split-multiply high product. See the
[grouped-DMA OOC receipt](results/rc6-group-dma-check-ooc-2026-10-07/README.md).

Core synthesis passed with 92,843 LUT / 74,811 FF / 136 BRAM / 612 DSP;
`generation.tokens_reg` remains two RAMB36. Compared with the preceding
matvec-check core, this is +168 LUT / +300 FF and unchanged BRAM/DSP. The
250 MHz full implementation completed route and local bitstream generation,
but the final strict timing gate failed at WNS −0.340 ns against the −0.20 ns
allowance. TNS was −527.815 ns over 4,791 endpoints; WHS was 0.000 ns with no
hold failures, and pulse-width slack was +0.500 ns. The worst post-route-
physopt path is QK `lane_reg[5][1]` to `sum_ordered_reg[distance][1]`, 4.386 ns
data delay with 41.5% logic and 58.5% route. Final utilization was 96,369 LUT /
83,839 FF / 136 BRAM / 612 DSP. The bitstream was not exported or deployed.
See the [full route receipt](results/rc6-group-dma-check-route-2026-10-07/README.md),
[core synthesis receipt](results/rc6-group-dma-check-synthesis-2026-10-07/README.md),
and log `build/group-dma-check-full.log`. The immediately preceding
`performance-rc6-matvec-check` build completed route/bitstream generation but
failed the strict gate at WNS −0.425 ns (−0.20 ns allowance), WHS +0.009 ns,
pulse-width +0.500 ns. Its worst path was softmax `operand_b_reg[28]` to
`product_reg[significand][41]`, 4.273 ns (3.493 ns logic, 0.780 ns route). It
was not exported or deployed. See its [full route
receipt](results/rc6-matvec-check-route-2026-10-07/README.md). No RC6 board
result exists; RC5 remains the accepted board.

## Goal and evidence

Target **200 MHz or higher**, optimizing measured tok/s across clock, width and
DDR utilization. A tiny negative setup slack is acceptable under the existing
5%-of-period allowance below, only with exact, repeatable FPGA validation;
keep worst-case timing analysis enabled.

Reach **at least 75% of the user's 19 GB/s DDR reference: 14.25 GB/s**,
with a substantial measured tok/s gain and correct output. Report whole-decode
useful weight bytes/time, observed HP read/write traffic, and active-port
utilization separately. HP transfers are not physical DDR command counters;
extra/redundant traffic must not be used to inflate the useful-throughput result.

RC5: 6.611 / 5.530 tok/s at 8 / 32 input tokens. Each decode reads
1,074,216,960 useful weight bytes: about 7.10 GB/s at context 8, before KV
and auxiliary transfers. The 75% target is **not achieved**. Four 128-bit
ports at 200 MHz have only 12.8 GB/s raw capacity; higher interface throughput
is necessary even with perfect compute. At 250 MHz, their ceiling is 16 GB/s.

## Architecture sequence

- Give LM head all four HP ports while it owns memory; retain exact arithmetic.
  Add passive per-port traffic/backpressure counters over generation commands.
- Remove head row-finalization bubbles with overlapped accumulation/finalization
  if measured stalls justify it; buffer memory returns where this hides gaps.
- Localize high-fanout controls, pipeline critical paths, and raise frequency
  toward 250 MHz or higher as fit/timing allow. Evaluate width and FMAX together.
- Pipeline RMS cascade additions across its existing 32 independent lanes
  (currently serialized); preserve per-lane FP order and flush boundaries.
- Pipeline serialized attention work; preserve FP operation order. Use measured
  stage/port stalls to choose QK, softmax or weighted-V changes.
- Compare useful throughput and exact outputs against RC5 after each candidate.
  A faster intermediate candidate is progress, not completion of the 75% goal.

## Lean execution

Use bounded protocol/arithmetic checks, then FPGA debugging. **At most 32 input
tokens**, no long simulations or long-context tests. One focused repair per
losing experiment before changing approach; preserve receipts and failed trials.
Root owns architecture; Sol high handles chosen heavy RTL; Luna high handles
scripts, verification and bounded evidence audits. No speculative worker sprawl.

Keep the explicit setup allowance (5% of the period: 0.25 ns at 200 MHz,
0.20 ns at 250 MHz) and nonnegative hold/pulse-width requirements;
never call a negative-setup build timing-closed. Board correctness is not
temperature qualification. Keep the working Vivado project and source hashes.

## Previous trials and retained changes

Historical status for this trial: accepted board was RC5; no RC6 board-throughput claim yet.

**Terminal full build: `performance-rc6-weight-buffer`, RTL `74ce7a3`, 250 MHz.**
Core and top-level synthesis, placement, routing and bitstream generation passed.
The final strict timing gate failed: WNS **−0.593 ns** against the −0.20 ns
allowance, WHS **+0.005 ns**, pulse-width WNS **+0.500 ns**. There are 7,036
setup-failing endpoints and no hold failures or unconstrained paths. Final
routed/post-physopt utilization is 95,202 LUT / 82,524 FF / 136 BRAM / 612 DSP;
core synthesis was 91,460 LUT / 73,377 FF / 136 BRAM / 612 DSP. The bitstream
was generated locally but not exported or deployed. See the [final route
receipt](results/rc6-weight-buffer-route-2026-10-07/README.md) and [synthesis
receipt](results/rc6-weight-buffer-synthesis-2026-10-07/README.md).
All four short integration checks passed; all 58 recorded source hashes matched.
Build inputs are frozen. The timing gate failed; board acceptance remains pending.

- DDR diagnostic pattern registers remove seed/index arithmetic from mismatch
  comparison. Exact command cadence is unchanged (`b56f468`).
- Two-entry matvec weight FIFOs break compute-to-AXI backpressure paths
  (`f6bc166`): isolated read-ready delay 2.244→1.268 ns. Normal throughput stays
  one beat/cycle, with one startup cycle and a recovery bubble after a full stall.
  `compute_stalls` now measures blocked buffered weights, not reader-side stalls.
- Exact divider operand capture and rounding split (`0597928`) add two cycles
  per finite division; immediate special cases remain unchanged.
- Captured layer bounds/token-position validation (`74ce7a3`) removes live
  descriptor-to-state paths. Ordinary admission adds two cycles; clear and
  immediate fault rejection remain unchanged.

Individual bounded tests and isolated timing comparisons pass. Combined
vector, four-port projection, softmax and decoder-controller checks also pass;
see the [combined receipt](results/rc6-weight-buffer-combined-2026-10-07/README.md). Test fixture addresses were refreshed
from the current model layout; production addresses did not change. The older
full-control test's MVM assertion fails identically on baseline and DDR trial;
its focused DDR result does not claim full-control coverage.

The earlier `6591a02` attempt was stopped after core synthesis exposed the
generation-token LUTRAM regression; its receipt remains at
[stopped synthesis](results/rc6-round-append-synthesis-2026-10-07/README.md).
The repaired `eb1112c` candidate passed core and top-level synthesis, placement,
route, and bitstream generation, with `tokens_reg` restored to two RAMB36
blocks. The final timing gate failed: post-route-physopt WNS **−0.546 ns**
against the −0.20 ns allowance, WHS **+0.007 ns**, THS **0.000 ns**, pulse
width WNS **+0.500 ns**. The final timing report has 11,488 setup-failing
endpoints, zero hold-failing or unconstrained endpoints. The bitstream was
generated locally but not exported or deployed.

Post-route phys-opt's worst path is the MVM quantizer BRAM output through
operand decode and the DSP multiply/ALU to `product_q_reg`, with 4.146 ns data
delay (2.768 ns logic, 1.378 ns route). The earlier routed report instead had
a head-DMA controller path worst; use the post-route-physopt report for the
final path choice. The predecessor `performance-rc6-quant-operand` candidate adds
an elastic decoded operand stage in `bf16_quant_element` alongside the
softmax and captured-head changes. Functional and standalone synthesis checks
are complete; its terminal full-build result is linked above.

[Repaired core synthesis receipt](results/rc6-round-append-bram-synthesis-2026-10-07/README.md), [final route receipt](results/rc6-round-append-bram-route-2026-10-07/README.md).

Evidence: [DDR pattern](results/rc6-ddr-pattern-2026-10-07/receipt.md),
[weight buffer](results/rc6-weight-buffer-2026-10-07/receipt.md),
[divider](results/rc6-divide-stage-2026-10-07/summary.json),
[layer validation](results/rc6-layer-validate-2026-10-07/summary.json).

The preceding `performance-rc6-address-bf16` build failed its final gate:
**WNS −0.695 ns**, hold +0.008 ns, pulse +0.500 ns. This improves on the query
candidate's −0.988 ns but exceeds the −0.20 ns allowance. Final utilization:
95,032 LUT, 82,092 FF, 136 BRAM, 612 DSP. The worst final path runs from layer
sequencer state through live descriptor validation to layer FSM enable
(4.539 ns, nine levels, 66% routing). It was not exported or deployed.
[Final report](results/rc6-address-bf16-route-2026-10-07/receipt.md).
This historical trial had no RC6 board-throughput result.

That earlier trial targeted 250 MHz (16 GB/s raw capacity). Its gates required
final setup no worse than -0.20 ns, nonnegative hold/pulse slack and exact
board validation. Keep live build inputs frozen. After timing acceptance,
run exact board fixtures, matched 8/32-input-token profiles and HP telemetry;
choose further work from measured stalls. Preserve RC5 rollback and trial
receipts. The 75% goal remains unachieved.

## Measurement target

14.25 GB/s of useful weights requires at least **13.265 tok/s** for
1,074,216,960 weight bytes/output. At 250 MHz, ideal four-port transfers take
67.139 ms; the target allows 75.384 ms total, leaving only 8.245 ms for
nonweight stages and transfer losses. Compare both hardware-window and host
useful rates; raw HP traffic alone cannot prove the goal. Existing QK6 and
RMS II1 simulation improvements need whole-token board validation.
At 95% / 90% useful transfer efficiency, the remaining nonweight budget shrinks
to **4.711 / 0.785 ms**. For example, 90% efficiency plus 8 ms of nonweight
work would require about **277 MHz** across four 128-bit ports. These are
budget calculations, not measured efficiency or a selected clock change;
use board counters and stage timings to choose between hiding transfer gaps,
reducing compute latency, or increasing interface throughput.

After exact board acceptance, profile attention before widening more hardware.
The shared softmax processes heads serially, and ordinary exponentials submit
13 sequential FMAs. This is a bottleneck hypothesis from RTL and bounded
component profiles, not a measured RC6 board limit; use stage sampling first.

## Measurement commands

Use `tools.generation_profile --contexts 8 32 --decode-tokens 8 --repeats 2
--stage-sampling` on the board after exact fixture checks. Copy its JSON and run:

```bash
.venv/bin/python -m tools.generation_bandwidth_report build/board/rc6-profile.json \
  --output build/board/rc6-bandwidth.json
```

New firmware capability bit 15 exposes read-only HP telemetry: magic at 0x900,
window cycles at 0x904, overflow/protocol flags at 0x908; four port blocks at
0x920 + 0x20*p contain read beats, write beats, read backpressure, outstanding
read/no-data cycles and address stalls (32-bit fields, offsets 0/4/8/12/16).
Counters reset on accepted generation command, cover all busy cycles, saturate
and freeze when done. Old firmware is never probed at unsupported addresses.
The report rejects incomplete or inconsistent counters; `passed` means valid
measurement, **not achievement of the 75% goal**.
