# Two-port radix-3 projection DMA

`rtl/matvec_parallel_dma.sv` connects the validated row-partition controller to
two real `matvec_dma #(.RADIX3(1))` engines. Each has an independent AXI reader,
writer, 80-term core, activation cache, quantizer and scaler. Both receive the
same activation vector; output rows and their weight ranges are disjoint.
Completion requires both children to drain, including after one child fails.
Counters aggregate traffic and stalls; root cycles measure elapsed clock cycles.

The control RTL now connects child 0 to HP1 and child 1 to HP0. Matvec owns both
until completion; diagnostics cannot start during matvec, and matvec cannot
start during a diagnostic. LM-head ownership remains mutually exclusive.
The public-control regression passes with this wiring using the selected
ABI-2 model. RC1 firmware on the board and the chatbot interface remain
unchanged; the new control design has not been deployed.

Evidence: [dual-DMA receipt](results/matvec-parallel-2026-09-20/dual-results.json),
[single-DMA receipt](results/matvec-parallel-2026-09-20/single-results.json),
[matched cycle comparison](results/matvec-parallel-2026-09-20/comparison.json),
[baseline regression](results/matvec-parallel-2026-09-20/baseline.log).

## Reproduce

```bash
.venv/bin/python -m tools.sim_radix3_matvec --parallel-dma
.venv/bin/python -m tools.sim_radix3_matvec --partition-vectors
.venv/bin/python -m tools.compare_matvec_dma
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -source scripts/synth_matvec_parallel.tcl
```

The dual-port simulation passes 180 commands; the single-port comparison passes
171. Both use identical input/reference files for the 141 matched main commands.
Additional dual-port commands exercise one-sided scale/read/write failures,
simultaneous read/write error aggregation, and recovery. The test checks exact
integer and BF16 results, quantization, resident scales, per-partition ownership,
padding/canaries, bounds rejection before traffic, counters, configuration
latching, sticky completion, acknowledgement and coordinated fabric reset.

The two behavioral memory instances use different deterministic stall sequences.
They contain identical read-only inputs but separate output storage: the test
checks the owning instance's result and that its peer did not write that range.
Actual simultaneous accepted read beats are required. This models independent
AXI channels, not a shared physical DDR controller.

Checkpoint-derived fixtures cover all seven layer-0 projection shapes. Repeating
their independently referenced rows to 17 and 128 rows tests both partitions,
uneven output splits, long streams and activation-setup amortization. Repeated
rows are not additional unique checkpoint samples.

## Simulated cycle comparison

For 128-row projections with BF16 input/output and directly supplied checkpoint
weight scales:

| Projection | Single DMA cycles | Dual DMA cycles | Ratio |
| --- | ---: | ---: | ---: |
| Q | 9,023 | 6,062 | 1.488× |
| K | 8,948 | 6,119 | 1.462× |
| V | 9,007 | 6,169 | 1.460× |
| O | 8,824 | 6,094 | 1.448× |
| Gate | 9,073 | 6,096 | 1.488× |
| Up | 9,015 | 6,042 | 1.492× |
| Down | 24,407 | 16,390 | 1.489× |

The remaining setup includes activation reads and quantization in each child.
Small 17-row BF16 cases improve only about 10%. These measurements do not
establish full-size projection throughput, sustainable DDR bandwidth, tok/s
or TTFT. Physical measurements must account for the shared DDR controller.

## Remaining integration

Production model tools and generated RTL/C constants now support ABI 2 from one
layout specification. ABI 2 is selected and projection fixtures are migrated.
Finish the full-layer/reference and board tests, then build and route
the complete accelerator. Deploy the new
model into an independent directory, force full validation, then compare
projection/layer/token results and end-to-end performance against RC1.

Standalone dual-DMA timing is checked using registered boundary inputs/outputs;
it cannot substitute for full-accelerator timing closure.

The optimized module closes standalone 100 MHz routing with **+0.085 ns setup**
and **+0.010 ns hold** slack at source commit `d040c44`. The complete fixture uses 16,904 LUTs, 7,498 FFs,
74 RAMB36 + 18 RAMB18 (83 BRAM tiles), and nine DSPs. Vivado attributes 16,013
LUTs and 6,345 FFs to the DMA wrapper hierarchy; the remainder includes boundary
registers and logic optimized across hierarchy. [Timing and source receipt](results/matvec-parallel-2026-09-20/timing-results.json).

The initial route missed 100 MHz by 0.046 ns in the command weight-span check.
The valid DMA column contract allows that calculation to use a narrower divide
by five instead of a general divide by 80. The optimized implementation passes
the same 180 dual-DMA and 171 single-DMA commands without changing cycle counts.
The partition regression now passes 302 cases, including every admitted column
width from 64 to 6912 and rejection of zero, nonaligned and oversized widths.
