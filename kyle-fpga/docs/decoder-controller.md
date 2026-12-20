# One-token decoder sequencing

`rtl/decoder_controller.sv` sequences resident embedding lookup, decoder
layers 0–29 and final RMSNorm. The parent supplies a token ID and its absolute
position and grants exclusive ownership of the embedding/layer/vector children
and their shared DMA engines. The controller is independently verified and now
connected to the actual embedding/layer controllers through the
[public control integration](decoder-control.md). Full-model arithmetic
verification and deployment remain open.

## Memory and child commands

All addresses derive from the generated board/model/layer packages. The layer
workspace occupies scratch offsets `0x00000`–`0x25fff`. Two 5,120-byte hidden
vectors at offsets `0x40000` and `0x42000` alternate as layer input/output.
Embedding lookup writes the first buffer. Each layer consumes the previous
layer's output. After thirty layers, final RMSNorm reads the first buffer,
uses the resident final-norm weights and writes offset `0x44000`.

The sequencer clears stale child completion, holds each command until accepted,
waits for completion and ACKs the child before advancing. It performs no
arithmetic itself. `active_stage` is zero for embedding, 1–30 for layers and
31 for final norm. `stage_done` pulses for successful operations, and
`completed_layers` counts successful layers. `result_addr` identifies the
final-normalized vector; its contents are valid only after successful execution.

## Context and errors

Only the exact next position is legal. `valid_tokens` advances after final norm
succeeds. Token IDs must be below 128,256 and positions below 4,096. Clear
ignores token/position fields and issues a context clear to the layer controller.
Only successful clear resets the completed prefix and removes `faulted`.

| Error bit | Meaning |
| --- | --- |
| 0 | Invalid token or position |
| 1 | Position does not equal the completed prefix |
| 2 | Embedding child failure |
| 3 | Layer child failure, including failed clear |
| 4 | Final-norm failure |
| 5 | Execution requires context clear |

Any execution failure poisons the context. Some earlier layers may already
have committed K/V, even when the global prefix did not advance. A failed
final norm also requires clear. Descriptor/order rejection does not change
context. Child summary errors are retained separately. Idle ACK clears status
but preserves prefix/fault state; busy ACK/command pulses are ignored. Global
reset must also reset the children and DMA/AXI peers.

`valid_tokens` describes completed decoder processing, not token append position,
prompt boundary or output consumption. The future prefill/decode owner must
maintain those separately. This controller does not implement LM head, selection,
prompt queues or autoregressive generation.

## Evidence

```bash
.venv/bin/python -m tools.sim_decoder
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch \
  -source scripts/probe_synth.tcl -tclargs decoder_controller \
  bitnet_board_pkg.sv bitnet_model_pkg.sv bitnet_layer_pkg.sv decoder_controller.sv
```

The control suite passes 4,282 commands plus an active-reset cancellation. It
covers every context position, all thirty layer indices/buffer alternations,
final-norm addressing, stalled commands, stale completions, hostile busy input
changes, overflow/order rejection, every stage failure, error-bit propagation,
failed clear, reset during partial layer commit and recovery.

Standalone synthesis uses 132 LUTs, 130 registers, no DSP or BRAM, and estimates
WNS +8.250 ns at 100 MHz. This excludes child engines, physical I/O timing and
routing; it is not integrated timing signoff.
[Source-bound evidence](results/decoder-controller-2026-09-12.json).

The next gate is integration with the actual embedding/layer/vector engines
and comparison against the [full-model reference](model-reference.md).
