# RC6 245 MHz full implementation

Candidate RTL is `ff74ab2` on `performance-rc6-245`; the branch changes only
the clock setting and generated PL/PS/Tcl constants from the order-final
candidate. The frozen manifest contains 76 input hashes, all of which matched
at archive time. Vivado 2025.2 completed route, post-route physical
optimization, timing reports, and local bitstream generation for KV260
`xck26-sfvc784-2LV-c`. Bitgen completed at 20:25:23 PDT on 2026-10-07; the
outer strict timing gate terminated at 20:26:30 PDT.

The strict gate **failed setup**: final WNS was **−0.125 ns**, TNS
**−44.426 ns** across **941** failing endpoints. Hold slack was **+0.006 ns**
with no failing endpoints; pulse-width slack was **+0.541 ns** with no
failures. The report found zero unconstrained internal endpoints. The
post-route-physopt implementation report agrees on WNS/hold/pulse and gives
TNS −44.422 ns across 941 failing endpoints; both snapshots are retained.
The outer script's terminal result was `Timing failed: WNS=-0.125 WHS=0.006`.

The worst setup path runs from
`system_i/control/inst/u_core/vec/core/out_inverse_reg[16]/C` to
`system_i/control/inst/u_core/s_axi_rdata_reg[16]/D`. Its 3.834 ns data delay
has 0.824 ns logic (21.494%) and 3.010 ns route (78.506%) across seven logic
levels. The routed design has 196,977 routable nets, all fully routed, with
zero routing errors; routed DRC reports zero errors.

Final outer utilization is **96,496 LUT / 83,925 FF / 136 BRAM tiles / 612
DSP**. The generated clock period is 4.082 ns (245 MHz nominal). The selected
export allowance is −0.200 ns, which is inside the mathematical 5%-of-period
limit of −0.2040816 ns. Thus this result is within that allowance and has
nonnegative hold/pulse slack, but it still **failed the strict gate** and is
not timing-closed. Export/package and board validation are separate steps;
this receipt does not claim they completed. There is no RC6 board-throughput
result, and the 14.25 GB/s useful-weight target remains unverified. RC5 remains
the accepted board.

The outer timing/utilization/clock reports, frozen input manifest, full-build
logs, implementation run log, and standard routed/post-route-physopt timing,
placed utilization, routed clock utilization, route status, DRC, and
methodology reports are retained here. `timing.rpt` is the outer report used
by the strict gate. `SHA256SUMS` covers the archived evidence files.
