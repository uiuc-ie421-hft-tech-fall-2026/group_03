# Public one-token decoder control

The control design now exposes embedding lookup, all thirty layers and final
RMSNorm at `0x600`, capability bit 11 (`0xfff` with earlier features) and IRQ
bit 7. The corrected design passes routed timing and is deployed. All five
reference tokens pass embedding, layer outputs, final norm and KV comparisons;
see the [current deployment evidence](decoder-cascade-deployment.md).

`decoder_engine` reuses one layer/cache controller for both full-token commands
and the existing `0x500` layer diagnostics. It arbitrates vector ownership among
embedding copy, layer operations and final norm; matvec/attention remain owned
by the layer controller. There is no duplicated layer or cache implementation.

## Registers

| Offset | Register |
| --- | --- |
| `0x600` | Command: low-byte bit 0 starts; bit 1 requests context clear |
| `0x604` | Status: busy bit 0, done bit 1, faulted bit 2, errors bits 8:3 |
| `0x608` | Queued 32-bit token ID |
| `0x60c` | Queued position, low 13 bits |
| `0x610` | Execution cycles |
| `0x614` | Active stage bits 5:0; completed layers bits 13:8 |
| `0x618` | Completed token prefix, low 13 bits |
| `0x61c` | Embedding errors bits 1:0; layer errors bits 13:8; norm errors bits 22:16 |
| `0x620` / `0x624` | Final-normalized output address, low 32 / high 8 bits |
| `0x628` | ACK: low-byte bit 0; ignored while busy |

Stages and errors follow the [sequencer contract](decoder-controller.md).
Configuration writes honor byte strobes and may queue future fields during
execution; accepted descriptors are latched. High position bits are masked.
A clear-only write without start has no effect. Clear ignores queued token and
position values and invalidates context through the layer controller.

## Ownership and context

Admission requires the decoder, layer and all four DMA engines to be idle.
Competing engine starts/ACKs and layer starts receive SLVERR while the decoder
owns the engines. Layer ACK is ignored during decoder execution. New decoder
commands while unavailable receive SLVERR. Engine completion flags are cleared
at acceptance, and intermediate engine/layer IRQs are suppressed while busy.
Only the decoder completion drives IRQ bit 7; the existing software/dot IRQs
retain their independent semantics.

Keep the shared UIO lock for the entire transaction. Use context clear before
a new prompt/context and after any layer diagnostic work: direct diagnostics
and decoder processing share the same per-layer KV prefixes. ACK does not
invalidate a completed prefix or recover a fault. Execution failure requires
clear, because earlier layers may have committed K/V already.

The scratch result is the final-normalized hidden vector, not vocabulary logits
or a generated token. LM head, selection and prompt/output queues remain open.

## Verification and next gate

```bash
.venv/bin/python -m tools.sim_decoder --engine
.venv/bin/python -m tools.sim_decoder --engine-layer
.venv/bin/python -m tools.sim_dot --control --checkpoint .cache/model/model.safetensors
.venv/bin/python -m tools.sim_layer --control
```

The integrated-controller suite passes 140 commands using the actual embedding,
layer, multi-head and cache controllers against stalled arithmetic peers. It
checks all thirty layers, scratch alternation, generated resident descriptors,
600 attention-head commands per successful token, busy diagnostic exclusion,
embedding/final-norm failures and failures throughout all layers with recovery.
All 4,621 existing layer-controller commands pass through the diagnostic path.

Public control tests pass decoder strobes, invalid descriptors, context clear,
output address, IRQ bit 7, competing starts/ACKs, actual embedding DMA RRESP
failure, drained completion, persistent fault and clear recovery. Existing
control/component tests and 67 checkpoint dot packets also pass. All 26 host
tests pass. The complete-layer numerical regression through this new public
control hierarchy passes 20 commands, 126 stages and 434,560 exact BF16
intermediate elements, including AXI faults, recovery and shared ownership.

Next finish the build and deploy the verified design, run the token-ID benchmark and compare
physical embeddings, all thirty layer outputs and final norm against the
[full-model CPU trace](model-reference.md). Preserve the full model with readback
before and after physical tests.

`python -m tools.decoder_board_fixtures` prepares five comparison binaries in
`build/decoder_fixtures/`. Each contains a token ID/position, 32 hidden vectors
(embedding, thirty layers, final norm), and new K/V for every layer. All payloads
are expected outputs; the PS must not copy expected embeddings into PL input.
The packer verifies CPU source/vector hashes, the model image hash and each
embedding against its resident row. All five binary payloads were independently
parsed and compared back to the CPU vectors.
[Current integration evidence](results/decoder-integration-2026-09-12.json).

## Physical benchmark preparation

`ps/decoder_bench.c` and `tools/board_decoder.py` are compiled/prepared on host
and Kria. Source and fixture-manifest hashes match across both machines. They
have run against decoder firmware and preserved the layer-17 numerical failure.
To repeat after a verified fix and deployment:

```bash
.venv/bin/python -m tools.kria_control push-decoder
.venv/bin/python -m tools.kria_control decoder-test
```

The benchmark sends token IDs only. It poisons scratch input buffers, compares
32 hidden vectors per token, checks every processed KV prefix and unchanged
next cache slots, and verifies canaries and five invalid descriptors. A complete
five-token pass requires 985,600 BF16 comparisons and full resident-model
comparisons before and after. It keeps the UIO lock throughout and waits for
decoder IRQ completion. After a mismatch it drains the transaction, preserves
actual output dumps, clears context and completes model verification.

Intermediate capture polls the completed-layer count and copies each buffer
before the following layer completes. If Linux scheduling misses that window,
the benchmark fails with `missed_captures`; it does not accept potentially
overwritten output as a valid comparison. Captures are 32 vectors of 2,560
little-endian BF16 elements in embedding/layer/final-norm order, saved beside
`decoder-results.json` as `.tokenN.bin`. The transport command retrieves failure
results and dumps too.

`python -m tools.sim_decoder_bench` tests the PS transport against a synthetic
MMIO replay peer. Normal capture, corrupted output, missed capture and damaged
canaries all produce the expected outcomes and cleanup. This validates the
benchmark, not FPGA arithmetic. [Evidence](results/decoder-bench-transport-2026-09-12.json).
