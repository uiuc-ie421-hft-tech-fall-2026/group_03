# Deployed decoder and LM head — 2026-09-12

This records an earlier verified milestone. The current firmware and product
state are documented in [parallel-head chatbot deployment](parallel-lm-head.md).

The physical KV260 now runs capabilities `0x1fff`: resident embedding, all thirty
decoder layers, final RMSNorm, full BF16 vocabulary head and greedy argmax.
Eight generated tokens pass using actual decoder outputs and PL token feedback.
PS still schedules the decoder and head commands. Autonomous PL scheduling,
token context/output queues and the tokenizer/chat interface remain unfinished.

## Build and deployment

The integrated build passes 100 MHz with WNS **+0.249 ns**, WHS **+0.010 ns**,
63,178 LUTs, 40,290 registers, 47 BRAM tiles and 48 DSPs. The build receipt verifies
all source/artifact hashes; the installed manifest matches the packaged manifest.
The design is active at `/dev/uio4`, control base `0xa4000000`.

Smoke verification passes 1024 MMIO round trips, measured PL clock 100.004 MHz,
UIO interrupt count 1, and 67 packets / 9425 beats of scalar-checked arithmetic.
The board boot ID remains `fbe16a3c-05d1-484e-bddb-3183a73c37be`.

## Numerical evidence

The standalone head passes thirteen full-vocabulary fixtures in both capture
modes: **1,667,328 exact BF16 logits**, correct lowest-index greedy selections,
no errors, intact input/canaries and no writes when capture is disabled. Each
head execution takes approximately **451.465 ms** at 100 MHz.

The chained diagnostic processes the five prompt IDs through the physical
decoder, then uses its final-norm address directly as the head input. Each next
decoder token comes from the PL-selected output, not the expected fixture.
The eight generated IDs are:

`[1115, 374, 264, 4382, 3187, 315, 264, 13325]`

All **1,026,048 exact BF16 logits** and **20,480 final hidden elements** match
the audited fixtures. KV-prefix checks pass at lengths 5–12. Context is cleared
at completion. Both tests compare the complete **1,179,783,168-byte** resident
model before and after execution, with no changes.

Decoder execution at these positions takes 393.618–413.236 ms. Adding one head
gives approximately 845.083–864.701 ms of hardware execution per generated token
(about 1.16–1.18 tokens/s). This is a sum of measured engine cycles, not measured
chatbot throughput: the diagnostic runs duplicate heads and performs host
comparisons/readbacks, and the autonomous product does not exist yet.

The exact head arithmetic contract deliberately preserves its documented small
logit differences from CPU matrix multiplication; all audited greedy selections
agree. These traces do not prove correctness for every prompt or long context.

## Reproduction and remaining work

[Board commands and fixture contracts](lm-head-board.md) describe `head-test`
and `generation-test`. The [evidence directory](results/lm-head-2026-09-12/)
contains the build receipt, installed manifest, fixture provenance, benchmark
records and every saved logit/hidden capture. The host independently rechecked
the downloaded captures against the audited fixtures after board verification.

Next implement the [PL generation controller](generation-controller-plan.md),
integrate PS tokenizer/chat, expand prompt/context correctness coverage, address
the open long-context weighted-V reduction issue, and measure/optimize complete
product performance.
