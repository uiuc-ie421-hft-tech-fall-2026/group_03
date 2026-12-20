# Attention DMA

`rtl/attention_dma.sv` transfers one query head and contiguous cached K/V heads
from reserved DDR through the complete attention engine, then writes one BF16
output head. MMIO/IRQ and HP3 integration pass simulation, full routed timing
and physical Kria validation. The deployed capability mask is `0x3ff`.

A command latches four 40-bit addresses (Q/K/V/Y), 1–4096 tokens and a position
below that count. Q/Y span 256 bytes; K/V each span `tokens * 256` bytes. All
addresses must be 16-byte aligned and all spans must fit reserved DDR. End
calculations use 41 bits to detect overflow. Exact reservation-limit endings
are valid. Y must be disjoint from K/V to preserve the cache. It may equal Q
exactly or be disjoint from it; partial Q overlap is rejected. Read-only input
spans may overlap. Invalid commands issue no AXI transactions.

The single reader transfers Q, then K, then V. V waits for its first probability
so blocked V responses cannot prevent required K reads. The writer may queue
its address early; data appears only after all inputs have been consumed.
Completion waits for the core, input transfers and final write response.

Error bits: descriptor at 0, core errors at 1–3, AXI read at 4, AXI write at 5.
Faulted reads are recorded while declared traffic and arithmetic drain; flagged
results are not valid inference. Read beats equal `16 + 32*tokens`; write beats
equal 16. Cycle and accumulated read-wait counters reset per command. Done stays
set until ACK or another command. A preparation state clears prior core status,
so commands can run safely without an intervening ACK.

```bash
.venv/bin/python -m tools.sim_attention_dma
```

XSim passes 245 completed commands: 213 attention payloads, three response/RLAST
fault tests, recovery without ACK, 22 invalid descriptors, four exact-upper-bound
transfers and two reset-recovery commands. Checks include every DDR output beat,
canaries, exact transfer counts, drained AXI queues, descriptor latching,
in-place Q, full 4096-token rows and 4-KiB burst boundaries. Reset tests reset
both master and AXI peer; master-only reset with outstanding live transactions
is not verified.

The queued memory model now supports a configurable storage window and RLAST
fault injection. Its default still passes the 67-command vector/RoPE DMA
regression. Attention uses an 8-MiB window to avoid accidental fixture aliasing.

Standalone synthesis estimates WNS +1.137 ns at 100 MHz, using 10,333 LUTs,
6,661 FFs, 6.5 BRAM tiles and 27 DSPs. The full deployed design passes routed
100 MHz timing (WNS +0.308 ns, WHS +0.011 ns). Standalone results:
[attention DMA](results/attention-dma-2026-09-11.json).

## Control and board validation

Capability bit 9 advertises attention (`0x3ff` for the integrated source).
IRQ enable/status bit 5 is attention done. All offsets are from the control base.

| Offset | Register | Meaning |
| --- | --- | --- |
| `0x400` | Start | Write bit 0; busy start returns SLVERR |
| `0x404` | Status | Busy bit 0, done bit 1, six DMA error bits at 2–7 |
| `0x408/0x40c` | Q address | Low 32 / high 8 bits |
| `0x410/0x414` | K address | Low 32 / high 8 bits |
| `0x418/0x41c` | V address | Low 32 / high 8 bits |
| `0x420/0x424` | Y address | Low 32 / high 8 bits |
| `0x428` | Tokens | Low 13 bits; valid 1–4096 |
| `0x42c` | Position | Low 13 bits; must be below tokens |
| `0x430` | Cycles | Elapsed command cycles |
| `0x434/0x438` | Read/write beats | Completed 128-bit transfers |
| `0x43c` | Read wait | Accumulated reader stalls |
| `0x440` | ACK | Write bit 0 to clear completion |

Registers honor AXI-Lite byte strobes; descriptor writes while busy affect the
next command. Integrated simulation passes the existing engines and 67
checkpoint dot packets, plus attention masking, averaging, descriptor
latching, restart without ACK, byte strobes, IRQ/counters and invalid position.
The PS clients check attention busy before modifying shared DDR.

Prepare and run the physical fixtures after a successful routed build, package,
and deployment:

```bash
.venv/bin/python -m tools.sim_attention_head --generate-only
.venv/bin/python -m tools.attention_fixtures
make -C ps all
.venv/bin/python -m tools.kria_control push
.venv/bin/python -m tools.kria_control deploy
.venv/bin/python -m tools.kria_control push-attention
.venv/bin/python -m tools.kria_control attention-test
```

The packer checks the simulation fixture hashes and emits 207 board fixtures,
including 100 full-row and 100 prefix checkpoint heads. Six malformed stream-marker cases stay in RTL
simulation because DMA creates its own stream markers. `attention_bench` checks
all 128 output elements, 14 invalid descriptors, page-crossing transfers,
in-place Q, canaries, completion IRQ and exact traffic counters. It transports
and compares fixtures; it performs no transformer arithmetic on PS.
`board_attention.py` checks transferred hashes and records the board boot ID.
Physical execution passes all 207 payloads and 14 invalid descriptors. The
200 checkpoint cases match all 25,600 BF16 output elements. Prefix cases use
only positions 0 through the current token, matching the full causal reference;
this verifies the numerical prerequisite for append-only cache sequencing.
At 100 MHz, the unmasked 4096-token head takes 1,913,267 cycles (19.13267 ms);
the position-zero 4096-token case takes 1,778,135 cycles (17.78135 ms). These are single-head
measurements, not end-to-end token rates. Preserve the separate five-output long-context
weighted-V discrepancy documented in `weighted-v.md`; these fixtures do not
establish universal CPU equivalence. KV-cache management and multi-head/layer
sequencing are the next implementation work. Evidence:
[physical deployment](results/attention-deployment-2026-09-11.json),
[prefix head simulation](results/attention-prefix-head-2026-09-11.json),
[prefix DMA simulation](results/attention-prefix-dma-2026-09-11.json).
