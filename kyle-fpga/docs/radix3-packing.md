# Five-trit weight format and streaming decoder

The candidate stores each five adjacent projection weights in one byte using
`-1 -> 0`, `0 -> 1`, `+1 -> 2`, with the first weight as the least significant
base-three digit. Byte values 243–255 are invalid. Each row starts on a 16-byte
beat boundary; its stride is `16 * ceil(columns / 80)`. Padded weights must be
zero-valued (digit 1), so a fully padded byte is 121. The 6912-column rows use
1392 bytes and contain 48 padded zero weights. The 2560-column rows use 512 bytes.

The full candidate image uses ABI 2 and magic `BITNET2\0`; BF16 tensors retain
their exact checkpoint bytes. Tensor offsets, KV and scratch are recalculated,
and the final reserved DDR page remains available for the startup identity marker.
The ABI-1 loader/firmware must reject this image. Do not deploy it until the
radix-3 matvec, descriptors, layout constants and loader are integrated together.

```bash
.venv/bin/python -m tools.radix3_model build --output build/model-radix3
.venv/bin/python -m tools.radix3_model verify --output build/model-radix3
.venv/bin/python -m unittest discover -s tests -p test_radix3.py -v
.venv/bin/python -m tools.sim_radix3
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -nojournal \
  -source scripts/synth_radix3.tcl -log build/radix3-synthesis.log
```

The builder refuses an existing output directory. The independent verifier
compares each source projection code by checkpoint plane and column directly
against candidate byte positions and base-three digits; it does not call the
packing/unpacking helper. It also compares every BF16 byte, validates padding,
tensor/image checksums, model layout and source provenance.

Full checkpoint verification passes for all 542 tensors, including
2,084,044,800 ternary weights. Image size falls from 1,179,783,168 bytes to
1,076,318,208 bytes (about 8.77%). BF16 embedding/LM-head storage is unchanged,
so the image reduction is smaller than the approximately 20% projection-weight
reduction. This does not establish a chatbot throughput improvement.

`rtl/radix3_decode.sv` uses eight independent dual-read synchronous ROMs and an
elastic output register to decode all 16 incoming bytes in parallel. It accepts
one 128-bit beat per cycle and emits 80 two-bit ternary codes plus error/last.
Simulation checks all 256 byte values in every byte position, continuous issue,
random stalls, stable blocked output, last/error alignment and reset discard:
1536 output beats pass. Invalid bytes raise an error and decode to neutral zeros.

The standalone timing fixture passes routed 200 MHz timing: WNS +1.993 ns,
WHS +0.050 ns. It consumes eight RAMB18 blocks (four BRAM tiles), four LUTs and
298 registers including 296 fixture registers. These are standalone results,
not full-accelerator timing or a changed board clock. Four such decoders would
nominally consume 16 BRAM tiles; shared ready routing and integration still need
measurement. The [80-term core and dual DMA](matvec-parallel.md) are now implemented
and verified separately; these decoder numbers describe the original standalone test.

Evidence: [model verification](results/radix3-2026-09-20/model-verification.json),
[decoder simulation](results/radix3-2026-09-20/simulation-results.json), and
[standalone routed receipt](results/radix3-2026-09-20/routing-results.json).

The production packer now supports `--abi-version 2` and reproduces the candidate
image and manifest exactly. Packing, image headers, layer-address derivation and
generated loader constants share the versioned model layout. ABI 2 is now the
development default; the running RC1 board installation remains separate.
Next: validate complete layers and
generation, then measure full-model TTFT/decode against RC1.
