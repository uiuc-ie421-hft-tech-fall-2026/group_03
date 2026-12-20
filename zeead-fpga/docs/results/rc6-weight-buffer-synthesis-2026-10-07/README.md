# RC6 combined candidate synthesis receipt

RTL: `74ce7a3`, branch `performance-rc6-weight-buffer`, target 250 MHz.
Core synthesis and generated IP synthesis passed. Top-level synthesis finished
2026-10-07 at 14:15:37 PDT; implementation passed post-opt DRC and entered
placement. Build inputs were rechecked against the frozen source tree.

Core resources: **91,460 LUT, 73,377 FF, 136 BRAM, 612 DSP**.
Relative to the preceding address/BF16 candidate: +261 LUT, +310 FF,
unchanged BRAM and DSP. The wrapper-only synthesis report contains black boxes
and is not a full-design resource count. Final placed utilization may differ.

This is synthesis evidence only: final timing, board correctness and throughput
remain unverified. RC5 remains the installed accepted product.
