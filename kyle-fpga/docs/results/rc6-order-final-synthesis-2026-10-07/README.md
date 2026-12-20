# RC6 order-final core synthesis

Combined RTL `812aa04`, branch `performance-rc6-order-final`, 250 MHz target.
Vivado 2025.2 core synthesis completed on 2026-10-07 at 18:55:10 PDT with
68 warnings, zero critical warnings and zero errors. Full implementation is
still running; this is not routed timing or board evidence.

| Resource | Core total | Change from group-DMA candidate |
|---|---:|---:|
| LUT | 93,079 | +236 |
| FF | 74,929 | +118 |
| BRAM tiles | 136 | 0 |
| DSP | 612 | 0 |

The 4K×17 generation token buffer remains two RAMB36 primitives. The archived
log and utilization report establish inference and resource totals; frozen
build inputs and archive hashes are included. No RC6 bitstream was deployed.
