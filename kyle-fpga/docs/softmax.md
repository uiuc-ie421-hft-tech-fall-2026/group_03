# Softmax implementation

The branch implements the pinned CPU SLEEF exponential sequence and reciprocal
normalization. The physical board still has the earlier exponential and direct
division; deployment and physical correctness validation remain pending.
See [current correction evidence](qk-sleef-correction.md).

## Negative FP32 exponential

`rtl/fp32_exp_negative.sv` accepts FP32 `x <= 0`. It rounds `x*log2(e)` to FP32,
then rounds to the nearest-even integer `q`. Two fused multiply-add operations
reduce the range using the pinned high/low ln(2) constants. The polynomial
follows SLEEF's FP32/FMA rounding sequence, including the separately rounded
square, final addition of one, and two power-of-two scaling multiplications.
`rtl/fp32_fma.sv` preserves the full product until the fused result rounds once.
Constants are encoded directly as FP32 bit patterns; the superseded Q48
coefficient generator and constant package have been removed.

Signed zero produces one, negative infinity produces zero, and inputs at or
below −104 produce zero. Positive nonzero inputs and NaNs produce canonical
`0x7fc00000` with `out_error` set. A result remains stable until accepted;
reset discards both active calculations and held results. One calculation is
in flight. This implementation targets the pinned CPU kernel's rounding,
not a claim of correctly rounded mathematical exp for every FP32 encoding.
SLEEF attribution/license are in `third_party/sleef`.

```bash
.venv/bin/python -m tools.sim_sleef_exp
.venv/bin/python -m tools.sim_exp_negative
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -nojournal -nolog \
  -source scripts/probe_synth.tcl -tclargs fp32_exp_negative \
  bitnet_fp32_pkg.sv fp32_fma.sv fp32_exp_negative.sv
```

The native-reference RTL regression passes 77,859 cases, including exceptional
inputs, stalls and reset. The wider existing regression passes 169,359 cases
and checks sampled error against FP64 exp, checkpoint probabilities and
synthetic long-context CPU rows. Sampled agreement does not prove all inputs.

## Complete row engine

`rtl/softmax_row_engine.sv` accepts lengths 1–4096 and BF16 scores. Two synchronous
block-RAM buffers store scores and FP32 exponentials. Loading tracks the maximum;
a second pass subtracts it in FP32, computes exponentials and accumulates lane
`index % 16`. Lanes reduce through stages 8/4/2/1. Unused lanes start at zero.
The engine rounds one FP32 reciprocal, each exponential-times-reciprocal product,
and then the BF16 probability. The dedicated exponential-buffer hierarchy
preserves all six BRAM tiles.

Non-finite input sets error bit 2 and emits BF16 NaNs after consuming the declared
input count. Use finite `0xff7f` for causal masking. Early/missing last markers
set bit 1 without changing the row length. Invalid lengths set bit 0 and complete
without consuming input. Backpressure and reset apply throughout.

```bash
.venv/bin/python -m tools.sim_softmax_repro
.venv/bin/python -m tools.sim_softmax
.venv/bin/python -m tools.sim_attention_qk --softmax
```

The directed regression includes the earlier reciprocal failures and all five
remaining SLEEF failure positions: 140 rows / 11,740 probabilities. Broad row
coverage passes 222 rows / 107,241 probabilities. Current standalone synthesis
estimates 5381 LUTs, 1262 registers, six BRAM tiles and four DSPs, with +0.389 ns
setup slack at 100 MHz. This is not full-design routed timing.

## QK and attention integration

`attention_probability_engine` connects QK scores to the row engine.
`attention_qk_engine` feeds adjacent reversed dimensions to the serial BF16 dot
primitive, matching the pinned CPU order. Causal masking remains in QK, and
completion follows the final probability handshake. The weighted-V engine
consumes probabilities using its separately validated block/pair accumulation
order; see [attention head](attention-head.md) and [weighted V](weighted-v.md).

Full transformer arithmetic is implemented in PL. The remaining work is
numerical acceptance, physical deployment and measured performance, as tracked
in the [current finish plan](../PERF_GOALPLANsep25.md).
