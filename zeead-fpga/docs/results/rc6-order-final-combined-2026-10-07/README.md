# RC6 order/finalizer combined bounded simulations

Tested the combined source tree (`performance-rc6-order-final`, RTL at `812aa04`; documentation HEAD during the run `4a36b8b`) with Vivado 2025.2 XSim on 2026-10-07. All result JSONs passed, and every recorded source SHA-256 was rechecked against the current worktree with no mismatches. No model checkpoint or shared fixture was regenerated; grouped-attention quick fixtures were generated only under this worktree's local `build/` directory before running the dependent DMA checks.

| Command | Result |
|---|---|
| `.venv/bin/python -m tools.sim_vector --quick` | 33 commands, 7,248 result beats, 57,984 elements; two rejected malformed cases. |
| `.venv/bin/python -m tools.sim_grouped_attention --quick` | 15 commands each at HEADS=2 and 4; synthetic contexts up to 32 tokens. |
| `.venv/bin/python -m tools.sim_grouped_attention_dma` | 52 commands each at HEADS=2 and 4 (15 fixture commands plus 37 additional); exact DDR-model results, canaries, faults, aliases, boundaries, and reset. |
| `.venv/bin/python -m tools.sim_radix3_matvec --parallel-dma --shared-quant --ports 4 --quick` | 58 multiport DMA commands, 59 rows across 7 matrices; shared BF16 quantization, row sums, padding, canaries, bounds, errors, and reset. |
| `.venv/bin/python -m tools.sim_lm_head_parallel_dma` | 53 parallel LM-head DMA commands; exact logits/argmax, bounds, canaries, AXI faults, and reset. |

XSim sessions completed at 18:45:26 (vector), 18:45:43 (grouped arithmetic), 18:46:01 (grouped DMA), 18:46:15 (four-port radix-3), and 18:46:29 (parallel LM head), PDT. The three grouped-attention commands were run in dependency order so the DMA runner consumed the freshly generated local quick fixtures. The testbench profiles include modeled stream stalls; they are not board measurements or timing signoff.

The result JSONs and their source hashes are included here: [vector quick](vector-quick.json), [grouped attention HEADS=2](grouped-attention-heads2.json), [grouped attention HEADS=4](grouped-attention-heads4.json), [grouped DMA HEADS=2](grouped-attention-dma-heads2.json), [grouped DMA HEADS=4](grouped-attention-dma-heads4.json), [four-port shared-quant projection](radix3-parallel-4-shared-quant-quick.json), and [parallel LM head](lm-head-parallel-dma.json). These checks do not establish routed timing, full decoder integration, or board throughput.
