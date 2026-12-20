# Public resident LM-head control

The LM-head DMA is exposed at `0x700`, capability bit 12, and IRQ source/enable
bit 8. The parallel implementation additionally advertises bit 14 (`0x7fff`
with all current features). It shares HP0 with the DDR diagnostic engine and
HP1 with the matrix engine. Top-level ports and the block-design wrapper remain
unchanged. The deployed firmware advertises `0x7fff` and passes routed timing
and physical head/autonomous/chat regressions. The earlier single-head
`0x3fff` firmware remains supported by the PS benchmark/verifier.

Both ports stay with the head parent until all enabled children drain, including
on faults. Full-vocabulary commands read 41,042,560 beats with parallel capability,
versus 41,042,240 on the single-head firmware; captured writes remain 16,032 beats.
The second cached hidden copy accounts for the additional reads. Counter-aware
PS benchmarks accept both versions. [Partition contract](parallel-lm-head.md).

| Offset | Register |
| --- | --- |
| `0x700` | CMD: low-byte bit 0 starts; bit 1 enables logit capture |
| `0x704` | Busy bit 0, done bit 1, DMA errors bits 5:2 |
| `0x708`, `0x70c` | Hidden scratch address, low 32 / high 8 bits |
| `0x710`, `0x714` | Optional logit scratch address, low 32 / high 8 bits |
| `0x718` | First vocabulary row; reset value zero |
| `0x71c` | Row count; reset value 128,256 |
| `0x720` | Execution cycles |
| `0x724` | Selected absolute vocabulary token; `0xffffffff` on failure |
| `0x728` | Selected BF16 logit in low sixteen bits |
| `0x72c`, `0x730` | Accepted read/write beats |
| `0x734` | Final completed row count |
| `0x738` | Engine error detail in low three bits |
| `0x73c` | ACK: low-byte bit 0; ignored while busy |

IRQ enable/source registers `0x14`/`0x18` expose ten bits (including generation IRQ bit 9). Byte-zero writes
update enable bits 7:0; byte-one writes update bits 9:8 while preserving the other
byte. Unused bits are ignored. Completion IRQ persists until ACK. Accepting a
new layer, decoder or head command clears stale sibling completion flags.

A head command is admitted only when every DMA and parent engine is idle. It
owns the shared port until its reader, arithmetic and optional writer finish,
including write responses. Competing engine starts return SLVERR without firing
their command inputs. Competing raw-engine ACKs also return SLVERR; layer,
decoder and head ACKs cannot release another parent's ownership. Queued register
writes remain legal while busy, but accepted DMA descriptors are latched.

The shared AXI mux gates handshake inputs to the selected owner and switches
back only after the head reports complete. Malformed descriptors accepted while
idle report done/error without issuing AXI traffic. See
[DMA bounds and fault behavior](lm-head-dma.md).

Public simulation exercises byte strobes, IRQ bit 8, invalid descriptors, exact
three-row logits/argmax, queued-register mutation, blocked starts/ACKs, response
faults, recovery, opposite-direction DDR ownership and active fabric reset. The
existing control and layer regressions additionally reject head starts during
decoder/layer/individual-engine activity. Full-vocabulary and decoder-fed physical verification now pass;
[autonomous generation](generation-controller-plan.md) remains the next gate.

The integrated public-layer regression passed 20 commands, 126 retained stages
and 434,560 exact BF16 comparisons, including head admission conflicts with
active layer and individual DMA engines. The source-bound result is archived in
[the regression receipt](results/lm-head-layer-control-2026-09-12.json).
Shared PS clients also check head busy on opening UIO when capability bit 12 is
present, preventing memory access after a previous client exits with work active.
All PS targets compile with warnings treated as errors. [Physical head validation and integrated timing](lm-head-deployment.md) now pass.
