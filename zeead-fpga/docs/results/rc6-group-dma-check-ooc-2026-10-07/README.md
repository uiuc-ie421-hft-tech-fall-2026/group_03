# Grouped-attention DMA OOC synthesis and timing

Candidate: `performance-rc6-group-dma-check`, RTL commit `e79d3ec`, HEADS=2, xck26-sfvc784-2LV, 250 MHz (4 ns). The receipt contains the exact RTL and probe-script SHA-256 inputs, synthesis/timing logs, and all candidate-only reports.

Synthesis completed with zero errors, zero critical warnings, and three warnings. Utilization was 19,960 LUT / 17,337 FF / 22 BRAM / 6 DSP. Unplaced setup WNS was **+0.323 ns**. This is not a full-design or routed result: hold WNS was **−0.183 ns**, THS **−208.335 ns** over 1,513 failing endpoints; pulse-width WNS was +1.238 ns. Do not treat the setup slack as signoff.

Captured descriptor path measurements were: address→ends 1.005 ns; address→predicate 1.475 ns; ends→predicate 1.765 ns; predicate→decision 1.901 ns. Live-address→decision and direct-address→decision both reported `NO_PATH` with 160 source cells and 11 target cells, confirming the intended register cut for those measured collections. The whole-DMA unplaced worst path is softmax reciprocal register to split-multiply high-product register: +0.323 ns slack, 3.674 ns data delay (2.643 ns logic, 1.031 ns route), ten logic levels.

The combined bounded verification is archived at [combined receipt](../rc6-group-dma-combined-2026-10-07/README.md). The full-control build is now running from frozen inputs; this OOC report is not routed timing, full-design closure, board correctness, or throughput evidence.
