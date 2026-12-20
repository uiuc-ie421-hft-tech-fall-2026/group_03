# Resident PL decoder-layer controller

`rtl/layer_controller.sv` sequences all 18 stages of one pinned BitNet decoder
layer. It contains the multi-head/cache controllers and drives the existing
vector, matvec and attention DMA command interfaces. Every projection reads
its BF16 scale and packed weights from the generated resident tensor addresses;
RoPE coefficients come from the PL position generator.

The [public MMIO integration](layer-control.md) passes complete-layer
simulation, including engine ownership and IRQ checks. The layer is now
[deployed and verified on Kria](layer-deployment.md) against all five sequential
reference tokens, with the model reloaded after the board reboot.

## Commands and engine ownership

Commands latch `cmd_layer` (0–29), `cmd_position` (0–4095), `cmd_x_addr`,
`cmd_y_addr` and `cmd_workspace_addr` on ready/valid acceptance. X/Y each contain
2560 BF16 values. All three addresses are 16-byte aligned and their complete
spans must fit the scratch allocation. X/Y must be disjoint from the workspace;
they may be identical or fully disjoint from each other. Partial overlaps are
rejected before any engine command.

The parent must reserve all three engines before command acceptance and retain
ownership until completion, including clear. External engine starts and ACKs
must not interleave. The layer controller multiplexes vector operations with
the cache controller's COPY commands; matvec and attention remain serialized.
It acknowledges old child completion before issue, holds descriptors through
backpressure, and advances only after engine completion and all AXI responses.
It contains no host arithmetic fallback.

`completed_stages` counts successful stages (0–18); `stage_done` pulses for each
success. `active_stage` identifies the current or failed stage. During a stage
completion pulse, the active index may already identify the next stage; use
`completed_stages-1` to identify the completed result. Clear completes with zero
stages. `cycles` counts busy cycles. Completion and error details hold until
idle ACK or a new command. Busy ACK is ignored; new commands are accepted only
while idle.

## Scratch layout and dataflow

The workspace spans `0x26000` bytes (155,648). The initial implementation keeps
distinct intermediates to make integration reviewable. Q/K RoPE updates in
place. X remains intact until the final residual when Y equals X.

| Stage | Operation | BF16 elements | Workspace output offset |
| --- | --- | ---: | --- |
| 0 | Input RMSNorm | 2560 | `0x00000` |
| 1 | Q projection | 2560 | `0x02000` |
| 2 | K projection | 640 | `0x04000` |
| 3 | V projection | 640 | `0x04800` |
| 4 | Q half-split RoPE | 2560 | `0x02000` |
| 5 | K half-split RoPE | 640 | `0x04000` |
| 6 | Ten cache copies, then 20 attention heads | 2560 | `0x06000` |
| 7 | Attention sub-norm | 2560 | `0x08000` |
| 8 | O projection | 2560 | `0x0a000` |
| 9 | X + O residual | 2560 | `0x0c000` |
| 10 | Post-attention RMSNorm | 2560 | `0x0e000` |
| 11 | Gate projection | 6912 | `0x10000` |
| 12 | Up projection | 6912 | `0x14000` |
| 13 | Squared ReLU of gate | 6912 | `0x18000` |
| 14 | Squared ReLU × up | 6912 | `0x1c000` |
| 15 | FFN sub-norm | 6912 | `0x20000` |
| 16 | Down projection | 2560 | `0x24000` |
| 17 | Stage-9 residual + down | 2560 | External Y |

Each successful command issues ten ordinary vector operations, seven native
BF16 matvecs, ten vector cache copies and twenty attention commands. RMSNorm
uses FP32 epsilon `0x3727c5ac` (1e-5). Tensor offsets and layer stride come from
`bitnet_layer_pkg`; the scratch layout is specific to the pinned geometry.

## Prefix validity, faults and reset

The controller tracks a completed-layer prefix for each layer, initially zero.
An ordinary command must request exactly that layer's next position. Duplicate
or skipped positions issue no DMA. The prefix advances only after the final
residual succeeds. This differs from the child cache prefix, which commits at
stage 6; the separate completed-layer state prevents a partial layer from
being treated as a completed token. A future model sequencer must additionally
enforce token order through all 30 layers.

Error bits are descriptor (0), position/order (1), vector (2), matvec (3),
multi-head (4), and context requires clear (5). Underlying vector, matvec,
multi-head, cache, copy and attention errors are retained independently.
Descriptor/order rejection preserves the usable context. Any execution failure
faults the entire context, including failures before cache commit. Subsequent
ordinary commands return requires-clear without issuing DMA. ACK clears status
but never recovers a faulted context.

An idle `cmd_clear` ignores all other fields and invalidates both completed-layer
and KV prefixes for all 30 layers. It then clears the persistent fault. It does
not erase DDR or undo partial writes. The caller must discard the old context
and supply fresh inputs, particularly after a failed in-place final residual.
Global reset must reset/drain the controller, all engines and their AXI peers.

## Verification

For a fresh checkout, prepare the pinned model and CPU oracle using the normal
host dependencies, then run:

```bash
.venv/bin/python -m tools.fetch_model
.venv/bin/python -m tools.pack_model
.venv/bin/python -m tools.layer_reference --output build/reference/layer0_norm
```

Reuse those verified artifacts for subsequent simulations:

```bash
.venv/bin/python -m tools.sim_layer
.venv/bin/python -m tools.sim_layer --dma
```

The controller test passes 4,621 commands with stalled behavioral engine
peers. It checks independent literal descriptors for every stage/layer,
positions 0–4095, all ordinary-stage/copy/head failure points, command latching,
exclusive engine issue, invalid descriptors, exact buffer boundaries,
in-place X/Y, sticky status, busy ACK/command rejection and reset at every
stage. The test imports no controller tensor or workspace address constants.

Standalone synthesis including multi-head and cache control estimates
WNS +6.178 ns at 100 MHz, with 1,611 LUTs, 1,590 registers, three DSPs and no
BRAM. This excludes the arithmetic/DMA engines and is not routed timing.

The real-DMA test loads the complete 17,436,672-byte packed layer span into a
64 MiB alias memory, together with disjoint cache and scratch storage. The
fixture generator checks model/trace provenance and alias disjointness. Only
input embeddings and resident weights are supplied to the datapath; all other
trace values are used exclusively for comparison. Each successful stage is
checked before later operations can overwrite its result, including Q/K before
and after PL-generated RoPE. Cache prefixes, untouched slots, workspace/output
boundary canaries and the entire resident layer span are checked separately.
The memory peer inserts stalls and enforces aligned, bounded AXI bursts and
drained queues on every engine switch.

The DMA suite passes 20 commands and 126 intermediate comparisons, totaling
434,560 bit-exact BF16 elements. It includes all five sequential reference
tokens, alternating separate/in-place output, a fresh successful token after
fault recovery, input-norm RRESP failure, resident-scale RLAST failure and a
final residual BRESP failure after cache commit. Invalid/poisoned commands and
clear generate no memory traffic. Scalar read failure writes no projection
output; all failures drain and require clear. The complete model-layer bytes
remain unchanged. Source and fixture hashes are recorded with the results.

The suite records complete-command cycles and read/write beats for every
command. These are stalled simulation measurements, not physical latency or
full-model throughput. Routed timing and physical performance remain open.

Evidence: [controller and standalone synthesis](results/layer-controller-2026-09-11.json),
[complete layer DMA](results/layer-dma-2026-09-11.json).
