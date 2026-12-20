# Complete layer on Kria — 2026-09-12

The resident layer firmware is active on the physical KV260 with capabilities
`0x7ff`. Layer 0 processes all five sequential reference tokens in PL, including
normalization, resident projections/scales, generated RoPE, transactional cache
append, twenty attention heads, FFN and both residuals. The PS supplies input
embeddings for this layer benchmark and compares outputs; it performs no
intermediate arithmetic. Embedding lookup and full-model sequencing remain
the next development milestone.

## Build and activation

The laptop reboot interrupted the original build during placement. The saved
source hashes matched, and the optimized checkpoint reopened successfully.
`scripts/resume_control.tcl` resumed placement and completed implementation
without repeating synthesis. Final routed timing passes at 100 MHz:
WNS +0.175 ns, WHS +0.011 ns, zero failing setup/hold endpoints. Utilization is
41,608 LUTs, 26,063 registers, 45 BRAM tiles and 48 DSPs.

The normal packaging checks passed, and the installed firmware manifest
matches the completed build receipt and artifacts. The design is active as
`/dev/uio4` at `0xa4000000`. Control smoke passes 1,024 MMIO round trips,
100.000 MHz measured clock, UIO interrupt delivery and 67 dot packets /
9,425 beats.

Kria also rebooted. Its current boot ID is
`fbe16a3c-05d1-484e-bddb-3183a73c37be`. The live no-map DDR reservation passed
verification. The model image/header/all 542 tensor hashes passed, followed
by loading and complete 1,179,783,168-byte DDR readback. Model loading took
75.013 s and its full readback took 40.328 s.

## Physical layer result

All five tokens pass sixteen preserved intermediate comparisons per token:
294,400 bit-exact BF16 elements total. Simulation separately checks the raw
Q/K projections before RoPE overwrites them. The physical benchmark checks
processed K/V prefixes, unchanged next cache slots, workspace/output canaries,
alternating separate/in-place output and twelve invalid descriptors. Full
model-byte comparisons pass before and after the layer suite.

| Position | Output placement | PL cycles | PL layer latency |
| --- | --- | ---: | ---: |
| 0 | Separate | 1,272,210 | 12.72210 ms |
| 1 | In-place | 1,284,906 | 12.84906 ms |
| 2 | Separate | 1,294,182 | 12.94182 ms |
| 3 | In-place | 1,303,808 | 13.03808 ms |
| 4 | Separate | 1,312,790 | 13.12790 ms |

These measurements cover one layer at context lengths 1–5. They are not
full-model prefill/decode throughput or chatbot latency.

Component regressions pass: 24 DDR, 82 scratch vector, 20 resident normalization,
128 scratch matvec, 112 resident matvec and 207 attention fixtures. The final
complete model readback passes in 33.653 s, including all 542 tensor hashes.
The [archived evidence](results/layer-deployment-2026-09-12.json) includes the
result records, build receipt, installed manifest and software hashes.
Use [the public ABI and workflow](layer-control.md) to reproduce the test.
