# PL grouped-query attention sequencer

`rtl/multihead_attention_controller.sv` combines cache append/lookup with all
20 query-head attention commands for one token in one layer. Inputs are the
resident BF16 Q/K/V projection outputs after Q/K RoPE. The output is the
concatenated 2560-element attention vector consumed by attention sub-norm.

It is simulated with the actual vector and attention DMA engines, but is not
yet connected to the deployed control block. It does not perform projections,
RoPE, output normalization or the rest of the transformer layer.

## Sequence and buffers

The parent grants exclusive ownership of both the vector COPY engine and the
attention DMA for the entire command. The controller:

1. Appends all five K and five V heads through the transactional cache controller.
2. Looks up each query head's KV row (`query_head / 4`) and committed prefix.
3. Runs 20 attention DMA commands, each with `position+1` tokens, a 256-byte
   query slice, and its corresponding 256-byte output slice.
4. Waits for every completion/write response and acknowledges the child engines.

Command fields latch on ready/valid acceptance. Q spans 5120 bytes and must be
16-byte aligned, inside reserved DDR and outside the KV cache. K/V each span
1280 bytes and follow the cache controller's source rules. Y spans 5120 bytes
and must fit the scratch allocation. It may equal Q exactly or be disjoint
from Q; partial Q overlap could overwrite an unprocessed head and is rejected.
Y may reuse K or V source storage because all source copies complete first.

Layer and position bounds are checked before memory traffic. Cache append
order is checked before any copy. The controller exposes completed copy/head
counts, cycles and the underlying cache/copy/attention errors. Counts include
an error-bearing completed transfer; success also requires zero errors.

## Errors and context reset

Top-level error bits are descriptor (0), cache (1), attention (2), and context
requires clear (3). Status holds until ACK or another command. ACK while busy
is ignored and never clears the persistent `faulted` state.

A copy failure leaves the previous valid prefix intact, so the same append can
be retried. An attention failure occurs after K/V commit and may leave partial
output. It sets `faulted`; subsequent normal commands issue no DMA and return
the requires-clear error. An unexpected cache lookup failure also faults the
context. The parent must discard the corresponding token/layer work.

An accepted `cmd_clear` invalidates all layer cache prefixes and clears the
faulted state. It does not erase DDR. Clear is accepted only when idle and
ignores buffer/layer/position fields. Global reset must also reset/drain both
DMA engines and their AXI peers. The eventual model sequencer must keep its
token/context state consistent with this reset.

## Verification

```bash
.venv/bin/python -m tools.sim_multihead
.venv/bin/python -m tools.sim_multihead --dma
```

The control test passes 4,295 commands. It covers all 30 layers, positions
0–4095, exact grouped-query descriptors, backpressure and field latching,
all ten copy-error positions and all twenty attention-error positions,
buffer/alias bounds, sticky completion, retry, faulted-context rejection,
clear and reset.

The real-DMA test passes 61 commands, including 30 successful full vectors /
76,800 BF16 output elements compared against the pinned trace. Four five-token
sequences cover a separate destination, in-place Q, K-source reuse and V-source
reuse, including layer-29 cache addressing. It checks every cached prefix,
canaries, exact read/write counts and drained queues. Late RRESP/BRESP/RLAST
errors, a nonfinite V-source copy and Q arithmetic errors, blocked context reuse,
retry, clear and global reset during partial copy/attention writes are covered.

Both DMA engines share one queued behavioral memory through a testbench mux.
Assertions require exclusive engine activity and empty memory queues before
switching ownership. This is a simulation adapter, not the final board fabric.
The memory aliases 16 MiB, so the separate layer scenarios reset validity.

Standalone synthesis of the sequencer including cache control estimates
WNS +6.178 ns at 100 MHz, using 627 LUTs, 1068 FFs and two DSPs, with no BRAM.
These resources exclude the reused arithmetic/DMA engines, and the slack is
not full-design routed timing. Evidence:
[control](results/multihead-controller-2026-09-11.json) and
[real DMA](results/multihead-dma-2026-09-11.json).

Matvec now has a verified internal [resident scale mode](resident-scale.md),
and generated constants identify every layer tensor. Next implement the full
layer sequencer using these interfaces. Integrate engine ownership and
direct-MMIO arbitration, then rebuild and validate the complete layer on Kria.
