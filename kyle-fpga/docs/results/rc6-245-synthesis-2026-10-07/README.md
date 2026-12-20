# RC6 245 MHz core synthesis

Source `ff74ab2`, branch `performance-rc6-245`. Core synthesis completed
2026-10-07 19:44:25 PDT. Final log: zero errors and critical warnings.

Resources: 93,078 LUT, 74,931 FF, 136 BRAM tiles, 612 DSP. Relative to the
250 MHz order-final core: -1 LUT, +2 FF, unchanged BRAM/DSP. The 4K×17 token
memory remains two RAMB36s. The archived generated MMCM uses input 100 MHz,
multiplier 12.250, input divider 1, output divider 5.000: exactly 245 MHz.

Full implementation is still running. These are synthesis/clock-generation
results, not routed timing or board validation. The 14.25 GB/s useful-decode
target remains unachieved. Frozen build inputs and file hashes are archived.
