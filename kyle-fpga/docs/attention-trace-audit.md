# Full attention trace audit

**Follow-up:** QK ordering is now implemented; the proposed SLEEF host model
passes all 4020 comparisons. The standalone fused RTL primitive passes, but
exponential RTL integration remains. See the [current correction](qk-sleef-correction.md).
The failed results below preserve the earlier diagnostic baseline.

The reciprocal normalization build completes successfully, but the wider host
arithmetic audit still fails. This is not a physical validation result.

`tools/audit_attention_trace.py` compares the candidate attention arithmetic
against unchanged, pinned CPU layer hooks using the validated CPU trace in
`build/context_layer_trace`. It verifies checkpoint and trace hashes, CPU layer
outputs and the entire KV prefix before comparing QK logits, probabilities and
attention outputs. The independent CPU reference has not been modified.

Run from the repository virtualenv:

```bash
.venv/bin/python -m tools.audit_attention_trace --output build/attention_trace_full
```

The audit exits nonzero on mismatch. The completed run compares all 30 layers
at 134 positions: 4020 comparisons, with 27 failing cases, 22 differing logits,
129 differing probabilities and 196 differing attention output values.
The [result and source hashes](results/attention-trace-2026-09-12/results.json),
[log](results/attention-trace-2026-09-12/audit.log) and captured failure NPZ files
are archived together. Result paths retain their original `build/` locations;
the same failure files are archived under the adjacent `failures/` directory.
The progress log's `passed` field is cumulative; per-position mismatch counts
determine whether an individual case differs.

## Diagnosis and next implementation

Host experiments on the 27 captured failures identify two additional issues:

1. Accumulating QK dimensions in adjacent reversed pairs (1, 0, 3, 2, …)
   removes all 22 observed logit differences. Implement the operand ordering
   in the QK wrapper and its candidate host model. Keep the serial dot primitive
   and the independent CPU implementation unchanged. Add captured RTL regression
   cases before accepting the correction.
2. Five probability cases remain after that ordering change: layer 9/position 51,
   layer 13/88, layer 14/120, layer 18/48 and layer 29/111. Calling the exact
   `Sleef_expf16_u10` exported by the pinned `libtorch_cpu.so`, followed by the
   existing sum and reciprocal normalization model, removes these differences.
   The current Q48 exponential, NumPy exponential and `torch.exp` do not reproduce
   this kernel's rounding on these inputs. Implement a bit-accurate candidate
   for SLEEF's FP32/FMA sequence and validate it against the pinned library before
   changing RTL. Separate rounded multiplication and addition cannot substitute
   for fused multiply-add.

These are diagnostic experiments, not completed implementation acceptance.
The exploratory native probe is `build/sleef_probe.c` / `.so`; promote a
reproducible regression with source provenance as part of the implementation.
Rerun all 4020 comparisons after both corrections, then integration simulations
and a fresh routed build. After board recovery, repeat physical attention,
isolated layers, autonomous generation, context profiling and independent CPU
token comparisons. Preserve all existing failing captures.

The pinned CPU softmax invokes vector exponential and reciprocal multiplication
in [PyTorch 2.8.0 SoftMaxKernel.cpp](https://github.com/pytorch/pytorch/blob/v2.8.0/aten/src/ATen/native/cpu/SoftMaxKernel.cpp).
Its SLEEF submodule is commit `5a1d179df9cf652951b59010a2d2075372d67f68`;
the [exponential implementation](https://github.com/shibatch/sleef/blob/5a1d179df9cf652951b59010a2d2075372d67f68/src/libm/sleefsimdsp.c)
is available locally at `.cache/sleef-pinned/sleefsimdsp.c` for inspection.
Retain the upstream license and attribution if porting its implementation.

All external web access for this project is read-only, per the user's rule.
