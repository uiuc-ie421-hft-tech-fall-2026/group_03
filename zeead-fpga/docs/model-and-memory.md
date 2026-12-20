# Model contract and DDR ABI v2

The authoritative model is pinned to revision
`04c3b9ad9361b824064a1f25ea60a8be9599b127`. The checkpoint recommends Transformers
revision `096f25ae1f501a084d8ff2dcaf25fbc2bd60eba4`; inspect that implementation
when resolving numerical questions, especially `AutoBitLinear` versus `BitLinear`.

## Audited architecture

| Property | Target |
| --- | --- |
| Layers / hidden / FFN | 30 / 2560 / 6912 |
| Query heads / KV heads / head width | 20 / 5 / 128 |
| Vocabulary / context | 128256 / 4096 |
| Token transport | uint32; 17 significant bits required |
| FFN activation | squared ReLU |
| Normalization epsilon / RoPE theta | 1e-5 / 500000 |
| Embedding and LM head | Tied, BF16, `[128256, 2560]` |
| Projection weights | Exact ternary values and one BF16 scale per matrix |

The layer computes input RMSNorm, Q/K/V projections, half-split RoPE, grouped
causal attention, attention sub-normalization, O projection, residual addition,
post-attention RMSNorm, gated squared-ReLU FFN, FFN sub-normalization, down
projection, and residual addition. Final RMSNorm precedes the shared LM head.
The source uses floating-point softmax; an FPGA approximation must be validated.

For the configured **offline AutoBitLinear** path, activation quantization uses
per-token absmax, a 1e-5 floor, nearest-even rounding, and signed int8 clipping.
Dequantization rounds each activation to BF16 **before** the dot product; an
int8 dot followed by scaling does not preserve that rounding. A shared-exponent
int16 representation preserves the dequantized BF16 values and matches the
tested CPU projection outputs. See the [numerical contract](numerical-contract.md)
for exact operation order, reference vectors, and current hardware boundaries.
The checkpoint `weight_scale` **multiplies** the BF16 linear output. The alternative
`BitLinear` class divides by a scale and must not be substituted without deriving
the conversion. BF16 rounding boundaries also require explicit reference tests;
an integer dot match alone does not establish full projection equivalence.

Primary sources: [pinned model config](https://huggingface.co/microsoft/bitnet-b1.58-2B-4T/blob/04c3b9ad9361b824064a1f25ea60a8be9599b127/config.json),
[reference model](https://github.com/huggingface/transformers/blob/096f25ae1f501a084d8ff2dcaf25fbc2bd60eba4/src/transformers/models/bitnet/modeling_bitnet.py),
[reference quantization](https://github.com/huggingface/transformers/blob/096f25ae1f501a084d8ff2dcaf25fbc2bd60eba4/src/transformers/integrations/bitnet.py).

## Storage contract

`tools/model_spec.py` validates all 542 checkpoint tensors and generates both
`model/layout.json` and `rtl/bitnet_model_pkg.sv`. Run
`python3 -m tools.gen_model_spec` after intentional contract changes, and use
`--check` to reject stale generated files. `tools.pack_model` uses that same
contract and emits `model.bin`, `manifest.json`, and the identical SV package.

All offsets are byte offsets relative to a runtime accelerator DDR base. No
physical address is safe to use until the reservation is verified on the board.
Every tensor starts on a 4 KiB boundary. BF16 is little-endian and copied exactly.
The LM head aliases the embedding tensor, consuming no additional DDR storage.

Checkpoint U8 matrices pack four output-row planes per byte. The current
ABI-2 image rearranges exact ternary values into row-major radix-3 encoding:
five trits per byte, with -1/0/+1 represented as 0/1/2. Rows use the padding
recorded in `model/layout.json`; no re-quantization occurs. ABI 1's two-bit
row-major format is historical and must not be loaded into current firmware.
Run `python -m tools.pack_model --abi-version 2`, then
`python -m tools.verify_model` with the pinned source checkpoint available.

The first page starts with little-endian `<8sIIQQQ>`: `BITNET1` plus NUL,
ABI version **2**, tensor count **542**, image size, KV offset and KV size.
Bytes 40–4095 are zero padding. The magic is unchanged between ABI versions;
validate the version, complete manifest and checksums.

The manifest contains each tensor's name, dimensions, format, offset, byte size,
and checksum, plus source provenance and the complete image checksum. It is
required alongside the image; the header does not embed tensor descriptors.
The [resident model loader](resident-model.md) now loads and verifies this entire
image on the physical KV260. Matrix tests resolve weight and scale addresses from
the same manifest; the complete transformer and generation scheduling now run in PL.

The BF16 KV layout is `[layer][K_or_V][kv_head][position][head_element]`.
Its 314572800 bytes cover all 30 layers and 4096 positions without duplicating
KV heads for GQA. KV values are not in `model.bin`: the generation/KV controllers manage validity and populate the cache during inference.
Model storage occupies **1,076,318,208 bytes**. The authoritative generated
layout includes KV and scratch offsets/sizes, and fits the 2 GiB reserved
region. Runtime descriptors and scratch allocations are implemented.
