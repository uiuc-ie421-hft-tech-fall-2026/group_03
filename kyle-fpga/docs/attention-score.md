# Attention score primitive

`rtl/bf16_attention_score.sv` consumes 128 BF16 Q/K element pairs per head.
It computes FP32 products and a serial FP32 sum starting at positive zero,
rounds the dot to BF16, multiplies by FP32 `1/sqrt(128)` (`0x3db504f3`), and
rounds the score to BF16. Multiplication and addition are separate operations;
there is no fused multiply-add or reassociated reduction.

The ready/valid input accepts one pair every two cycles when continuously fed.
Product and accumulation pipelines overlap, with two stages each. The output
exposes both the BF16 dot and scaled score and remains stable under backpressure.
The next head starts after the previous output is accepted.

Head framing follows the count of accepted elements. `in_last` must be asserted
only on element 127. An early or missing marker sets `out_errors[0]` but does not
change the 128-element boundary. `out_errors[1]` reports non-finite operands or
arithmetic results. Reset discards partial heads and blocked outputs, clears
errors and accumulation, and suppresses input/output handshakes while asserted.

Validation:

```bash
.venv/bin/python -m tools.sim_attention_score
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -nojournal -nolog \
  -source scripts/probe_synth.tcl -tclargs bf16_attention_score \
  bitnet_float_pkg.sv bitnet_fp32_pkg.sv bf16_attention_score.sv
```

XSim passes 1,540 heads / 197,120 pairs, including 500 checkpoint QK combinations
whose dot and scaled results also match the pinned PyTorch BF16 matmul. Tests
include finite random inputs, arbitrary BF16 encodings, subnormals, overflow,
NaNs, signed zeros, separate early/missing markers, input/output stalls,
sustained pair throughput, and reset during a partial head and blocked output.
There are 1,022 finite-result heads. Standalone synthesis uses 2,052 LUTs,
249 FFs and four DSPs, with estimated WNS +1.872 ns at 100 MHz.

This is a standalone arithmetic block. It is not connected to DDR/control or
deployed on Kria; the deployed firmware remains the verified RoPE build.
The synthesis estimate does not prove routed full-design timing. The
long-context weighted-V audit limitation remains separate from this QK result.

## Query and cached-key stream engine

`rtl/attention_qk_engine.sv` now wraps the score primitive. A command supplies
`cmd_tokens` (1–4096) and `cmd_position` (0 through tokens−1). Both are latched
when `cmd_valid && cmd_ready`; invalid commands set descriptor error and done
without accepting any stream data. Query data is one 128-element head, loaded
once through sixteen 128-bit beats. Key data is `cmd_tokens` contiguous heads,
also in 128-bit beats. Query reuse is internal to PL.

The engine emits one BF16 score per key with ready/valid handshaking. Scores
after the query position are replaced with `0xff7f`, matching the causal mask.
`out_last` marks the final score. This scalar stream will feed the softmax row
buffer. The engine buffers one Q and one K head; it stalls K input while scoring
the current key. Q and K `last` markers belong to their entire command streams,
so K `last` must appear only on the final beat of the final key.

`errors[0]` is invalid descriptor, `[1]` is an input last-marker error, and `[2]`
is non-finite arithmetic, including on keys that are later causally masked.
Markers do not change the expected transfer counts. Done asserts only after
the final score is accepted and remains set until acknowledgement or a new
command. Reset discards buffered data, partial arithmetic and blocked output.
Each new command must load its own complete query and key data.

```bash
.venv/bin/python -m tools.sim_attention_qk
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -nojournal -nolog \
  -source scripts/probe_synth.tcl -tclargs attention_qk_engine \
  bitnet_float_pkg.sv bitnet_fp32_pkg.sv bf16_attention_score.sv attention_qk_engine.sv
```

XSim passes 17 commands and 8,395 scores: contexts 1/5/17/128/4096, full-context
rows at positions 0 and 4095, six checkpoint Q/K commands, four separate Q/K
marker faults, non-finite arithmetic, four invalid descriptors, descriptor
latching, random input/output stalls, and reset during Q loading, K loading,
dot execution and blocked output. Standalone synthesis estimates +2.068 ns
at 100 MHz, using 4,407 LUTs, 4,486 FFs and four DSPs.
Evidence: [QK stream results](results/attention-qk-2026-09-11.json).

This stream engine does not address or manage the DDR KV cache or sequence
the 20 query heads. Its connection to the new softmax row engine now passes
18 commands / 8,397 probabilities; the expanded QK-only regression also passes.
See [softmax](softmax.md). Weighted V and DDR addressing remain necessary before
claiming a complete attention engine. These blocks are not deployed.
