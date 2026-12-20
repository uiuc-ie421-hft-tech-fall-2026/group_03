# Grouped attention DMA combined verification

Candidate combined RTL: `e79d3ec` (`performance-rc6-group-dma-check`), integrating the exact FMA implementation, shared exact-prepare stage, and grouped attention DMA. All tests below ran against this frozen source tree. Each JSON records the exact RTL/tool source SHA-256 inputs and generated fixture hash. The arithmetic fixtures were regenerated for this candidate; shared-model fixture links were not regenerated.

- `tools.sim_grouped_attention --quick`: PASS, 15 grouped-attention commands for each setting, HEADS=2 and HEADS=4. Cases include synthetic streams through 32 tokens, causal/marker/nonfinite checks; no model trace was used.
- `tools.sim_grouped_attention_dma`: PASS, 52 completed commands for each setting, HEADS=2 and HEADS=4. Each setting covered 15 arithmetic fixture commands plus 37 DMA cases, with exact DDR results, queued read stalls, canaries, faults, aliases, boundaries, and reset.
- `tools.sim_vector --quick`: PASS, 33 commands and 7,248 result beats. The synthetic quick corpus retains full widths 2,048, 2,560, and 6,912 and includes RMSNorm and vector operations, with no model reference trace.
- `tools.sim_fp32_fma_stage`: PASS, 2,957 bounded FMA cases and 222 exponential cases against the actual baseline/native host contracts, including exact latency, stalls, and reset checks.

The archived command logs contain the simulator PASS lines; per-suite result JSON contains source/fixture hashes, case counts, and profiles. These are bounded functional simulations, not routed timing, layer integration, board correctness, or throughput evidence. No RTL, tests, scripts, or shared-model fixtures were changed.
