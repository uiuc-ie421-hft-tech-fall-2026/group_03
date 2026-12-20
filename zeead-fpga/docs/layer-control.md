# Public resident-layer control

The control block now connects the complete resident layer to the real matvec,
vector/RoPE and attention engines. Capability bit 10 (`0x400`) advertises this
interface; the complete capability mask is `0x7ff`. The MMIO aperture and AXI
ports are unchanged. This integration passes simulation, routed 100 MHz
timing and the [physical five-token layer suite](layer-deployment.md).

## Register interface

Offsets are relative to the existing 64 KiB UIO aperture. Address registers
use a 32-bit low word followed by the low eight bits of a high word.

| Offset | Register | Meaning |
| --- | --- | --- |
| `0x500` | Command | Bit 0 starts; bit 1 selects context clear instead of execution |
| `0x504` | Status | Busy bit 0, done bit 1, persistent fault bit 2, six layer error bits at 8:3 |
| `0x508/50c` | X | Input scratch address, 2560 BF16 elements |
| `0x510/514` | Y | Output scratch address; may equal X exactly |
| `0x518/51c` | Workspace | Scratch workspace base, `0x26000` bytes |
| `0x520` | Layer | Low six bits; valid layers 0–29 |
| `0x524` | Position | Low thirteen bits; valid positions 0–4095 |
| `0x528` | Cycles | Complete layer/clear busy cycles |
| `0x52c` | Stages | Active/failed stage at 4:0, successful stage count at 12:8 |
| `0x530` | Engine errors | Vector errors at 6:0, matvec errors at 24:16 |
| `0x534` | Attention errors | Multi-head at 3:0, cache at 10:8, COPY at 22:16, attention at 29:24 |
| `0x538` | ACK | Low-byte bit 0 clears idle completion/error status; busy ACK is ignored |
| `0x53c` | Workspace size | Read-only `0x26000` |
| `0x014` | IRQ enable | Existing register extended to bits 6:0; layer completion is bit 6 |
| `0x018` | IRQ sources | Layer done is bit 6; owned child DMA sources are suppressed while busy |

Layer error bits are descriptor, position/order, vector, matvec, multi-head and
requires-clear, in that order. See the [layer contract](layer-controller.md)
for the complete dataflow, scratch offsets and fault semantics.

Only low-byte strobes can trigger commands or ACKs. Configuration writes use
the existing byte-merge behavior, with reserved high bits masked. Configuration
may be changed while busy: the accepted layer descriptor is already latched,
and these writes configure a later command.

## Ownership and interrupts

A layer execute or clear command is accepted only when the layer controller
and all four DMA engines (including the DDR diagnostic) are idle. Otherwise
the write returns AXI-Lite SLVERR and has no command effect. Acceptance clears
previous DMA completion/error flags, even if the submitted layer descriptor
subsequently fails validation. Callers must consume any results they need
before submitting a new layer command.

While a layer runs, public matvec/vector/attention starts and ACKs return
SLVERR and do not reach the engines. DDR diagnostic starts and ACKs are also
rejected. Internal layer commands and ACKs retain exclusive ownership across
every intermediate stage and cache copy/head operation. Global IRQ sources
2–5 are masked while the layer owns the engines, and only the final layer
completion is exposed through bit 6. Software and dot-product IRQ behavior is
unchanged. A new layer start or clear while busy also returns SLVERR.

These rules protect an executing command. Between layer commands, software
must preserve resident weights and valid cache contents. Clear the context
after diagnostic operations that alter those buffers. Shared PS helpers hold
the existing UIO lock and now reject an abandoned active layer before any
client can modify MMIO or reserved memory.

## Verification and deployment workflow

```bash
.venv/bin/python -m tools.sim_dot --control --checkpoint .cache/model/model.safetensors
.venv/bin/python -m tools.sim_layer --control
.venv/bin/python -m tools.layer_board_fixtures
make -C ps
```

The public-control layer test runs the actual engines against resident packed
weights and the five-token oracle. It passes 20 layer commands and 126 stage
comparisons / 434,560 BF16 elements. It retains the private integration's
canary, cache, in-place, source-byte and AXI-fault checks. Additionally it
rejects execution and clear while each real diagnostic/matvec/vector/attention
engine runs; injects competing starts/ACKs in stages 0, 1, 6, 11 and 17 of each
reference token; mutates queued configuration; tests zero-strobe commands and
ACKs; and seeds all four stale DMA completion flags before each layer.
The final IRQ and status/detail reads pass through real stalled AXI-Lite
transactions. Existing component/control regression and all 67 dot packets
also pass; all 26 host tests pass.

[Integration evidence](results/layer-control-dma-2026-09-12.json) records the
tested source/fixture hashes and command measurements.

`layer_board_fixtures` packages five binary fixtures from the verified
simulation artifacts, checking source and fixture hashes first. Each carries
input embeddings and sixteen remaining intermediate vectors. The two raw Q/K
projection outputs are overwritten by RoPE and are compared in simulation;
the physical benchmark compares their rotated forms. Physical coverage is
therefore 58,880 BF16 elements per token, 294,400 across five tokens.

`ps/layer_bench` performs transport and bit comparisons only. It verifies all
resident model bytes before and after execution, checks all processed cache
prefixes and the untouched next slot, checks workspace/output canaries, and
tests twelve rejected descriptors. The board wrapper verifies transferred
fixture/model hashes and records the boot ID. It builds with C11 warnings as
errors on both host and Kria, and all five tokens pass on physical hardware.

After a passing routed build and matching build receipt:

```bash
.venv/bin/python -m tools.package_control
.venv/bin/python -m tools.kria_control push
.venv/bin/python -m tools.kria_control deploy
.venv/bin/python -m tools.kria_control push-layer
.venv/bin/python -m tools.kria_control layer-test
```

Use the existing model load/verify commands if DDR was lost during reboot.
Re-run the component/DDR/resident regressions and final model readback after
deployment. The target remains the full 30-layer chatbot; passing a layer is
the next hardware milestone, not full inference.

## Timing status

The laptop reboot interrupted the full build during placement. The original
worker/session no longer existed; the saved source hashes matched and the
optimized checkpoint reopened successfully. `scripts/resume_control.tcl`
resumes from placement without repeating synthesis. Track the active run in
`build/layer-vivado-resume.log`. The script refuses a still-existing recorded
worker PID and changed sources, and retains the normal setup/hold and artifact
receipt checks before publishing a deployable build.

The resumed full build completed and passed routed 100 MHz timing: WNS
+0.175 ns and WHS +0.011 ns. Its normal receipt and packaging checks passed,
and the installed firmware manifest matches. The earlier standalone estimate
of -0.337 ns in the vector core is superseded by this routed result.
