# DDR matrix-vector computation

New internal layer support: matvec can fetch its BF16 weight scale directly
from resident DDR. Simulation and standalone synthesis pass; the public MMIO
path still selects immediate scales. See [resident scales](resident-scale.md).

Physical KV260 verification passes all 128 fixtures and 364,616 output rows.
This includes 113,920 reference BF16 outputs from original BF16 inputs with
activation quantization, ternary accumulation and output scaling entirely in PL,
plus the corresponding integer and host-coefficient checks. Complete BF16
projections sustain 5.422–5.963 billion terms/s at 100 MHz, with zero measured
compute backpressure. The design closes timing with WNS +0.794 ns and WHS
+0.011 ns, using 11,520 LUTs, 7,766 FFs, 34 BRAM tiles and two DSPs.
Measurements, fixtures and artifact/source hashes are tracked in
[the activation quantization result record](results/activation-quantization-2026-09-10.json).
The earlier [BF16 scaling](results/projection-scale-2026-09-09.json),
[int16](results/matvec-int16-2026-09-09.json) and
[int8](results/matvec-2026-09-08.json) results remain available.

`ternary_matvec.sv` caches a signed int8 or int16 activation vector in block RAM and consumes
row-major ternary weights at 64 terms per clock. Each 128-bit weight beat holds
64 two-bit codes. Code 0/1/2 means -1/0/+1; code 3 contributes zero and marks
the operation erroneous. The core emits signed int32 sums, one per output row.
The input vector is loaded once and reused for every row.
Int8 input beats are sign-extended during loading. Both formats share the same
1024-bit cache words (64 int16 coefficients) and arithmetic core; there is no
second matrix engine. Int16 inputs use little-endian two's-complement storage.

The synchronous cache read and its weight beat share an elastic pipeline stage.
This preserves operand pairing under backpressure and lets the arithmetic tree
consume one beat per cycle. Columns must be a nonzero multiple of 64; rows may
be any nonzero count through the model's FFN dimension. All seven target-model
ternary projection shapes fit these bounds.

`matvec_dma.sv` reads the activation vector and matrix through an ordered AXI
reader, feeds the core, packs four int32 or eight BF16 row results into each 128-bit output beat,
and writes them through an independent AXI writer. Unused words in the final
output beat are zero. Completion waits for the core and every write response.
Errors are sticky for the command; known traffic drains after a reported error.
An absent response requires resetting the accelerator and fabric together.
Optional BF16 scaling preserves the FP32 integer conversion, shared power of
two, BF16 linear rounding and BF16 weight multiplication. See the
[numerical contract](numerical-contract.md). Completion also waits for all scaled
results to reach DDR; core completion alone does not imply scaling has drained.

All three buffers must be aligned to 16 bytes and contained in the reserved DDR
region. The output buffer, including padding, must not overlap either input.
Bounds are checked before any AXI traffic. Arguments latch at command acceptance.
The activation span is `columns` bytes in int8 mode or `2*columns` in int16/BF16 mode;
this span is used for both address validation and read length.
BF16 input first passes through the [activation quantizer](activation-quantizer.md).
It computes the vector scale and shared coefficients in PL, then loads the same
int16 cache. The output scaler uses the resulting shift automatically; no
intermediate activation array is written to DDR.
The deployed interface uses HP1; the independent DDR diagnostic uses HP0.

## Verification and deployment

Install the optional [CPU reference dependencies](numerical-contract.md) before
generating the BF16 trace and shared-coefficient fixtures below.

```bash
.venv/bin/python -m tools.sim_matvec --checkpoint .cache/model/model.safetensors
.venv/bin/python -m tools.sim_matvec --dma --checkpoint .cache/model/model.safetensors
.venv/bin/python -m tools.sim_dot --control --checkpoint .cache/model/model.safetensors
.venv/bin/python -m tools.sim_scale --multiply
.venv/bin/python -m tools.layer_reference
.venv/bin/python -m tools.sim_scale --reference build/reference/layer0
.venv/bin/python -m tools.gen_quant_tables --check
.venv/bin/python -m tools.sim_quant --params
.venv/bin/python -m tools.sim_quant --reference build/reference/layer0
.venv/bin/python -m tools.sim_quant --vector --reference build/reference/layer0
.venv/bin/python -m tools.matvec_fixtures --reference build/reference/layer0
python3 scripts/sv_wrapper.py --no-project rtl/bitnet_control.sv
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -source scripts/build_control.tcl -log build/control-build.log -journal build/control-build.jou
python3 -m tools.package_control
python3 -m tools.kria_control push
python3 -m tools.kria_control push-matvec
python3 -m tools.kria_control deploy
python3 -m tools.kria_control matvec-test
```

The core simulation checks 52 matrices, selected rows spanning all four source
packing planes for each layer-0 projection, int8/int16 extremes, invalid codes,
activation/weight last flags, backpressure, and reset recovery. The DMA simulation
checks 66 commands, including output padding/canaries, overlapping/out-of-range
buffers, response errors, and reset while AXI requests are outstanding or quantization is active. The
AXI-Lite integration test exercises a 5x2560 matrix in all eight format-bit
combinations and its IRQ/counter interface. It checks byte strobes on format and
scaling registers, then changes both after submission to verify descriptor latching.

Hardware fixtures use all rows of all seven layer-0 matrices. The matrices sent
to PL are extracted from the packed model image, with each tensor hash verified.
Expected results come independently from the pinned original checkpoint's four
output-row planes and int32 arithmetic. With `--reference`, the generator verifies
the reference trace's checksum/provenance, reconstructs each projection from its
captured BF16 input and original checkpoint weights, and checks both int32 sums
and BF16 outputs before emitting int16 coefficient fixtures with either int32
or BF16 expected outputs. It also emits the original BF16 inputs for complete
PL quantization and projection, using the captured BF16 outputs as goldens. A
deliberately incorrect manual shift verifies automatic shift selection. All seven
projections for all five tokens are included.
Ten additional fixtures cover partial output
beats, -128/-32768 negation, the 6912-column accumulation bound, and invalid trits.
The BF16 cases additionally check subnormal outputs, signed zero, overflow, NaN
error propagation and the integer conversion rounding boundary. Together they
check 364,616 rows across 128 fixtures, including six native BF16 cases for
ordinary, zero, tiny, floor-regime, large and nonfinite inputs. Without
`--reference`, 23 fixtures are produced, covering 22,856 rows.

Fixture ABI 3 uses the eight-byte magic `BNTMVM3` followed by NUL, then eight
little-endian uint32 fields: columns, rows, activation bytes, weight bytes,
expected errors, format (bit 0=int16 input, bit 1=BF16 output, bit 2=BF16 input), nine-bit encoded
signed shift, and sixteen-bit BF16 weight scale. Activation bytes, packed weights,
and one uint32 expected result per row follow the 40-byte header. BF16 expected
bits occupy the low sixteen bits of each uint32. Fixture ABI is
separate from the unchanged register ABI and model-image ABI.

`board_matvec.py` verifies transferred fixture hashes before running the C
application. `matvec_bench` checks the live no-map reservation and System RAM
exclusion, takes the shared exclusive UIO lock, and places all test buffers in
scratch. It checks every row against its reference, padding, canaries, errors,
beat counts and interrupts. The host copies results to
`build/board/matvec-results.json`. Each record includes full-operation cycles,
read/write beats, memory wait, compute backpressure and host elapsed time.
`Gterms_s` is the number of integer dot-product terms divided by PL elapsed time;
it excludes loading fixture data from the host into scratch.

Native BF16 fixtures run activation quantization, coefficient construction,
matrix accumulation and BF16 output scaling entirely in PL. Integer fixtures
continue to support intermediate numerical checks. The full model still requires
normalization, attention, residual/FFN operations, layer sequencing, KV/context
handling and the PS chatbot. The [resident model path](resident-model.md) loads
and verifies the full image, then runs 112 model fixtures directly from resident
weight addresses with scales read from the image. Its result record includes
364,544 verified outputs; synthetic error fixtures continue to use scratch.

## Matrix registers

Offsets are relative to the existing 64 KiB AXI-Lite aperture. Capability bit 3
advertises matrix DMA; bit 4 advertises int16 coefficients, bit 5 BF16 output
scaling, and bit 6 BF16 input quantization. Register
ABI remains 1, with reset selecting the original int8 mode.
IRQ-enable/status bit 3 is its sticky completion source.

| Offset | Meaning |
| --- | --- |
| `0x200` | Write bit 0 to submit; busy submission returns SLVERR |
| `0x204` | Bit 0 busy, bit 1 done, bits 10:2 error field |
| `0x208`, `0x20c` | Activation address, low 32 and high 8 bits |
| `0x210`, `0x214` | Weight address, low 32 and high 8 bits |
| `0x218`, `0x21c` | Result address, low 32 and high 8 bits |
| `0x220` | Rows in bits 31:16, columns in bits 15:0 |
| `0x224` | Full operation cycles |
| `0x228`, `0x22c` | Read and write 128-bit beats |
| `0x230` | Read cycles with outstanding requests and no valid data |
| `0x234` | Weight-valid cycles blocked by the compute core |
| `0x238` | Write bit 0 to acknowledge completion |
| `0x23c` | Read/write bit 0: 0=int8, 1=int16 input; bit 1: 0=int32, 1=BF16 output; bit 2: BF16 input, overriding bit 0 |
| `0x240` | Read/write signed binary shift in bits 8:0; BF16 weight scale in bits 31:16; shift ignored for BF16 input |

The error field's bits are: 0 invalid command/buffer overlap, 1 AXI read,
2 AXI write, 3 core dimensions, 4 activation length marker, 5 weight length
marker, 6 invalid trit, 7 nonfinite scaling operand/result, 8 quantizer failure. Unused configuration
bits read zero and writes are ignored. Discard results when any error is set. Acknowledgement
clears done; the next command clears errors and counters.
