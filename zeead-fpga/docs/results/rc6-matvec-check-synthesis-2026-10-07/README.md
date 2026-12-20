# Matvec-check core synthesis

Candidate RTL: `7f0ce46` (worktree documentation HEAD at capture: `50e1b38`). The top-level full build is still running; these are core `system_control_0_synth_1` synthesis results only, not placement, route, timing closure, bitstream acceptance, or board performance.

Vivado synthesis completed successfully with 0 errors and 0 critical warnings. Core utilization is 92,675 CLB LUTs (85,454 logic, 7,221 memory), 74,511 CLB registers, 136 BRAM tiles (111 RAMB36 plus 50 RAMB18 primitives), and 612 DSPs. The previous quant-operand core synthesis reported 91,631 LUT / 74,267 FF / 136 BRAM / 612 DSP, so this candidate adds 1,044 LUT and 244 FF while BRAM and DSP counts are unchanged.

The generation `tokens_reg` array remains a 4K × 17 true dual-port RAM inferred into exactly two RAMB36 blocks. No infeasible block-RAM attribute warning appeared. The synthesis log reports 68 warnings overall, including ordinary BRAM output-register timing advisory messages; this is not a timing report.

The build input hashes are archived in `build-inputs.json`. Core synthesis resource report: `system_control_0_utilization_synth.rpt`; full core log: `system_control_0_synth.log`. The build has not yet produced a routed result. Do not infer full-design timing or token throughput from this synthesis milestone.
