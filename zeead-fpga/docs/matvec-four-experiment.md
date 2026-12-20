# Four-port projection experiment

Branch `performance-matvec-four` starts from `b4db01f` (the combined 125 MHz
experiment). It is separate from the active synthesis and board candidates.

`matvec_partition_controller` and `matvec_parallel_dma` now accept
`PORTS=1|2|4`, defaulting to two. Each active child receives contiguous output
rows; every partition boundary is on a complete 128-bit output beat. The
existing two-port split is preserved, including its uneven final partition.
Four-port splits distribute whole output beats; empty partitions never launch.
Global range/overlap checks precede child admission, and ownership lasts until
all enabled children have completed. Counters and errors combine launched
children only.

Controller simulation passes 302 cases at each width (906 total): every
admitted column width through 6912, small/tail rows and model dimensions,
integer/BF16 outputs, delayed child readiness, stale completion flags, child
errors, 13 malformed descriptors, pending-command reset and recovery, ACK,
and exactly-once row coverage. Receipts in `results/matvec-four-2026-09-20/`
bind each run to its source hashes. Reproduce with:

```bash
.venv/bin/python -m tools.sim_matvec_partition --ports 1
.venv/bin/python -m tools.sim_matvec_partition --ports 2
.venv/bin/python -m tools.sim_matvec_partition --ports 4
```

The controller tests above use behavioral children. Real-DMA simulation now
also passes: 182 commands with two ports and 190 with four, using 103 source
fixtures containing 3,483 rows (3,150 checkpoint-derived/repeated rows). The
same independent integer/BF16 references are used at both widths. Tests cover
padding and canaries on all four memory peers, isolated read/write failures
on every active port, resident-scale failure with healthy peers draining,
invalid descriptors, reset during active work, and recovery. The four-port
run observes 24,946 cycles with all four reads accepted simultaneously.

The first run stopped at a test precondition: the final 17-row BF16 fixture
activated only three ports. Adding a 128-row fixture ensures every port is
active for subsequent per-port faults; no RTL arithmetic change was required.

```bash
.venv/bin/python -m tools.sim_radix3_matvec --parallel-dma --ports 2
.venv/bin/python -m tools.sim_radix3_matvec --parallel-dma --ports 4
.venv/bin/python -m tools.compare_projection_ports \
  build/radix3-parallel-dma-sim-2 build/radix3-parallel-dma-sim-4 \
  --output build/projection-port-comparison.json
```

The source/fixture-verified comparison covers 143 matched arithmetic commands.
On checkpoint-derived 128-row BF16-input cases, four ports reduce cycles by
1.309–1.341x versus two ports. These are independent stalled AXI models,
not a shared DDR controller or physical chatbot measurements. They indicate
that activation preparation and other fixed work already limit small-row
scaling; full model row counts must be measured before predicting gains.
The inherited fixture names include `two_ports` but their hashes and answers
are identical between widths.

The accelerator still instantiates the default two-port projection. Next,
connect HP2/HP3 under exclusive projection ownership, run public-control and
full-layer numerical regression, then measure synthesis area and physical
timing. Board correctness/performance, wider physical memory use and a
chatbot speedup remain unproven. Assess activation-preparation costs and
resource pressure before choosing replication over shared preparation.

## Public-control integration in progress

`bitnet_control.MVM_PORTS` now selects two or four projection DMAs. In the
four-port configuration, projection children 0/1 retain HP1/HP0 and children
2/3 borrow HP2/HP3 until every child drains. Vector and attention response
handshakes are masked while projection owns their ports. Standalone commands
are rejected on resource conflicts in both directions. Default two-port
behavior remains available; the Vivado wrapper still selects it pending
acceptance.

The default two-port public-control regression passes with the new muxes.
Full-layer simulation at `--control --group-heads 2 --mvm-ports 4` passes
20 commands, 126 checked stages and 434,560 exact BF16 values, including
partial fault/recovery checks. Complete layer calculations take 1.672–1.702x
fewer cycles than the two-port simulation, with 5,582 additional read beats
per complete layer from replicated activation/scale preparation. This is
functional simulation, not a physical DDR-controller or chatbot result.
Standalone vector/attention/projection conflict tests now pass in both
directions with real DMA peers, correct AXI-Lite rejection and complete drain.
Reproduce using `tools.sim_layer --control --group-heads 2 --mvm-ports 4
--ownership-only`; this mode performs no full-layer numerical checks. The full numerical run is separately recorded in `layer-control-results.json`.

## Resource rejection of direct replication

The four-port standalone synthesis completes, but the replicated implementation
uses **166 BRAM tiles** (148 RAMB36 + 36 RAMB18), exceeding the entire KV260's
144 before any attention, vector, head or interconnect logic. It cannot be
selected as the next physical candidate. The registered timing wrapper uses
35,274 LUTs and 14,928 FFs; its accelerator instance alone uses 33,898 LUTs,
13,018 FFs and 19 DSPs. These are synthesis figures, not routed utilization.

Each child consumes 41.5 BRAM tiles: activation quantization uses 19.5,
including its coefficient ROM, and the radix-3 core uses 22 for the wide
activation cache and associated storage. Repeating these across four children
is the immediate fit limit. A matching two-port resource probe is running.

Next investigate shared activation quantization and shared/better-packed
activation storage, with synchronized weight issue or buffering for independent
DDR stalls. Those changes must retain exact scaling and error behavior. The
passing replicated implementation remains a numerical reference and a larger
FPGA opportunity; no full physical build should be launched for it as-is.
