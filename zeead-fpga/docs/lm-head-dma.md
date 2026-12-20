# Resident LM-head DMA

This component is now integrated and physically verified; see
[deployment evidence](lm-head-deployment.md). The standalone measurements below
record its earlier component verification.

`lm_head_dma` wraps the exact cached vocabulary engine with the existing ordered
AXI reader and writer. It reads the 5,120-byte hidden vector from reserved scratch
first, then a contiguous range from the resident embedding table. Full inference
uses first row zero and all 128,256 rows. Subranges support numerical diagnostics.
The selected vocabulary token remains an absolute index.

Descriptors provide hidden address, first row, row count, capture enable and
optional logits address. Hidden/output addresses must be 16-byte aligned and
their complete spans must lie in reserved scratch. Weight addresses are generated
from the pinned embedding offset and 5,120-byte row stride. Invalid or overflowing
ranges complete with descriptor error before any AXI transaction. An unused
logits address is ignored when capture is disabled, and no write is issued.

Capture packs eight BF16 logits into each 128-bit beat, least-index logit in the
low sixteen bits. The final diagnostic partial beat is padded with zero. Bounds
include that padding. Output may overlap hidden input because all hidden data
has been cached before any logit can be emitted. Output cannot touch model or
KV regions. Streaming reads retain the reader's burst-boundary checks and
multiple outstanding transactions.

Completion waits for the weight reader, engine and optional writer, including
the final write response. Read errors are retained across the hidden/weight
phase transition. Write errors are considered only when a writer command was
started, preventing stale errors from poisoning a later capture-disabled command.
Faults suppress the selected token (`0xffffffff`) and selected logit (zero), but
accepted streams continue draining. Diagnostics may contain logits even when an
AXI error invalidates the overall result. Reset requires the fabric to be reset
or quiescent as well; it must not abandon live external traffic independently.

| Error bit | Meaning |
| --- | --- |
| 0 | Rejected descriptor; no AXI traffic |
| 1 | Read response, ID or burst-marker failure |
| 2 | Write response, ID or output-marker failure |
| 3 | Cached engine failure; `engine_errors` provides detail |

Commands and ACKs are ignored while busy. Idle ACK clears done. Result/status
remain stable until the next command. Cycle and accepted read/write-beat counters
are provided, and `completed_rows` reports the final consumed-logit count.

From the isolated worktree:

```bash
/home/kyle/fpga_transformer/.venv/bin/python -m tools.sim_lm_head_dma \
  --reference-root /home/kyle/fpga_transformer
```

The suite uses the actual arithmetic, cache and AXI modules against queued,
stalled memory. It covers 42 commands: model rows, optional/in-place/partial-beat
capture, canaries, unchanged model weights, invalid addresses/counts, hostile
busy commands, read/write and malformed-last faults, phase-specific read errors,
stale inactive-writer status, joint reset and recovery. It does not execute a
full vocabulary on physical hardware.

Out-of-context synthesis estimates 19,008 LUTs, 11,590 registers, two BRAM
tiles and no DSPs. Estimated internal setup slack is +4.201 ns at 100 MHz.
These estimates are distinct from the now-passing integrated routed timing.
The public control and full-vocabulary decoder-fed board tests are complete;
autonomous PL generation is next.
