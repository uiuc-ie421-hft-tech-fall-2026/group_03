# Grouped-attention DMA full implementation

Candidate RTL: `e79d3ec`; source inputs were frozen by `build-inputs.json` at full-build launch (worktree HEAD `ef81585`). Vivado 2025.2 implemented the KV260 `xck26-sfvc784-2LV-c` design with the control clock constrained to 250 MHz / 4.000 ns. The full build ran from 17:48:36 to 18:37:07 PDT on 2026-10-07. It completed placement, route, post-route physical optimization, timing reports, and bitstream generation.

The strict final gate **failed setup**: WNS `−0.340 ns` against the `−0.200 ns` allowance; TNS `−527.815 ns` over 4,791 failing endpoints. Hold was exactly `0.000 ns` with no failing endpoints, and pulse-width slack was `+0.500 ns` with no failures. The outer script exited with `Timing failed: WNS=-0.340 WHS=0.000`. The bitstream was generated locally but was not exported or deployed. No RC6 board result exists.

The final report's worst setup path is `u_core/grouped_attention.attention/core/qk/head[0].qk/lane_reg[5][1]/C` to `u_core/grouped_attention.attention/core/qk/head[0].qk/sum_ordered_reg[distance][1]/D`. Data delay is 4.386 ns: 1.818 ns logic (41.451%) and 2.568 ns routing (58.549%), across 11 logic levels. The preceding routed timing report had a different worst path, from MVM controller `busy_reg` to grouped-attention QK `total_reg`, and WNS `−0.520 ns`; the post-route-physopt and outer final reports should be used for the terminal result. Routing logged level-5 congestion and congested CLBs.

Final post-route utilization was 96,369 LUT, 83,839 FF, 136 BRAM tiles, and 612 DSP. Clock JSON records the generated 4.000 ns control clock. Frozen input hashes are in `build-inputs.json`.

The final outer `timing.rpt`, `utilization.rpt`, `clock.json`, build-input manifest, complete outer logs, and standard routed/post-route-physopt reports are preserved here. `system_wrapper_timing_summary_postroute_physopted.rpt` is the detailed final critical-path report; `timing.rpt` is the exact report consumed by the strict outer gate. The report snapshots are evidence from this implementation only, not board throughput measurements.

The grouped-DMA component checks and core synthesis receipts are linked from [the RC6 status page](../../performance-rc6.md). The full terminal result does not meet the 14.25 GB/s useful-weight goal.
