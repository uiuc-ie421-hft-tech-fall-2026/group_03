# Repaired round-append core synthesis

RTL `eb1112c`, target 250 MHz. Core synthesis passed with 0 errors and
0 critical warnings. Full top-level synthesis and implementation remain pending.

Resources: **91,531 LUT, 73,656 FF, 136 BRAM, 612 DSP**. Relative to the
weight-buffer predecessor: +71 LUT, +279 FF, unchanged BRAM/DSP.
`generation/tokens_reg` maps 4K×17 to two RAMB36 blocks; no infeasible block-RAM
warning is present. This resolves the earlier +3,427 LUT/−2 BRAM regression.
Build input hashes were verified against the frozen source tree.

No timing closure, board correctness or throughput claim is made here.
