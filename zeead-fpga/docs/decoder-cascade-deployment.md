# Corrected decoder deployment — 2026-09-12

This records an earlier verified milestone. The current firmware and product
state are documented in [parallel-head chatbot deployment](parallel-lm-head.md).

The RMSNorm cascade correction is deployed on physical KV260. All five reference
tokens pass embedding, thirty layers, final normalization and KV comparisons:
985,600 exact BF16 elements, zero errors and zero missed captures. All five
hidden-state captures were independently rechecked against the CPU NPZ trace.
The benchmark verifies all 1,179,783,168 model bytes before and after execution,
rejects five invalid descriptors and clears context after the suite.

The completed build passes 100 MHz routed timing with WNS +0.320 ns and
WHS +0.012 ns. Resources: 43,391 LUTs, 28,399 registers, 45 BRAM tiles, 48 DSPs.
The installed firmware manifest matches the completed source/artifact receipt.
Capabilities are `0xfff`, with control at `0xa4000000` through `/dev/uio4`.
Physical smoke passes 1,024 MMIO round trips, IRQ delivery, measured 100.005 MHz,
and all 67 dot packets / 9,425 beats. The boot ID is unchanged:
`fbe16a3c-05d1-484e-bddb-3183a73c37be`.

| Context length | PL cycles | PL execution ms |
| --- | ---: | ---: |
| 1 | 38,239,287 | 382.393 |
| 2 | 38,522,951 | 385.230 |
| 3 | 38,802,175 | 388.022 |
| 4 | 39,092,418 | 390.924 |
| 5 | 39,362,192 | 393.622 |

These timings exclude the LM head, selection and chatbot. They measure the
verified fixed-token decoder path, not complete-model generation throughput.
No broader prompt or long-context numerical claim follows from this suite.
[Deployment receipt, numerical results and capture hashes](results/decoder-cascade-2026-09-12.json).

The independent layer-17 probe also matches all sixteen retained stages:
58,880 exact BF16 comparisons, with model readbacks before and after. It takes
1,274,484 PL cycles. [Probe evidence](results/layer17-cascade-2026-09-12.json).
The original failing captures remain archived in
[the earlier deployment report](decoder-deployment.md).

Reproduce after building and packaging the same sources:

```bash
.venv/bin/python -m tools.kria_control push
.venv/bin/python -m tools.kria_control deploy
.venv/bin/python -m tools.kria_control test
.venv/bin/python -m tools.kria_control decoder-test
```

Use the existing SSH skill and shared UIO lock. The model and decoder fixtures
must already be loaded/verified; a reboot loses resident DDR contents. The
benchmark supplies token IDs only, never expected embeddings or layer outputs.
Remaining work is LM head/selection, generated-token lifecycle, broader
verification, the PS tokenizer/chat loop and measured complete-model performance.
