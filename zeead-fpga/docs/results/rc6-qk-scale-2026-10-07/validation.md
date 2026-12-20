# Exact pipelined QK scale

The QK score scale is still an exact FP32 multiply by `0x3db504f3` followed
by the original classify, normalize, shift, and round stages. A BF16 dot has
only eight significand bits after BF16-to-FP32 conversion; its low 16 FP32
fraction bits are zero. `SCALE` now registers the exact 8 x 24-bit product
against the constant's `0xb504f3` significand. New `SCALE_COMBINE` assembles
that 32-bit product followed by 16 zero bits into the original 52-bit partial,
with the same exponent (`BF16 effective exponent - 27`), sign, canonical NaN,
infinity, signed-zero, and subnormal rules. It adds one cycle per score and
does not change the accumulation pipeline or rounding.

The exhaustive white-box RTL test compared every 65,536 BF16 input pattern
against `fp32_mul_partial({bf16,16'd0},32'h3db504f3)` and compared the final
registered FP32 score against `fp32_round` of that reference. All partials
and rounded values matched exactly, including signed zeros, subnormals,
infinities, and NaNs. Bounded engine QK passed 26 commands / 206 exact scores;
grouped QK passed 38 commands at two heads and 28 at four heads. Every input
command had at most 32 tokens. Existing cases exercise causal masks, tails,
model-vector checkpoints, randomized input/output stalls, malformed markers,
nonfinite operands, and reset. The machine receipts are saved alongside this
file.

A two-thread, out-of-context synthesis of `attention_qk_engine` completed with
no critical warnings or errors. It inferred three DSP48E2 cells in total:
the original two for QK element multiplication and one cell named
`scale_product_reg` for the specialized score scale. The earlier two-DSP
scale cascade is absent from this standalone mapping. At a 5 ns constraint,
the worst *unplaced* path had +1.172 ns estimated slack and lay in the FP32
sum-round chain. The probe had no top-level clock-source location or I/O
delays, so this is resource/path-structure evidence, not a prediction of
full-design routed timing. The [DSP cell list](dsp-cells.txt),
[utilization](utilization.rpt), [timing summary](timing.rpt),
[paths](paths.rpt), and [probe script](probe.tcl) make the scope reviewable.

Base commit: `26468ec`; baseline QK RTL SHA-256
`750cb5d055358056a755fb44f6c145cc41a63da959361d9b5c8f0f480602164d`.
Candidate QK RTL SHA-256
`4578676e92fb69874acf4fe66ce2627a8e1c5b0654a148f92da49eaf46647997`.

No full-design synthesis, implementation, bitstream, or board run was
performed in this worktree.
