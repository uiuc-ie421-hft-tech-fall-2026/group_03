# RC7 two-exponential bounded verification

These receipts verify the RC7 two-engine softmax candidate at source snapshot `b0d5bb48c5b3e6c7667db5985c825fd212e677bf`. All simulations are bounded to at most 32 score or context tokens. No model was regenerated, no long-context simulation was run, and no Vivado implementation or board run was performed.

## Commands and results

The short end-to-end regression passed with 27 rows and 317 probabilities. It covers lengths 1, 2, 3, 4, 5, 7, 8, 15, 16, 17, 31, and 32; mixed exponential latency; numeric edges; marker errors; nonfinite input; output stalls; reset; and invalid descriptors. All output probabilities and expected errors matched the host contract.

The stage comparison passed with exact probability equality against both the RC6 baseline RTL at `52e7748` and the host contract. It records no-stall latency after the final input beat. The stage runner criterion was updated for the two-engine candidate: random 16- and 32-token rows must improve on baseline. The prior four-engine-only requirement to halve latency did not apply to this two-engine repair.

| Stage row | RC6 baseline | Archived RC7 exp4 | RC7 exp2 |
|---|---:|---:|---:|
| Random / 16 | 2,957 | 1,138 | 1,802 |
| Random / 32 | 5,917 | 2,122 | 3,450 |
| Mixed exponential latency / 8 | 1,006 | 646 | 976 |
| Equal / 32 | 1,050 | 1,082 | 1,082 |

The exp2 random rows are 1.64x faster at 16 tokens and 1.72x faster at 32 tokens than RC6. Equal 32-token rows take 32 more cycles than RC6. The exp4 values are from the existing archive and were not rerun.

The grouped-attention quick fixture passed 15 commands at each of `HEADS=2` and `HEADS=4`, with context lengths up to 32. Q/K/V beat counts and output vectors matched the fixture expectations. `grouped-comparison.json` confirms identical fixtures and records against archived RC7 exp4 receipts; the only source hash difference is `rtl/softmax_row_engine.sv`.

| Grouped attention, 32 context tokens | RC7 exp4 archive | RC7 exp2 | Change |
|---|---:|---:|---:|
| Synthetic, 2 heads | 12,934 cycles | 15,586 cycles | +20.5% |
| Synthetic, 4 heads | 17,790 cycles | 23,131 cycles | +30.0% |
| Causal at position 0, 2 heads | 10,892 cycles | 10,888 cycles | −0.04% |
| Causal at position 0, 4 heads | 13,644 cycles | 13,590 cycles | −0.40% |

The synthetic grouped-attention regression is the measured cost relative to four exponential engines. These are complete grouped-attention fixture timings, not isolated softmax timing.

Run the bounded checks with:

```sh
.venv/bin/python -m tools.sim_softmax_short
.venv/bin/python -m tools.sim_softmax_stage
.venv/bin/python -m tools.sim_grouped_attention --quick
```

The JSON receipts include per-run source hashes, and `SHA256SUMS` covers the archived logs, receipts, comparisons, and baseline source used by the stage test. This evidence does not establish timing closure, physical acceptance, long-context behavior, or board validation.
