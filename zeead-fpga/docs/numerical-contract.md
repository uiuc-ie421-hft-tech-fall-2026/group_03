# BF16 numerical contract and layer reference

Current contracts are documented in [weighted V](weighted-v.md),
[softmax normalization](softmax-normalization.md), and the
[deployed parallel head](parallel-lm-head.md). The sections below retain the
bring-up audits. In particular, the branch now uses the RTL exponential model
and reciprocal-then-multiply softmax normalization; the deployed board still
uses the preceding direct-division softmax. The weighted-V pair/block reduction
is deployed, but full-model CPU equivalence remains unresolved at position 133.

## Initial dense LM-head contract (2026-09-12)

The planned dense BF16 head accumulates products exactly as signed integers,
rounds once to BF16 with ties-to-even, and selects the lowest vocabulary index
among equal maxima. A 315-bit signed accumulator at base exponent -170 covers
all finite BF16 hidden inputs with the verified pinned embedding-weight range.
Nonfinite operands and an incompatible model are outside this contract.

Exact accumulation matches all five recorded full-vocabulary winners and eight
autoregressive choices for the reference prompt, while differing from CPU BF16
logits in the documented cases. The CPU also varies slightly with matrix shape.
Hardware must match exact arithmetic targets bit for bit while retaining
independent CPU logit and generated-token comparisons. This contract has not
yet been implemented or verified in PL. See [LM-head evidence and bounds](lm-head.md).

## Attention arithmetic audit (2026-09-11)

`tools.attention_reference` reconstructs attention from captured Q/K/V outputs.
Half-split RoPE rounds each multiply to BF16 before adding and rounding again.
QK products accumulate in FP32, then round to BF16 before score scaling and
another BF16 rounding. Softmax uses FP32 max subtraction, exp, sum, and division,
with 16 interleaved sums followed by a fixed half-to-half reduction tree,
then rounds probabilities to BF16. Weighted-V products accumulate in FP32 and
round the result to BF16. Each consecutive group of four query heads shares one
KV head's stream (20 query heads map to five KV heads).

The current candidate matches all 500 attention probabilities and 12,800
attention output elements in the fixed five-token trace. Four focused tests cover
causal/group mapping and comparison with the pinned upstream functions for
prefill and cached-position decode at lengths 1, 5, and 17, including separate
RoPE comparisons, the explicit lane-reduction schedule, and decode probabilities
at lengths 128, 512, 4096, 17, 127, 511, 513, and 4095. Run:

```bash
.venv/bin/python -m tools.attention_reference
.venv/bin/python -m unittest discover -s tests -p test_attention.py -v
```

This is a verification model. It currently consumes captured sine/cosine values
and uses NumPy FP32 exp. Neither hardware coefficient generation nor hardware
softmax is implemented or verified by this audit. These matches also do not
prove serial accumulation matches every backend at all context lengths.
Evidence: [`attention-reference-2026-09-11.json`](results/attention-reference-2026-09-11.json).

`rtl/bf16_rope_pair.sv` now implements the two half-split output elements as a
four-stage pipeline with global backpressure. One pair can be accepted each
cycle when the output is ready. `tools.sim_rope` checks synthetic BF16 bit
patterns and all Q/K checkpoint pairs, including non-finite values, last markers,
stalls, and reset. The cosine and sine inputs apply to both halves of a pair.
Run `.venv/bin/python -m tools.sim_rope`. It is now integrated with PL coefficient
generation and DDR control; see the physical evidence in [RoPE integration](rope.md).

The separate `rtl/rope_coefficients.sv` now generates coefficients from a
12-bit position and 6-bit half-head dimension. `tools.rope_constants` produces
64 static FP32 inverse frequencies from the pinned model and 40 Q40 arctangent
constants. The engine rounds position × frequency to FP32, reduces the angle,
performs 40 shift/add CORDIC iterations, converts through FP32 to BF16, and
handles zero angle exactly. Exhaustive XSim matches all 524,288 BF16 results
for the full context, including signed near-zero results; it also verifies
ready/valid stalls and reset. No per-position coefficient table is supplied
by PS. Rotation and DDR integration now pass routed timing and physical Q/K
fixtures at positions 0–4 and 4095; exhaustive coefficient coverage remains
simulation evidence.

```bash
.venv/bin/python -m tools.rope_constants --check
.venv/bin/python -m tools.sim_rope_coefficients
```

The combined `rope_head_engine` accepts a position and head count (1–25), then
consumes and produces contiguous BF16 heads as 128-bit beats. It generates
coefficients internally and caches the last position across commands; changing
position or resetting forces regeneration. Each head is fully buffered before
rotation so the two halves can be paired without changing DDR layout. Done
asserts only after the final output beat is accepted. Descriptor, input-marker,
and non-finite errors are separate status bits. Run
`.venv/bin/python -m tools.sim_rope_head` for checkpoint, boundary, cache,
backpressure, and reset checks. DMA/control integration and physical verification
now pass on the RoPE-enabled `0x1ff` firmware.

## Long-context attention limitation

The fixed five-token match does not establish long-context equivalence.
`tools.audit_attention_decode` now reproduces synthetic cached decode with the
actual 20-query/5-KV-head geometry on the pinned one-thread AVX512 CPU reference.
The initial serial-softmax audit found mismatches at 512 and 4096. Replacing
that denominator with 16 interleaved FP32 sums and a fixed reduction tree makes
all probabilities match in those cases. All intermediates now match at 128 and
512; five weighted-V output elements still differ at 4096, including when
reference probabilities are supplied. The five-token trace still matches.

This leaves weighted-V reduction as an unresolved arithmetic choice for
attention RTL. NumPy exp remains the host oracle. The new standalone negative
exponential RTL now passes its sampled numerical/stream tests and synthesis;
see [softmax](softmax.md). The complete row engine and QK-to-probability stream
now pass simulation and standalone synthesis; physical integration remains pending.
No error tolerance has replaced the fixed-trace
acceptance requirement. The original serial audit remains historical evidence.
The following audit intentionally exits nonzero while these differences exist:

```bash
.venv/bin/python -m tools.audit_attention_decode
```

The tracked [lane-sum audit](results/attention-lane-sum-2026-09-11.json) includes
the deterministic seed, geometry, backend, source hashes and maximum errors.

## Projection arithmetic

The checkpoint's offline `AutoBitLinear` rounds dequantized activations to BF16
**before** the ternary dot product. Moving the activation scale after an int8 dot
changes results. The checkpoint `weight_scale` then multiplies the BF16 linear
output, with another BF16 rounding boundary. These operations come from the
[pinned quantization source](https://github.com/huggingface/transformers/blob/096f25ae1f501a084d8ff2dcaf25fbc2bd60eba4/src/transformers/integrations/bitnet.py).

For each token vector `x`, the CPU reference evaluates:

```text
m = max(abs(FP32(x)), 1e-5)
s = FP32(FP32(1 / m) * 127)
q = clamp(round_nearest_even(FP32(x) * s), -128, 127)
a = BF16(FP32(q / s))
linear = BF16(ternary_matrix @ a)
output = BF16(linear * BF16(weight_scale))
```

The reciprocal followed by multiplication reproduces eager PyTorch's scalar
division dispatch; replacing it with one FP32 division can change scale bits.
The compiled quantization path also passes the recorded layer vectors. BF16
casts use round to nearest, ties to even. `tools/numerical.py` makes these
boundaries explicit and provides the candidate integer projection calculation.

## Exact representation of the dequantized vector

For finite normal nonzero `a`, the quantization levels span at most a factor of
128. Their BF16 exponents differ by at most seven. Let `E` be the largest biased
BF16 exponent in the vector, and let each element have biased exponent `e`,
seven fraction bits `f`, and sign `sign`. Then:

```text
c = sign * (128 + f) * 2**(e - E + 7)
a = c * 2**(E - 141)
```

The signed coefficient `c` fits int16 (magnitude at most 32640). All coefficients
share the same power of two. Signed zeros map to integer zero; an all-zero
vector uses shift zero. At the maximum 6912 input columns, the worst sum
magnitude is 225607680, safely within int32. The candidate projection computes
the exact int32 ternary sum, converts it to FP32, applies the shared power of
two, rounds to BF16, multiplies by the checkpoint scale and rounds to BF16 again.

This representation preserves each accepted activation exactly. It does not
prove identical accumulation to every floating-point backend: FP32 reduction
order and intermediate rounding can differ from an exact integer sum. The
recorded bitwise matches cover the specified CPU reference and vectors.
[PyTorch documents backend and reduction-order differences](https://docs.pytorch.org/docs/main/notes/numerical_accuracy.html).
Subnormal nonzero BF16 values, nonfinite values, and exponent windows wider than
seven are rejected by the converter. Broader exceptional-value handling remains
part of the future quantizer integration.

## Reference execution and captured intermediates

`tools/fetch_reference.py` verifies five upstream files against immutable paths,
sizes and hashes in `model/source.lock.json`. `tools/reference_oracle.py` extracts
selected original definitions with Python AST. It preserves their numerical
bodies, adapts import/decorator plumbing, replaces the training checkpointing
base with `nn.Module`, and supplies default RoPE and squared ReLU dispatch.
The default removes compilation decorators; `--compiled` retains the original
`torch.compile` decorators. This is an inference-only CPU oracle with eager
attention, not a replacement for the full Transformers package.

`tools/layer_reference.py` verifies the checkpoint hash, loads actual BF16
embeddings/norms/scales and ternary weights, and executes the original decoder
layer. It records normalization and projection inputs/outputs, squared ReLU,
RoPE sine/cosine, attention probabilities, and final layer output as BF16 bits
in `layer_vectors.npz`. Each projection also records int8 quantization levels,
FP32 scale, int16 coefficients, shared shift, and int32 row sums. Original
`AutoBitLinear` outputs are compared with the separate integer calculation.

The oracle uses PyTorch `2.8.0+cpu`, one CPU thread, and disables denormal flushing.
Default tokens are `[128000, 9906, 11, 1917, 0]` with a causal attention mask.
`--layer N` selects an isolated layer fed directly from embeddings; it does not
execute preceding layers or test cached autoregressive decoding.

```bash
.venv/bin/pip install --index-url https://download.pytorch.org/whl/cpu -r requirements-reference.txt
.venv/bin/python -m tools.fetch_reference
.venv/bin/python -m unittest discover -s tests -v
.venv/bin/python -m tools.layer_reference
.venv/bin/python -m tools.layer_reference --tokens 128000 --output build/reference/layer0_single
.venv/bin/python -m tools.layer_reference --compiled --output build/reference/layer0_compiled
```

The optional compiled run needs a C++ compiler and matching Python development
headers. On the development host, the Ubuntu Python 3.12 development package was
extracted under `.cache/python-dev` without installing it into the host system.
That run used:

```bash
CPLUS_INCLUDE_PATH="$PWD/.cache/python-dev/usr/include/python3.12:$PWD/.cache/python-dev/usr/include" \
TORCHINDUCTOR_CACHE_DIR="$PWD/.cache/torchinductor" \
.venv/bin/python -m tools.layer_reference --compiled --output build/reference/layer0_compiled
```

## Verification on 2026-09-09

| Layer-0 input / quantization execution | Projection outputs | Shared-coefficient mismatches | Int8 dot with later scaling mismatches |
| --- | ---: | ---: | ---: |
| Five tokens / eager | 113920 | 0 | 35869 |
| Five tokens / compiled | 113920 | 0 | 35869 |
| One token / eager | 22784 | 0 | 7541 |

All runs also have zero activation-quantization mismatches. The nine Python
tests pass, including BF16 rounding boundaries and exact reconstruction of
4,751,358 finite quantized/dequantized values across BF16 scales. These results
validate the representation and projection calculation; they are not a hardware
layer comparison or an end-to-end model accuracy result.

`rtl/bf16_to_shared.sv` implements one elastic conversion stage. It accepts an
element and its vector's maximum exponent, and returns an int16 coefficient
with an error flag. Invalid inputs return zero plus error. Simulation checks
655360 cases covering every BF16 encoding across ten exponent-window choices,
input/output stalls, held output stability, and reset recovery.

```bash
.venv/bin/python -m tools.sim_shared
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -source scripts/synth_shared.tcl -log build/synth_shared.log -journal build/synth_shared.jou
```

The registered timing fixture routes on K26 at 200 MHz with WNS +2.654 ns,
WHS +0.046 ns and zero unconstrained internal endpoints. It uses 42 LUTs and
64 FFs total, including 46 boundary fixture FFs; no DSP or RAM. Only the fixture's
external ports are false-pathed. The fixture is not a functional stream adapter.
See the [result and provenance record](results/numerical-2026-09-09.json).

The deployed DDR matrix engine accepts original BF16 activations as well as int8
or int16 coefficients. Its [activation quantizer](activation-quantizer.md) computes
absmax, the FP32 scale, quantized levels and shared coefficients in PL. It uses
coefficient ROMs directly; the standalone BF16-to-coefficient converter above is
retained as a verified arithmetic primitive. All 113,920 five-token reference
projection outputs match bitwise on hardware with original BF16 inputs; see
[matrix bring-up](matvec-bringup.md). Next steps are normalization and the rest
of the layer. A complete PL layer and full-model inference remain unimplemented.

## Projection output scaling RTL

`bf16_projection_scale.sv` implements four elastic stages: int32-to-FP32,
power-of-two scaling followed by BF16 rounding, an exact BF16 significand
product, and BF16 product rounding. Every stage preserves the row's last/error
tags under backpressure. The incoming error or a nonfinite operand/result marks
the output erroneous; the arithmetic still emits its IEEE value, with NaNs
canonicalized to `0x7fc0`. Signed zero and gradual underflow are preserved.

The initial FP32 cast must precede the BF16 cast. For example, integer 16842753
rounds to FP32 16842752, then to BF16 `0x4b80`; direct integer-to-BF16 rounding
would produce `0x4b81`. A dedicated hardware fixture targets this distinction.
`bitnet_float_pkg.sv` provides bounded significand rounding and conversion
functions; `scale_integer_fp32` accepts only the normal-or-zero output of the
integer conversion, not arbitrary FP32 subnormal inputs.

`bf16_mul.sv` also operates independently as a two-stage stream. Its exact
product has at most sixteen significant bits. At BF16 rounding thresholds,
including the smallest subnormal half-step, those bits remain representable in
FP32. Thus its direct BF16 product rounding preserves the result of multiplying
BF16 operands in FP32 and then rounding to BF16. Simulation compares against
NumPy FP32 arithmetic over 1,707,328 pairs: every BF16 encoding against 23
boundary/special/sign patterns plus 200,000 random pairs.

The combined output stage passes 502,269 cases, including all 113,920 captured
BF16 layer projection outputs, integer conversion ties, the full signed 9-bit
shift range, overflow, subnormals, signed zero, special values, backpressure,
sideband errors, and reset recovery.

```bash
.venv/bin/python -m tools.sim_scale --multiply
.venv/bin/python -m tools.sim_scale --reference build/reference/layer0
```

Matrix format bit 1 selects this stage and BF16 result packing. Quantization,
coefficient generation and the shared exponent still come from the host. This
does not implement the BF16 activation-input half of an `AutoBitLinear` layer.

## Normalization, activation and residual contract

Nothing in the model is stored as FP32. The packed image holds 332 BF16 tensors
and 210 ternary tensors, and the KV cache is BF16. FP32 appears only as
operator-internal precision that the reference defines, in three places.

`BitNetRMSNorm.forward` casts to FP32 explicitly, so the square, the reduction,
the division by the row length, the epsilon addition and the reciprocal square
root are all FP32 before the result returns to BF16:

```text
x     = FP32(BF16 row)
total = eight-lane, four-stream FP32 cascade sum of FP32(x*x)
var   = FP32(total / FP32(columns))
inv   = FP32(1) / sqrt(FP32(var + 1e-5))
y     = BF16(BF16(x*inv) * FP32(BF16 norm weight))
```

`torch.rsqrt` on an FP32 CPU tensor is **not** a correctly rounded reciprocal
square root. It is a correctly rounded square root followed by a correctly
rounded reciprocal, and the two disagree for about a quarter of all FP32 inputs
(519,548 of 2,000,000 random encodings). Hardware therefore performs the two
operations separately. `tools.numerical.rms_norm` records this contract.

BF16 squares have at most sixteen significant product bits, so they are exact
in FP32 when representable without underflow or overflow. Reduction order does
affect this model: the original serial reduction matched the captured layer-0
rows but produced 17 BF16 input-normalization differences at layer 17. The
corrected vector core uses the pinned CPU cascade: eight lanes, four streams,
sixteen-row chunks, tail vectors added to stream zero after cascade merging,
then ordered stream and lane combination. Two banks suffice for supported
lengths 8–6912. [Root cause and verification](rms-reduction-fix.md).

BF16 elementwise arithmetic follows torch, which evaluates in FP32 and rounds
back. That intermediate rounding turns out never to change a result: a product
of two eight-bit significands is exact in FP32, and for addition a BF16 midpoint
lies a half unit away, so a nearby addend produces an exact sum of about sixteen
significant bits. An exact rational comparison over 12,810 adversarial pairs,
covering midpoint offsets, subnormal and overflow boundaries and both signs,
found no disagreement between the FP32 path and a single correctly rounded BF16
addition. The FP32 adder is required regardless, because the sum of squares
needs far more than eight significand bits.

The verified layer-0 dataflow, with BF16 at every boundary, is:

```text
embeddings -> input_layernorm -> q/k/v projections
attention output -> attn_sub_norm -> o_proj
embeddings + o_proj -> post_attention_layernorm -> gate_proj, up_proj
relu2(gate) * up -> ffn_sub_norm -> down_proj
post_attention_layernorm input + down_proj -> layer output
```

`tools.numerical.rms_norm` and `relu2` reproduce all 72,960 captured
normalization outputs, all 34,560 activation outputs, all 34,560 gate/up
products and both residual additions with zero bit mismatches, and match the
pinned `BitNetRMSNorm` oracle on random rows of both widths.

## FP32 primitives in RTL

`bitnet_fp32_pkg.sv` provides correctly rounded FP32 addition and multiplication,
each split into an operand-alignment half and a normalize/round half so the
halves occupy separate pipeline stages. A partial result denotes
`(-1)**sign * significand * 2**(exponent-150)` or a literal special value, which
lets addition, multiplication, division and square root share one rounding
stage. Subnormal operands and results, signed zero, infinities and canonical
quiet NaNs are supported.

Addition keeps guard, round and sticky bits below the aligned significands.
Three extra bits suffice because massive cancellation only occurs when the
exponents differ by at most one, and that case discards nothing.

`fp32_divide.sv` and `fp32_sqrt.sv` are iterative, because RMSNorm needs only
two divisions and one square root per vector. Division uses restoring long
division, one quotient bit per cycle for 26 cycles after a single
pre-subtraction that brings the remainder below the divisor; without that step
the recurrence is invalid whenever the numerator significand is the larger.
Square root uses restoring digit recurrence over two radicand bits per cycle for
25 cycles, with the significand pre-shifted so the radicand always holds an even
power of two times a value in `[1,4)` and the 25-bit root always lands in
`[2**24, 2**25)`. Both feed their final remainder into the shared rounding stage
as a sticky bit below the retained quotient or root.

```bash
.venv/bin/python -m tools.sim_fp32 --scale 25000
```

Two SystemVerilog hazards are worth recording, because both produced silently
wrong arithmetic. A multiplication inside a concatenation is self-determined and
truncates to the operand width, so the 48-bit product must be assigned through a
full-width variable. A signed member selected from a packed struct is not
reliably treated as signed, so the exponent is reinterpreted with `$signed`
before use.
