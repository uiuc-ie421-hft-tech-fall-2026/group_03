# Bank-valid LM-head accumulator

The five even and five odd accumulation slots per lane now each carry one
valid bit in place of a 17-bit row epoch. On the first product of a row,
all 80 valid bits receive a clear assignment. A nonzero update to a selected
slot later in the same clocked block sets that slot valid; the later
nonblocking assignment wins. Its arithmetic base is forced to zero on that
first product, independent of the prior row's valid bit. Other updates use
the accumulator only when its valid bit is set. No accumulator data is cleared
at a row boundary. At a simultaneous prior-row `FIN_SNAPSHOT` and next-row
first product, the snapshot reads the old valid bits and accumulator data;
the clear and new writes take effect after the edge. A zero row therefore
snapshots as all zero bins.

The register count in the RTL changes from 80 x 17 tag bits plus a 17-bit
epoch to 80 valid bits, a nominal reduction of 1,297 bits per head. The
arithmetic pipeline, bin mapping, rounder, and one-beat-per-cycle intake are
unchanged. Actual fabric savings and timing await synthesis and routing.

Bounded exact regressions passed:

| Runner | Result |
| --- | --- |
| `tools.sim_lm_head_engine --reference-root /home/kyle/fpga_transformer` | 25 commands: 20 core cases plus 5 sampled model-vector cases, 80 logit rows |
| `tools.sim_lm_head_dma --reference-root /home/kyle/fpga_transformer` | 42 commands: 37 core cases plus 5 sampled model-vector cases; at most 19 rows per command |
| `tools.sim_lm_head_stream` | Three continuous rows, zero middle row, blocked-output row boundary |

The existing engine and DMA cases include same-bin updates, opposite-sign
cancellation, maximum legal bin shifts, exact logits and argmax, marker and
model-range faults, backpressure, reset/command reuse, AXI capture and fault
drain. The [engine receipt](engine-results.json) and [DMA receipt](dma-results.json)
record fixture and source hashes. The continuous-stream runner printed its
expected `PASS` line and exited successfully.

Base commit: `019a906`. Baseline `rtl/lm_head_stream_dot.sv` SHA-256:
`d7d8a5dd24706b201f1b5def41bcd7992719ba3e1f36b040d55f9b09f981003c`.
Candidate SHA-256:
`d5b5ddc4200e788efffcd150dc9d258a409a9a8626e0534ef761376e6b408176`.

No full-design route or board test was performed in this worktree.

## Standalone synthesis

The matched eight-lane dot probe completed with 6,401 LUTs, 5,845 registers,
94 DSPs and no BRAM. Versus the epoch-tag version: -577 LUT, -1,290 registers,
unchanged DSPs per head. Estimated 5 ns setup slack improved +0.889 to +1.873 ns.
This is unplaced OOC evidence, not integrated timing closure. Probe source is
`679641e`; the subsequent monitor change does not enter this probe.

- `probe-run.tcl` SHA-256: `c70d2c673e83dcc6436b55f82650e6deecb6a4f89dd8379fa804b5f2faff6c96`
- `probe-utilization.rpt` SHA-256: `bc0e18312cf6759fd9d0b33796cb2f8f2c2cb43de85b6786bf9547c0a0aabcd3`
- `probe-timing.rpt` SHA-256: `cce4f7b7832567bb87852256d30ef8001bf8978b6858e4f51ade62bb4bc57d49`

## Core-only integrated synthesis receipt

The current `system_control_0` core utilization report (Vivado 2025.2,
`xck26-sfvc784-2LV-c`, 2026-10-07 05:56:47) records 95,817 LUTs, 84,047
flip-flops, 136 BRAM tiles, and 964 DSPs. Compared with head-select core
totals of 98,781 LUTs, 89,284 flip-flops, 136 BRAM tiles, and 964 DSPs, this
is -2,964 LUTs, -5,237 flip-flops, with BRAM and DSP counts unchanged. This
is a core-only report; full-design synthesis was still running and configured
to proceed automatically into implementation. No final route or board result
is claimed.

The archived utilization report SHA-256 is
`f40133936d65d516b71299d1d4e5747471b47f12679cb5c06dce056391402476`; the
complete build input manifest `synthesis-inputs.json` SHA-256 is
`b148a7b3f6ea5b2d5fd8eb753f9d9576b84bd2461cd8286b6bbc044452c08822`.

Full synthesis passed and the all-build flow launched implementation on
2026-10-07 (`build/rc6-bank-valid-console.log`). Input hash verification
passed; the implementation worker is live. Final routed timing and physical
board correctness/performance remain pending.
