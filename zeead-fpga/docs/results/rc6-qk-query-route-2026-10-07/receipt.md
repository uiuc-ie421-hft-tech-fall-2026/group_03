# RC6 query-capture full route receipt

Build `performance-rc6-qk-query`, source revision `a7fcc04`, targeted the KV260
at a 250 MHz control clock (4.000 ns). The frozen source hashes are archived in
[`build-inputs.json`](build-inputs.json); final clock constraints are in
[`clock.json`](clock.json).

Full synthesis, implementation routing, post-route physical optimization and
bitstream generation all completed. The strict outer timing gate then failed:

- Setup WNS −0.988 ns; TNS −3634.946 ns with 16,048 failing endpoints.
- Hold WHS +0.010 ns; pulse-width slack +0.500 ns.
- Required setup allowance is −0.20 ns, so this misses the gate by 0.788 ns.
- Worst setup path is vector BF16 round preparation, from
  `second_prepared[shift][3]` to `second_prepared_reg[shift][8]`: 4.662 ns data
  delay across 14 logic levels (2.291 ns logic, 2.371 ns routing).
- Final utilization: 95,460 LUT (81.51%), 82,562 registers (35.25%), 136 BRAM
  tiles (94.44%) and 624 DSP (50.00%).

`write_bitstream` reported success, but the final gate reported
`Timing failed: WNS=-0.988 WHS=0.010`. The negative-setup result remains a gate
failure; the generated bitstream is not cleared for export or deployment. No
board test or throughput result was produced.

The final post-route reports are [`timing.rpt`](timing.rpt),
[`utilization.rpt`](utilization.rpt),
[`timing-postroute-physopt.rpt`](timing-postroute-physopt.rpt), and
[`route-status.rpt`](route-status.rpt). The worst-path excerpt is
[`critical-path.txt`](critical-path.txt); the terminal tool messages are in
[`build-gate-excerpt.log`](build-gate-excerpt.log).
