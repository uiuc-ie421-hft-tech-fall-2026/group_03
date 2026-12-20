# Resident model image

The model loader places the complete relocatable image at the accelerator DDR
base, `0x800000000`. The image occupies 1,179,783,168 bytes and contains the
header, all 542 checkpoint tensors and alignment padding. KV and scratch follow
at offsets defined by `model/layout.json`; the loader does not write them.
`ps/model_config.h` is generated from the same layout as the PL constants.

## Loading and verification

The host packer verifies the original checkpoint SHA-256. The independent model
verifier then compares every BF16 tensor and every ternary row/column with that
checkpoint. The board-side validator requires the canonical tensor layout,
configuration and source lock, the image SHA-256, the exact header and all tensor
hashes. It uses only the Python standard library.

The C loader checks the compiled image geometry, acquires the shared UIO lock,
rejects an active DDR engine, and validates the live no-map reservation against
unmasked Linux System RAM ranges. It maps only the model region through
`/dev/mem` with `O_SYNC`. Every physical access is an aligned volatile uint32
load/store, avoiding unsupported unaligned Device-memory accesses.

Loading first clears the eight-byte image magic. It copies the remainder of the
image and compares every word against the source file, including all alignment
padding. Only after that comparison succeeds does it publish and read back the
magic. An interrupted body load remains structurally invalid. The Python wrapper
checks the source image hash again after the C operation and records success only
when both checks pass. The full model is not duplicated in a userspace buffer;
the C copy/compare loops use 64 KiB chunks.

`verify-model` uses a read-only model mapping and compares every byte without
writing DDR. Its result includes the current boot ID and verified image hash.
A result file is a receipt for that invocation, never proof that memory survived
a reboot or remained unchanged. Consumers verify resident data under the shared
accelerator lock before use. The image header alone is not an authenticity or
context-validity check. KV initialization and semantic context state belong to
the forthcoming inference runtime.

Build the control firmware using the [matrix guide](matvec-bringup.md) before
the following transfer and activation commands.

```bash
.venv/bin/python -m tools.pack_model
.venv/bin/python -m tools.verify_model
python3 -m tools.gen_board_spec --check
make -C ps
python3 -m tools.board_model check build/model
python3 -m tools.kria_control push
python3 -m tools.kria_control deploy
python3 -m tools.kria_control push-model
python3 -m tools.kria_control load-model
python3 -m tools.kria_control verify-model
```

`push-model` validates the local artifact before transfer and verifies the image
and tensor hashes again on the board. `load-model` and `verify-model` fetch their
JSON results into `build/board/model-{load,verify}-results.json`. Run the SSH master
login described by the repository skill before these host commands. An existing
compatible control firmware must be active on the board.

## Projection checks against resident weights

```bash
python3 -m tools.kria_control push-matvec
python3 -m tools.kria_control resident-test
```

The board wrapper selects fixture entries with model tensors, checks that the
fixture and resident image hashes agree, and resolves tensor/weight-scale offsets
from the validated manifest. The C benchmark takes the UIO lock and verifies the
entire model before issuing any matrix command. It compares each fixture's packed
weights against the resident tensor, reads BF16 weight scales from the resident
image, and programs the matrix DMA weight address as `DDR_BASE + tensor.offset`.
The model mapping is read-only in this process. Activations and output canaries
use scratch; fixture weights are consumed for comparison without copying them
into scratch.

The current five-token layer-0 fixture set supplies 112 resident projections,
including all seven matrices in int8, shared-int16, scaled-BF16 and original-BF16
modes. The 16 synthetic exception fixtures are retained by the separate
`matvec-test` scratch path. Results in `build/board/resident-results.json` include
every physical weight address, whether scaling came from the resident image,
full-command cycles, DDR beats/stalls and the one-time model verification cost.
Projection Gterms/s excludes model loading, readback and fixture preparation.

## Host checks

```bash
.venv/bin/python -m unittest discover -s tests -v
cc -O2 -std=c11 -Wall -Wextra -Werror -Ips tests/model_memory_test.c ps/model_memory.c ps/uio_control.c -o build/model_memory_test
build/model_memory_test build/model/model.bin
```

The C test uses a full-size host memory allocation (about 1.2 GB) and the real
copy/compare functions. It verifies deferred header publication and rejection
of corruption at the last word, a 64 KiB chunk boundary and the header. Python
checks cover manifest offsets, KV overlap, provenance, missing tensors, malformed
hashes, truncated images, header padding and payload/tensor corruption. Expected
negative C cases print failure messages; the parent requires their nonzero exit
status before reporting PASS.

## Physical KV260 verification on 2026-09-10

The complete 1,179,783,168-byte image passed DDR load and readback. The C copy
phase took 75.288 seconds (15.670 MB/s), and its full comparison took 64.339
seconds (18.337 MB/s). These initialization timings include source-file reads
and aligned uncached CPU accesses; separate Python hash validation adds time.
They are not PL DDR-bandwidth or inference-throughput measurements.

All 112 resident projections pass, verifying 364,544 output values, including
113,920 original-BF16-input reference outputs. Complete BF16 projections sustain
5.419–5.963 Gterms/s at 100 MHz, with zero compute stalls. The benchmark's separate
full-image verification took 42.804 seconds. All 128 scratch fixtures, 24 DDR
commands and the control/interrupt/arithmetic regression also pass with the
updated PS software. See the [result record](results/resident-model-2026-09-10.json)
for source and artifact identities, every resident tensor address and counter,
and the final read-only verification after scratch traffic.
That final verification passed all image bytes in 33.990 seconds with no DDR
writes, confirming that the regressions preserved the resident model.

The model is resident, but KV initialization, RMSNorm, complete transformer
layers, sequencing and end-to-end inference remain unimplemented.
