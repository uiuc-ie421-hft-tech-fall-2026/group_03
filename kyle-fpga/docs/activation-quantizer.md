# BF16 activation quantization

The quantizer implements the configured `ActQuant` operation for BF16 vectors:
per-token absmax with an FP32 `1e-5` floor, FP32 reciprocal then multiplication
by 127, FP32 activation multiplication, nearest-even integer rounding,
dequantization rounded to BF16, and exact shared int16 coefficients. The
[numerical contract](numerical-contract.md) explains why dequantization rounding
must happen before the ternary dot product.

## Tables and exact arithmetic

BF16 absmax has only seven fraction bits. For normal reciprocal results, binary
exponent changes commute with the two FP32 scale operations. A 128-entry base
scale bank therefore covers all regular exponents. BF16 exponents 253 and 254
have separate 128-entry banks because the reciprocal can become subnormal.
One additional entry covers the FP32 floor, for 385 FP32 scale words total.
The first BF16 absmax at or above the floor is `0x3728`.

Dequantized magnitudes for the 128 quantization levels share one 128-entry
coefficient bank per absmax fraction, plus a floor bank. This is 16,512 positive
int16 coefficients. Negation applies the activation sign. The common shift is
`absmax_exponent - 141`, or -31 in the floor regime. The floor shift can differ
from the minimal shift obtained by inspecting the resulting vector; it still
reconstructs every dequantized value exactly. Zero coefficients erase signed-zero
distinctions, as in the existing integer projection representation.

`tools/gen_quant_tables.py` emits the ROM files and their hash manifest, and
audits every finite positive BF16 absmax encoding against independent NumPy FP32
reciprocal, multiplication and dequantization. All 32,640 scale encodings and
4,177,920 reconstructed values match. Negative levels follow by sign symmetry.
For a finite vector whose true absmax is used, the rounded level magnitude is
at most 127; the source's -128 clamp endpoint is never reached.

```bash
.venv/bin/python -m tools.gen_quant_tables
.venv/bin/python -m tools.gen_quant_tables --check
```

The generated files `rtl/quant_scale.mem`, `rtl/quant_coeff.mem` and
`model/quant_tables.json` are tracked build inputs. The generator leaves unchanged
files untouched. The Vivado build verifies the tables with the project Python,
isolated from Vivado's bundled Python environment, and includes both ROM files
in the project. Simulators copy them into their individual run directories.

## Streaming implementation

`bf16_quant_params.sv` has two elastic stages for the scale ROM and exponent
adjustment. `bf16_quant_element.sv` has four: exact 8-by-24-bit significand
multiplication, FP32 product rounding followed by integer rounding, coefficient
ROM lookup, and sign application. The FP32 product rounding is retained because
it can move a value onto an integer half-way boundary. Direct rational rounding
is not a substitute for the specified operation order.

`bf16_quantizer.sv` accepts 128-bit BF16 beats, caches the vector in block RAM,
and reduces eight magnitudes per beat through a balanced maximum tree. It then
replays one activation per cycle through the element pipeline. A prefetched word
keeps successive eight-element groups continuous, including under stalls.
Eight coefficients are packed into each output beat, with the vector's shared
shift held stable. The input supports nonzero multiples of 64 through 6912
columns. No intermediate activation buffer is written to DDR.

The cache uses one synchronous memory read with a muxed address for initial
loading and prefetch. Separate constant-address and variable-address reads
prevented Vivado from recognizing the RAM and produced about 110,000 cache
flip-flops in the first build. The corrected cache infers four block RAM
primitives. Board builds now reject synthesis warnings that a requested RAM
was not inferred, before launching implementation.

Nonfinite input elements contribute zero and poison the command. The maximum
reduction ignores them, allowing all expected data and responses to drain.
Descriptor and input-length errors also invalidate the command. This behavior
provides deterministic error handling; it does not define successful model
inference for nonfinite activation inputs.

The DMA starts the matrix core and quantizer together. It routes the BF16 read
stream to the quantizer, waits for the last coefficient beat to reach the core's
cache, then fetches weights. The output scaler automatically uses the quantizer's
shift. Matrix format bit 2 enables BF16 input and overrides the int8/int16 input
selection in bit 0. Manual shift configuration is ignored in this mode.
Format 6 selects a complete BF16-input/BF16-output projection; format 4 exposes
the intermediate int32 coefficient sums for diagnostics. Capability bit 6
advertises BF16 input, and matrix error bit 8 reports quantizer failure.

## Verification

```bash
.venv/bin/python -m tools.sim_quant --params
.venv/bin/python -m tools.sim_quant --reference build/reference/layer0
.venv/bin/python -m tools.sim_quant --vector --reference build/reference/layer0
.venv/bin/python -m tools.sim_matvec --dma --checkpoint .cache/model/model.safetensors
.venv/bin/python -m tools.sim_dot --control --checkpoint .cache/model/model.safetensors
```

Parameter simulation covers all 32,768 absmax bit patterns, including invalid
encodings. Element simulation checks 2,319,576 cases, including 111,360 actual
reference activations, mantissa combinations, exponent distances, both signs,
floor values, invalid scalar inputs, tags, stalls and full-pipeline reset.
Whole-vector simulation passes 54 vectors, including all 35 captured projection
inputs, tiny/large values, invalid elements, length markers, descriptor bounds
and reset during loading and blocked output.

The integrated simulations pass 52 core matrices and 66 DMA commands, including
BF16 input/output, integer diagnostic output, exception propagation and reset
during quantization. AXI-Lite tests exercise all eight format-bit combinations
and verify that a deliberately incorrect manual shift does not affect BF16-input
results. Physical results are recorded separately in the matrix bring-up guide.

## Physical KV260 result on 2026-09-10

All 128 fixtures pass (364,616 output values), including 113,920 reference BF16
outputs starting from original BF16 inputs. Full projection operations sustain
5.422–5.963 Gterms/s at 100 MHz with zero compute stalls. The quantizer replays
one input element per cycle before weight streaming; this fixed per-vector cost
is more visible on the 640-row K/V matrices than on the 6912-row FFN matrices.

The integrated design uses 11,520 LUTs, 7,766 FFs, 34 BRAM tiles and two DSPs,
with WNS +0.794 ns and WHS +0.011 ns. All control and DDR regressions pass on the
same firmware. See the [full result record](results/activation-quantization-2026-09-10.json)
for every fixture, counter, source hash and firmware identity. This verifies
complete projections; normalization and the rest of a PL layer remain pending.
