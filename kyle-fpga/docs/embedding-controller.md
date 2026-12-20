# Resident embedding lookup

`rtl/embedding_controller.sv` accepts a 32-bit token ID and a 40-bit scratch
destination. PL computes the row address from generated board/model/layer
constants and copies all 2,560 BF16 elements from the resident embedding table
through vector DMA operation COPY. The table also supplies the future BF16
LM head. No embedding arithmetic or lookup runs on PS.

The controller is verified independently in simulation. It is not yet connected
to public MMIO or deployed. The physical layer firmware remains the checkpoint
recorded in [the layer deployment](layer-deployment.md).

## Command and ownership contract

The parent must grant exclusive access to an idle vector engine before
submitting a command, and retain ownership until `busy` falls. A command is
accepted on `cmd_valid && cmd_ready`. Token IDs must be below 128,256, and the
entire 5,120-byte destination must fit in reserved scratch with 16-byte
alignment. Invalid descriptors complete without issuing a copy.

Accepted fields are latched. The descriptor remains stable under backpressure.
The controller clears old copy completion before issuing work, waits for DMA
completion, captures its errors, then ACKs it before reporting completion.
`errors[0]` means invalid descriptor; `errors[1]` means copy failure, with the
underlying seven vector errors preserved in `copy_errors`.

Completion and errors persist until an idle ACK or a new command. Command/ACK
pulses during execution are ignored. On transfer failure the destination is
undefined; the caller must not process it. Retrying is safe after the drained
failure because lookup writes only scratch and commits no KV state. Global
reset must reset/drain the vector engine and AXI peers as well.

## Verification

```bash
.venv/bin/python -m tools.sim_embedding
.venv/bin/python -m tools.sim_embedding --dma
```

The control suite checks every vocabulary row address against independent
pinned geometry, the last legal destination, out-of-range tokens, scratch
bounds/alignment, stalled descriptors, changing input fields, busy command/ACK
pulses, held completion, all seven copy error bits, retries and reset during
an active copy. It completes 128,279 commands plus the cancelled reset case.

The DMA suite connects the actual vector engine to queued AXI memory with
stalls. Nineteen commands cover first/last and interior vocabulary rows,
4 KiB crossings, the final legal scratch row, descriptor rejection without
traffic, RRESP/BRESP/RLAST failures and successful retries. Successful rows
match all 2,560 BF16 elements exactly. Source rows and source/destination
canaries remain unchanged; all queues drain before completion. Payloads are
synthetic bit patterns, not checkpoint numerical inference traces.

Both suites bind source and layout hashes to results and invalidate stale
results before running. [Archived evidence](results/embedding-2026-09-12.json).
Next connect this lookup and all 30 layer commands under a single token
sequencer, then verify actual checkpoint embeddings and layer outputs together.
