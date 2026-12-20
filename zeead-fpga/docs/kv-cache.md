# PL KV-cache controller

`rtl/kv_cache_controller.sv` owns the valid prefix for each of the 30 layers.
It uses the generated BF16 layout `[layer, K/V, KV head, position, element]`,
with five KV heads, 4096 positions and 128 elements per head. Each head has a
contiguous 1-MiB token row. The cache starts at reserved-DDR base plus
`KV_OFFSET`; it occupies `KV_BYTES` from `bitnet_model_pkg`.

This is an internal sequencer block. It is verified in simulation with both a
behavioral copy peer and the real vector DMA, but is not connected to the
deployed control block or running on Kria yet. The physical baseline remains
the attention-enabled `0x3ff` design.

## Commands and ownership

Commands use ready/valid; fields latch on acceptance. `done` and errors hold
until ACK or another command. ACK while busy is ignored. There are three ops:

| Op | Behavior |
| --- | --- |
| 0: append | Copy all five K heads and all five V heads into this layer/position, then commit the new valid prefix |
| 1: lookup | Map Q head `h` to KV head `h/4`, return K/V row bases and `position+1` tokens |
| 2: clear | Invalidate every layer without reading or clearing DDR |

An append is valid only at the next position for that layer. It requires two
contiguous BF16 `[5,128]` source vectors, each 1280 bytes and aligned to 16.
Both source spans must fit reserved DDR and be disjoint from the entire KV
cache. They may alias each other because they are read-only. All ten output
head addresses derive from the generated layout; callers cannot choose them.

The parent grants exclusive ownership of the shared vector engine for the
whole cache command. Connect the emitted source/destination/length to vector
COPY (op 0, other operands/parameters unused). The controller clears the
engine's sticky completion before each transfer and after the final response.
It waits for each complete DMA command, including its write response.

Only ten successful copies advance the valid prefix. A failed copy propagates
the vector engine's seven error bits and leaves the previous prefix unchanged.
Partially written new slots remain invalid; a retry overwrites all ten heads.
A lookup outside the committed prefix emits no usable addresses. A valid lookup
returns the prefix ending at the requested position, even when later positions
are already valid. Earlier short-prefix attention tests verify this numerical
behavior against the full causal trace.

Errors are bit 0 for invalid descriptors, bit 1 for invalid prefix/order, and
bit 2 for copy failure. `completed_copies` includes a failed completed transfer;
`cycles` counts the active copy sequence. `lookup_valid` qualifies the lookup
addresses/count and clears on ACK or a new command.

Clear is accepted only when idle. Global reset discards every valid prefix and
must also reset/drain the copy engine and its AXI peer. Resetting this controller
alone while an old memory transaction is still live is not supported. The
parent layer/model sequencer must also own token-processing/context state;
per-layer cache validity alone is not a complete inference lifecycle.

## Verification

```bash
.venv/bin/python -m tools.sim_kv_cache
.venv/bin/python -m tools.sim_kv_cache --dma
```

The metadata test passes 9,125 commands. It covers every layer, every Q/KV head
mapping, every position through 4095, exact source limits, source/cache overlap,
duplicate/skipped positions, full-context rejection, descriptor latching,
backpressure, sticky completion, failure at each of ten copy positions, retry,
clear and global reset.

The integrated test passes 1,219 commands through the actual vector DMA and
queued/stalled AXI memory. It checks every stored beat and preserved prefix for
18 positions in layers 0, 1 and 29, all query heads, page-crossing source reads,
canaries, exact traffic counts, fully drained queues, late RRESP/BRESP/RLAST
faults, retry, clear and reset during a partial write. Its 16-MiB memory model
clears controller validity between layers to avoid aliases between different
physical layer regions. A deliberately corrupted cache beat is detected by the
data checker before restoration.

Standalone synthesis at 100 MHz estimates WNS +6.178 ns, using 434 LUTs,
686 FFs and two DSPs, with no BRAM. This is not full-design routed timing.
Evidence: [metadata](results/kv-cache-controller-2026-09-11.json) and
[DMA integration](results/kv-cache-dma-2026-09-11.json).

Cache append/lookup is now connected to the simulated
[multi-head attention sequencer](multihead-attention.md), which reuses the
vector and attention engines and matches complete checkpoint attention vectors.
Next integrate the full layer sequencer. Shared-engine ownership and external
MMIO arbitration must be explicit before deploying the integrated design.
