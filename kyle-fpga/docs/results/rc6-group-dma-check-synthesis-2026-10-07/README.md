# Grouped-attention DMA core synthesis

Candidate RTL: `e79d3ec`; worktree documentation HEAD at capture: `1aa9bb4`. The top-level 250 MHz full build is still running; this receipt covers only `system_control_0_synth_1` core synthesis. Frozen RTL/configuration input hashes are in `build-inputs.json`.

Vivado core synthesis completed with 0 errors, 0 critical warnings, and 68 warnings. Utilization is 92,843 LUT (85,622 logic, 7,221 memory), 74,811 FF, 136 BRAM tiles (111 RAMB36 plus 50 RAMB18 primitives), and 612 DSP. Relative to the preceding matvec-check core result, this is +168 LUT and +300 FF with unchanged BRAM/DSP.

The 4K×17 `generation.tokens_reg` true dual-port array remains mapped to exactly two RAMB36. No infeasible block-RAM attribute warning appeared. The log contains ordinary BRAM output-register timing advisories; there is no timing-closure or throughput result in this core-only synthesis.

Full core synthesis report: `system_control_0_utilization_synth.rpt`; full core log: `system_control_0_synth.log`. The 250 MHz full implementation remains in progress from frozen inputs.
