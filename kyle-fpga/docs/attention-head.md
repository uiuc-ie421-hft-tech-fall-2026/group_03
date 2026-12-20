# Complete attention-head stream

`rtl/attention_head_engine.sv` connects QK scoring, causal masking, softmax and
weighted V. Intermediate scores and probabilities stay inside PL. A command
supplies a valid cache length of 1–4096 and query position below that length.
All child engines start together after descriptor validation. An invalid
descriptor completes with error bit 0 without starting any child or consuming
stream data.

The three independent 128-bit inputs carry one rotated Q head, the cached
rotated K heads, and their corresponding V heads. Every head has 128 BF16
elements (sixteen beats). Each input's last marker belongs to its entire
command stream. The sixteen output beats contain one BF16 attention head.
The final output handshake completes the command; completion from QK or
softmax alone does not complete it. Acknowledgement clears done. Reset discards
all active work, including buffered scores, probabilities and value accumulators.

The probability stream honors weighted-V backpressure. V may be offered early,
but is not accepted until its probability is available. Future DDR orchestration
must account for this dependency: avoid allowing blocked V responses to prevent
the K reads needed to produce probabilities.

Error bit 1 combines Q/K/V last-marker faults. Bit 2 combines non-finite
arithmetic from all stages, including masked non-finite K operands. A zero
probability multiplied by a non-finite V operand is not silently skipped.
Numerical behavior follows [QK scoring](attention-score.md), [softmax](softmax.md)
and [weighted V](weighted-v.md).

```bash
.venv/bin/python -m tools.sim_attention_head
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -nojournal -nolog \
  -source scripts/probe_synth.tcl -tclargs attention_head_engine \
  bitnet_float_pkg.sv bitnet_fp32_pkg.sv fp32_fma.sv fp32_exp_negative.sv \
  fp32_divide.sv bf16_attention_score.sv attention_qk_engine.sv softmax_row_engine.sv \
  attention_probability_engine.sv attention_weighted_v.sv attention_head_engine.sv
```

XSim passes 113 complete-head commands, checking 8,746 internal probabilities
and 14,464 final output elements. All 100 captured heads match the checkpoint:
500 probabilities and 12,800 output elements. Additional cases cover two full
4,096-token rows, partial causal rows, all six Q/K/V marker faults, masked
non-finite operands, invalid descriptors, latched parameters, independent stream
stalls, internal probability backpressure, and reset during Q loading, softmax
division, V processing and blocked output.

The synthetic cases in this particular suite also match the CPU outputs. That
does not resolve the five differences at context 4096 in the separate seeded
weighted-V audit. Full inference-trace validation is still required.

Standalone synthesis estimates WNS +1.069 ns at 100 MHz, using 9,862 LUTs,
6,025 FFs, 6.5 BRAM tiles and 27 DSPs. Evidence:
[attention-head results](results/attention-head-2026-09-11.json).

This module does not generate RoPE inputs, address or update DDR, select GQA
heads, or sequence layers. It is not deployed on Kria. The separate
[DMA wrapper](attention-dma.md) now passes bounds, alias, fault-draining and
reset tests. Add MMIO/IRQ and Vivado integration next, then close full-design
timing and validate on the board before multi-head and complete-layer sequencing.
