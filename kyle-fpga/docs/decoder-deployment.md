# Decoder deployment and first numerical failure — 2026-09-12

Historical failure report. The RMSNorm defect is corrected and the five-token
physical decoder now passes; see [current deployment](decoder-cascade-deployment.md).

The token-ID decoder firmware is active on physical KV260 at `0x600`, with
capabilities `0xfff`. The completed build passes 100 MHz routed timing:
WNS +0.332 ns, WHS +0.012 ns, zero failing setup/hold endpoints. It uses
42,019 LUTs, 26,261 registers, 45 BRAM tiles and 48 DSPs. The installed
manifest matches the packaged build and completed source/artifact receipt.

Physical control smoke passes 1,024 MMIO round trips, IRQ delivery, measured
100.004 MHz and all 67 dot packets / 9,425 beats. The board boot ID remains
`fbe16a3c-05d1-484e-bddb-3183a73c37be`; the resident model was preserved.

## Full-token result: not numerically correct yet

Token 128000 at position zero completes embedding lookup, all thirty layers
and final normalization with no engine error. Execution takes 38,170,239 cycles
(381.70239 ms at 100 MHz). This excludes LM head and is not validated inference
throughput because the numerical comparison fails.

Embedding and layers 0–16 match every BF16 output exactly. The first divergence
is layer 17: 935 of its 2,560 output values differ. Later layers and final norm
also differ. There are no missed capture windows. The benchmark stops after
this token, clears context, and preserves its actual output dump. All five
invalid descriptors pass. Complete 1,179,783,168-byte model comparisons pass
before (38.581 s) and after (35.483 s) the run.

[Evidence and per-layer mismatch counts](results/decoder-deployment-2026-09-12.json)
bind the build, firmware, CPU trace and
[actual BF16 capture](results/decoder-token0-2026-09-12.bin).
The capture contains 32 rows of 2,560 little-endian BF16 values: embedding,
layers 0–29, then final norm. Do not replace the archived failing capture with
outputs from a later run.

## Next action

Run layer 17 independently using the verified layer-16 output as input, with
reference comparisons at every intermediate. Its input already matches the
CPU exactly, so this isolates the first numerical defect without confounding
upstream errors. Fix the first divergent operation, verify the layer, then
repeat the token-ID decoder suite. Keep model readback and canary checks.
After the five-token full-model comparison passes, continue with dense BF16
LM head, token selection, prefill/decode and chatbot integration.
