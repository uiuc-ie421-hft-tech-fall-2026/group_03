# Six-row QK interleave, bounded simulation

The QK engine now issues six independent rows in round-robin order, one BF16
element pair per clock, with the original reversed-adjacent-pair order within
each row. Each row returns to the accumulator six issue clocks later. Its prior
sum writes on the intervening clock, so the next sum reads the updated value
under nonblocking assignment semantics. The multiply, FP32 add, BF16 dot and
score rounding, causal masking, and output sequence are unchanged. A short
final batch issues zero-valued dummy slots without consuming K beats or
emitting extra scores. K words reside in a 96 x 128 asynchronous-read,
synchronous-write array marked for distributed RAM; the query buffer remains
unchanged.

The standalone engine passed 26 commands / 206 exact scores with at most 32
input tokens. Two-head and four-head grouped QK passed 38 and 28 commands,
respectively. Tests include token counts 1, 2, 3, 5, 6, 7, 8, 11, 12, 13,
17, 31, and 32; real model-vector Q/K checkpoints; causal masks; randomized
input and output stalls; malformed markers; nonfinite operands; blocked
outputs; invalid descriptors; and reset during input, accumulation, and
blocked output. The grouped tests checked shared K beat counts and token/head
output order. `profiles.json` holds every matched baseline/candidate command
cycle count and beat count, with grouped fixture hashes.

| Standalone tokens | Baseline cycles | Six-row cycles |
| ---: | ---: | ---: |
| 1 | 840 | 845 |
| 3 | 1,678 | 895 |
| 5 | 2,497 | 949 |
| 6 | 2,525 | 976 |
| 7 | 3,354 | 1,789 |
| 12 | 5,034 | 1,956 |
| 31 | 13,377 | 5,606 |
| 32 | 13,399 | 5,706 |

Each six-slot batch has 768 consecutive issue clocks (128 elements x 6
slots), replacing the prior 256 useful issues plus 512 bubble clocks per two
rows. A one-token batch still uses 768 issue clocks and measured five more
total cycles under its randomized stalls. This is a simulation cycle result,
not a routed-frequency or end-to-end throughput claim.

The baseline is commit `624bb53afbae9b23f845c8a66c41e0bbf3e296ed`, with
`rtl/attention_qk_engine.sv` SHA-256
`ce434fd512162e8f049aec614d008ff29c373dbc8b5b469c29ca2884a735c2e2`.
The candidate RTL SHA-256 is
`750cb5d055358056a755fb44f6c145cc41a63da959361d9b5c8f0f480602164d`.
The testbench, standalone runner, and grouped runner hashes are recorded in
their generated `results.json` files and can be reproduced with:

```sh
/home/kyle/fpga_transformer/.venv/bin/python -m tools.sim_attention_qk --max-tokens 32 --reference /home/kyle/fpga_transformer/build/reference/layer0_norm
/home/kyle/fpga_transformer/.venv/bin/python -m tools.sim_grouped_qk --max-tokens 32 --reference-root /home/kyle/fpga_transformer
```

No synthesis, implementation, or board run was performed. The key array uses
three times the prior K storage bits per child (six rows versus two); the
distributed-RAM mapping and timing remain to be confirmed in a build. The
arithmetic pipeline itself is not duplicated.

## Standalone synthesis follow-up

Vivado 2025.2 two-head OOC synthesis exited successfully at 04:40:18 PDT.
Measured 6,582 LUTs, 6,788 registers, 8 DSPs and no BRAM; each K cache
inferred distributed RAM (296 LUTRAMs per head). At a 5 ns constraint,
estimated setup slack is +1.144 ns. This is unplaced synthesis timing,
not full-design timing closure or board acceptance. Source revision `db5ac43`.

Archived probe inputs/reports:

- `probe.tcl`: `7e013e056b497e55607124715d0518229e01105868d7bcf6e9230dd6972d13a8`
- `core-qk-utilization.rpt`: `7cb565df9c6eae553ee0e3f0b4fb391685d6b4f1e11a969370e4b7ae7eb3f32e`
- `core-qk-timing.rpt`: `1af8d3d0487104db4eb09892c22b00eabcbcef9812d75fe81783666bd6a2be57`
- `core-qk-result.json`: `3cc283250db65ce8859339a886ae5d4e36901b83085813a9ed5d36fa7f65a624`
