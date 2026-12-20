# Radix-3 projection DMA and two-port scheduling

`matvec_dma` now accepts a compile-time `RADIX3` parameter. Zero retains RC1's
64-term core and two-bit packing. One selects the validated 80-term core and
uses `rows * 16 * ceil(columns / 80)` bytes for weights. Activation loading,
BF16 quantization, resident scalar reads, exact projection scaling, output beat
packing and error draining retain the existing implementation. Descriptor checks
use the selected weight span; the model's projection widths remain multiples
of 64, including 2560 and 6912. The running board still uses the baseline path.

```bash
.venv/bin/python -m tools.sim_radix3_matvec --dma
.venv/bin/python -m tools.sim_matvec --checkpoint .cache/model/model.safetensors --dma
.venv/bin/python -m tools.sim_matvec_partition
```

Both radix-3 and baseline DMA regressions pass 113 commands. Checks include
independent checkpoint-derived row sums, BF16 input/output, direct and resident
weight scales, exact read/write beat counts, output padding and canaries,
out-of-range/overlapping descriptors, AXI response errors, acknowledgement,
configuration latching and coordinated accelerator/fabric reset. These tests
use the behavioral DDR model; they do not prove physical throughput.

`matvec_partition_controller` schedules two contiguous row ranges. BF16 output
splits on multiples of eight rows; int32 output splits on multiples of four.
Therefore the first child's final output beat cannot overwrite the second
child's first output. Small commands use only the first child. Weight addresses
advance by the actual padded row stride. Each child receives the same activation
vector and scale settings, with independent command ready/valid handshakes.

Whole-command bounds/overlap/scale checks precede either launch. The controller
latches descriptors, tracks each launched child, ORs their errors and waits for
both to finish draining before reporting completion. Per-child transfer and
stall counters are summed; simultaneous activity means summed stalls are not
elapsed wall time. Reset clears pending ownership and requires fabric quiescence.

The controller passes 83 cases with synthetic children: row counts 1–33 and
640/2560/6912, BF16/int32 output, delayed acceptance/completion, stale done flags,
combined faults, counter aggregation, descriptor/scale rejection, pending reset
and recovery. Two real DMA children are now connected and pass concurrent AXI
verification; see [dual-DMA results and remaining integration](matvec-parallel.md).

Evidence: [radix-3 DMA](results/radix3-dma-2026-09-20/dma-results.json),
[baseline DMA](results/radix3-dma-2026-09-20/baseline-dma.log),
[partition controller](results/radix3-dma-2026-09-20/partition-results.json).

Integration must also select the candidate model ABI/layout in RTL, PS and
packing tools together, connect the second matvec stream to HP0 while preserving
LM-head ownership, and prevent diagnostic HP0 traffic from overlapping dual-port
matvec. Full routed timing and board numerical/performance acceptance remain
required. No chatbot speedup is claimed from these simulations.
