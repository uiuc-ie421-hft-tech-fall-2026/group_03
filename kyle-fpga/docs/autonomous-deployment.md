# Autonomous FPGA chatbot deployment — 2026-09-12

This records the first working single-head chatbot deployment. The current
`0x7fff` firmware and measured speedup are documented in
[parallel-head deployment](parallel-lm-head.md).

The physical KV260 now runs a working chatbot with the complete transformer
in PL, including autonomous prefill, decode and token selection. PS provides the
pinned tokenizer/chat template, text I/O and control transport. The first real
text prompts and a two-turn conversation pass. Broader CPU comparisons,
long-context correctness, performance optimization and clean-checkout verification
remain required before declaring the full project complete.

## Build and physical validation

Firmware capabilities are `0x3fff`, active at `/dev/uio4`, base `0xa4000000`.
Routed 100 MHz timing passes with WNS **+0.218 ns**, WHS **+0.010 ns**. Resources:
**63,572 LUTs, 40,324 registers, 49 BRAM tiles and 48 DSPs**. Source/artifact
receipt verification passes, and the installed/package manifests match.

Physical smoke passes 1024 MMIO round trips, measured clock 100.004 MHz, IRQ count
1, and 67 packets / 9425 beats matching scalar arithmetic (0.029345 seconds).

The autonomous suite passes uninterrupted generation, pause/resume and a second
prompt, with **23 matching output IDs**, **7680 exact final BF16 hidden values**,
correct append/processing/KV positions and final context clear. Full model
comparisons before and after verify **1,179,783,168 resident bytes** unchanged.
The host independently rechecks all retrieved hidden captures.

The first eight-token prompt operation takes 8.38598 seconds including prefill,
with 2.39180 seconds to first output. Four-token continuation takes 3.44216 seconds
(about **1.162 output tokens/s**). These are measured short-context autonomous
operations, not long-context performance claims.

## Text chatbot observations

| Prompt | Generated response | First token / total |
| --- | --- | --- |
| `Hello!` | `Hello! How can I assist you today?` | 3.590 / 11.397 s |
| `My name is Kyle.` | `Nice to meet you, Kyle! How can I assist you today?` | 4.812 / 17.173 s |
| Follow-up: `What is my name?` | `Your name is Kyle.` | 6.066 / 10.782 s |

All three stop on EOS. The last two share retained PL context, reaching append
position 43 and committed/processed prefix 42; normal exit clears context.
All 31 output IDs now also match an [independent CPU/exact-head audit](chat-reference-audit.md),
including the retained second-turn history and EOS. That audit compares selected
IDs; it does not establish physical hidden/logit equality for these chat prompts.

## Reproduce and continue

Use [chat setup and commands](chat.md), [autonomous board tests](generation-board.md)
and [the public generation ABI](generation-control.md). Evidence, captures,
build receipt, installed manifest and saved chat token/metric records are in
[the deployment archive](results/autonomous-2026-09-12/).

Next compare formatted chat traces against the pinned CPU oracle, expand
prompt/context and physical queue/fault coverage, address the weighted-V
long-context reduction discrepancy, profile the real bottlenecks, and complete
the reproducibility and release checks in the [current finish plan](../PERF_GOALPLANsep25.md).
