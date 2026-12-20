# Matvec-check full implementation

Candidate: `performance-rc6-matvec-check`, RTL commit `7f0ce46`; frozen build inputs are recorded in `build-inputs.json`. The build ran at 250 MHz on the generated control clock (4.000 ns period), from the 100 MHz PL input clock.

The full implementation reached route and generated `system_wrapper.bit` successfully. The strict final timing gate failed: post-route-physopt WNS **−0.425 ns** against the −0.20 ns allowance, with TNS **−697.731 ns** and 5,693 setup-failing endpoints. Hold slack was **+0.009 ns** with zero failing endpoints; pulse-width slack was **+0.500 ns** with zero failing endpoints; there were **0 unconstrained paths**. Bitstream generation succeeded locally; it was not exported or deployed. This is not a timing-accepted build and does not establish board performance.

Final utilization is 96,128 LUT / 83,457 FF / 136 BRAM / 612 DSP. The core synthesis milestone is archived separately at [core synthesis](../rc6-matvec-check-synthesis-2026-10-07/README.md): 92,675 LUT / 74,511 FF / 136 BRAM / 612 DSP, with the generation token array in two RAMB36 blocks.

The final worst setup path is in the shared softmax fused multiplier: `operand_b_reg[28]` → `product_reg[significand][41]`, with 4.273 ns data delay (3.493 ns logic, 0.780 ns route), 11 logic levels. This full-width 250 MHz path remains after the round-pack, head-partition and matvec descriptor repairs. The post-route path report is in `timing-summary-postroute-physopted.rpt`; the standard routed report is in `timing-summary-routed.rpt`. The placed and routed DCPs remain in the ignored build tree for the bounded critical-path probe: `build/control/project/bitnet_control.runs/impl_1/system_wrapper_physopt.dcp` and `system_wrapper_routed.dcp`.

The strict acceptance gate at the end of `build-control.log` rejected timing with `WNS=-0.425` and `WHS=0.009`. Do not describe successful bit generation as timing closure. Root's final-path-family review is pending; the follow-on architecture is being chosen from routed evidence.
