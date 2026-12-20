# Combined AXI issue and grouped rounding candidate

RTL commit: `40ac1e9` on `performance-rc6-issue-round`; subsequent changes are documentation only.
Combines registered AXI burst preparation with exact grouped LM-head rounding,
on the BF16 multiply candidate. Both repairs preserve arithmetic and protocol
behavior; the AXI interface adds one startup preparation clock for production
64-beat transfers.

The combined `tools.sim_lm_head_dma` run passed 37 commands, covering exact
logits/argmax, canaries, AXI faults and reset. This exercises both changed
modules together; see `combined-head-dma.json`. Standalone test and unplaced
OOC comparisons remain in the sibling AXI-issue and round-groups receipts.

Core synthesis at 250 MHz passed: **91,820 LUT, 72,968 FF, 136 BRAM,
624 DSP**. Compared with the BF16-only core, this saves 4,162 LUTs and adds
543 FF; BRAM/DSP counts are unchanged. See `core-utilization-synth.rpt` and
the frozen `build-inputs.json`. Full surrounding IP/top synthesis passed at 09:04:15 PDT on 2026-10-07
(exit 0); see `full-synthesis-tail.log`. Implementation has started.
These are core-only resources, not final placement. Routed timing, FPGA
correctness and measured bandwidth remain unverified. RC5 stays installed.
