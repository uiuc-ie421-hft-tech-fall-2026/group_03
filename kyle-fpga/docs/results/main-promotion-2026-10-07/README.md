# Main promotion verification — 2026-10-07

The accepted RC4 hardware is unchanged. Source hashes match its completed
Vivado build receipt. A fresh Python host venv repacked the pinned checkpoint
from the existing hash-verified download cache and downloaded/verified all 15
locked ARM64 wheels. The image hash exactly matches accepted RC4. A second
asset-preparation run reused verified outputs.

107 host tests pass, no skips (full numerical suite used the existing reference
venv and pinned reference cache; the minimal fresh venv separately passed 35
focused setup/package/model checks). The packaged board launcher reinitialized
200 MHz FPGA, reloaded/read back the complete model and reproduced the exact
eight-token Hello output at 6.474 tok/s, 0.608 s TTFT.

Setup documentation covers fresh host/Vivado, official fresh-board OS/firmware,
boot-time DDR reservation, runtime assets, offline install and FPGA activation.
The OS flashing flow has not been physically tested on a reimaged spare board.
No new timing-closure claim: accepted setup slack remains -0.208 ns.

The new offline bundle built and all archive members verified from source
`0987c5a`: `build/releases/bitnet-kv260-main-2026-10-07.tar`, SHA256
`4ee490aec12e6d8f0676157da40d0473cf0b5b092952a81e52d7064edcc6a658`.
It uses the unchanged source-matched RC4 bitstream; no redundant Vivado rebuild
was needed for documentation and host-only preparation tooling.

The new sampled baseline (`profile.json`) has two repeats each at 8 and 32
input tokens: approximately 6.457 and 5.417 decode tok/s, with repeat-exact token
outputs. Sampling is approximate stage occupancy, not hardware DDR counters.
