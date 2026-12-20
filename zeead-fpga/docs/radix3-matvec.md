# 80-term radix-3 matvec integration

`rtl/radix3_matvec.sv` combines the verified 128-bit radix-3 decoder, an 80-element
activation-cache read, and exact integer reduction. Input activations retain the
baseline signed int8/int16 stream interface. Weight rows use the candidate
16-byte-aligned radix-3 stride. Results are signed int32 row sums; BF16 scaling
and DMA remain outside this core.

The cache assembles ten 128-bit sections for each 80-element group. Partial last
groups explicitly zero unused sections, including after longer commands; no RAM
reset is required. Decoder output and the synchronous cache read advance together
under one ready/valid handshake. A blocked downstream dot pipeline holds both.
The existing exact integer dot primitive uses 128 reduction leaves with 48
constant-zero terms; synthesis removes unused arithmetic. All 80 decoded trits
are checked for invalid codes and nonzero padding. Faults drain the normal
bounded stream and remain visible in the command error bits.

## Verification

```bash
.venv/bin/python -m tools.sim_radix3_matvec
.venv/bin/python -m tools.sim_matvec --checkpoint .cache/model/model.safetensors
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -nojournal \
  -source scripts/synth_radix3_matvec.tcl -log build/radix3-matvec-synthesis.log
```

The radix-3 core passes 74 generated matrices plus reset recovery: 337 exact row
results, including 105 checkpoint-derived rows, all seven layer-0 projections,
int8/int16 extremes, quantized BF16-derived coefficients, descriptor rejection,
last-marker errors, invalid radix-3 bytes, nonzero padding, random input/output
stalls and stable blocked results. Boundary widths include 16/64/80/96/144/176,
640, 2560 and 6912 columns. The original 64-term core still passes 59 matrices
and 294 row results with the shared testbench.

An unstalled nine-row case accepts one weight beat per clock without a bubble.
Per-case `PROFILE` records expose command cycles, weight beats, first-to-last
weight-handshake duration, ready-without-valid cycles and valid-without-ready
cycles. The last category includes time waiting for activation preparation;
it must not be relabeled as pure arithmetic stalls. Random stalls change phase
relative to a shorter stream, so elapsed-cycle differences are simulation
observations rather than matched physical bandwidth measurements.

| Example | Baseline weight beats | Radix-3 weight beats |
| --- | ---: | ---: |
| Five 2560-column rows | 200 | 160 |
| Seven 6912-column rows | 756 | 609 |

Standalone routing closes at 100 MHz: WNS +1.289 ns, WHS +0.013 ns. Resource use
is 4,081 LUTs, 1,850 registers including 339 fixture registers, 18 RAMB36 plus
eight RAMB18 (22 BRAM tiles), and zero DSPs. The decoder's four-LUT standalone
result must not be used as an integrated-core resource estimate: optimization
across the decoder and ternary arithmetic changes attribution and total cost.
This is not a full-system fit/timing or physical inference result.

[Core simulation](results/radix3-matvec-2026-09-20/simulation-results.json),
[baseline comparison log](results/radix3-matvec-2026-09-20/baseline.log), and
[routed evidence](results/radix3-matvec-2026-09-20/routing-results.json).

## Next integration

Adapt the projection DMA lengths/strides and compiled model ABI to the verified
candidate image. Begin with two independently backpressured row partitions and
two AXI readers. Compare duplicated caches with a synchronized pair sharing an
activation group; the latter saves storage but needs input FIFOs to absorb DDR
skew. Preserve per-row scale/round boundaries, deterministic row ordering and
drain-on-fault behavior. Rebuild the full accelerator and verify resident model,
projection outputs, autonomous chat, TTFT and decode before accepting a speedup.
