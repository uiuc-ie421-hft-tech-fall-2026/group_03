# RC6 captured-head validation OOC receipt

- Candidate RTL: `a8a47f1` (`lm_head_dma` captured first-row/rows/addresses before descriptor checks). Probe script: `6ed7a5c`. The exact SHA-256 source manifest is archived beside this receipt; the probe implementation is `tools/probe_lm_head_validate.tcl`.
- Device/tool: KV260 `xck26-sfvc784-2LV-c`, Vivado 2025.2. This is an out-of-context synthesis/timing probe of `lm_head_dma`, constrained at 250 MHz (4.000 ns); it is not a full-design placement or route result.
- OOC resource report: 6,588 LUT / 4,358 FF / 2 BRAM tiles / 15 DSP.
- OOC setup WNS is **+0.927 ns**, TNS 0. The timing summary also reports hold WHS **−0.124 ns**, THS **−34.349 ns**, with 284 hold-failing endpoints; thus the OOC design does not pass all timing checks. Pulse-width WNS is +1.238 ns. These synthesized OOC hold values are not a board or full-design result.
- The aggregate critical setup path is the dot-product write-bank register to an operand RAMD32 write input: 2.922 ns path delay, 1.212 ns logic (41.5%), 1.710 ns interconnect (58.5%), 11 logic levels. This path is in the existing dot storage/indexing logic.
- Focused descriptor timing checks are positive: first-row to row-end/weight-address endpoints +2.520 ns; `rows` to logits/weight byte endpoints +2.314 ns; captured descriptor values to FSM state +2.130 ns; byte/end endpoints to state +2.135 ns. The live `cmd_rows`-to-state query returns `NO_PATH` for 32 sources and 4 targets, confirming FSM state no longer consumes live command rows.
- The setup report has 0 failing endpoints; the OOC hold violations and absent placement/routing limit the interpretation. The probe establishes that the new captured descriptor arithmetic/control stages are not the setup bottleneck in this synthesized standalone block. It does not prove full-chip timing or performance, and no baseline comparison or board throughput claim is made.

The raw OOC log, timing/resource reports, path-family reports, collections, and source hashes are retained in this directory.
