# QK ordering and SLEEF rounding correction

**Current follow-up:** the SLEEF sequence is now integrated in RTL and passes
native, softmax, attention and public-layer regressions. See
[SLEEF integration and full-build status](sleef-integration.md).
The evidence below records the preceding QK/host-candidate checkpoint.

## QK implementation and evidence

`rtl/attention_qk_engine.sv` reads query/key dimensions in order
1, 0, 3, 2, …, 127, 126. The logical counter, framing and number of operations
stay unchanged. `bf16_attention_score.sv` remains the serial primitive.
`tools/qk_contract.py` supplies the corresponding candidate host arithmetic.
The independent CPU reference is unchanged.

The directed regression consumes hash-checked CPU logits from the archived
full-trace failures. Before the correction, command 0 / score 13 produces
`3a03` instead of CPU `3a04`. Afterward, all 22 selected heads / 1783 scores
pass, including testbench stalls, reset and invalid descriptors. Run:

```bash
.venv/bin/python -m tools.sim_qk_repro
.venv/bin/python -m tools.sim_attention_qk
.venv/bin/python -m tools.sim_attention_head
.venv/bin/python -m tools.audit_attention_trace --output build/attention_trace_qk_final
```

The broad QK and complete-head regressions pass (273 heads, 12,646 probabilities,
34,944 attention output values). The full 4020-position trace has zero logit
mismatches but still differs in 14 probabilities and 39 attention outputs across
five positions: layer 9/51, 13/88, 14/120, 18/48 and 29/111. Those failures remain
failures in the result; they are not accepted as approximate matches.

## SLEEF host candidate and fused RTL primitive

`tools/sleef_exp_contract.py` models the pinned SLEEF exponential with exact
integer multiply/add alignment and one nearest-even rounding at each FP32/FMA
boundary. It preserves the two rounded power-of-two scaling multiplications.
Upstream attribution and license are in `third_party/sleef`.

The native audit builds a host-only C shim calling the exact `Sleef_expf16_u10`
export in pinned PyTorch's `libtorch_cpu.so`. The candidate matches all 77,854
sampled inputs, covering uniform/random bit patterns, BF16 inputs, range
boundaries, subnormals and all captured logits. It reproduces CPU probabilities
for every archived failure case. This is sampled evidence, not an exhaustive
proof over all FP32 values. Run:

```bash
.venv/bin/python -m tools.audit_sleef_exp
.venv/bin/python -m tools.audit_attention_trace --sleef-candidate --output build/attention_trace_sleef_candidate
```

The explicit `--sleef-candidate` option selects proposed arithmetic for a host
trace audit. At this checkpoint, the default used the Q48 RTL model; both adapters now use
the integrated SLEEF sequence. Neither
path changes the independent CPU oracle or adds inference to PS software.

`rtl/fp32_fma.sv` supplies a standalone fused operator: full 48-bit product,
aligned addition and one FP32 rounding, with ready/valid backpressure. Its
regression passes 48,859 independent native `fmaf` comparisons including
cancellation, special values, subnormals, captured exponential operations,
stalls and reset at every stage. It is not yet connected to the exponential.

```bash
.venv/bin/python -m tools.sim_fp32_fma
```

The complete host trace with the SLEEF candidate passes all 4020 comparisons:
zero differing logits, probabilities or attention outputs. Standalone FMA
synthesis estimates 2170 LUTs, 198 registers and two DSPs, with +0.239 ns setup
slack at 100 MHz. All 50 host tests pass. Source-bound evidence is archived in
[the correction results directory](results/qk-sleef-2026-09-12/).

## Next work at this checkpoint (superseded by the integration record)

1. Complete the SLEEF exponential RTL using the fused operator. Preserve the
   nonpositive-input/error interface and all intermediate rounding boundaries.
   Add source-bound regressions against the native audit vectors, then rerun
   softmax, attention, DMA, public layers and synthesis/BRAM checks.
2. Require the complete CPU trace to pass with the implemented arithmetic
   before starting another frozen full routed build. Measure the new latency
   and resource cost; standalone synthesis does not establish board timing.
3. Restore Kria access and follow `docs/board-recovery.md`: restore the safe
   diagnostic source, activate verified firmware, reload and verify volatile
   DDR model data. Do not repeat deliberate invalid raw MMIO writes.
4. Deploy the verified build and repeat physical attention, isolated layers,
   autonomous/FIFO tests, context profiling and independent CPU comparisons
   through and beyond position 133. Then continue the remaining performance,
   capacity/fault and reproducibility gates; see the [current finish plan](../PERF_GOALPLANsep25.md).
