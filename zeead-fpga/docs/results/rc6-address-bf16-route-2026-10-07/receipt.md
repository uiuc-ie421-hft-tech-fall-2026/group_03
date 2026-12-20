# RC6 address-BF16 full route receipt

Build `performance-rc6-address-bf16`, RTL revision `4573e56`, targeted the
KV260 at a 250 MHz control clock (4.000 ns). Frozen input hashes are archived
in [`build-inputs.json`](build-inputs.json), and final clock constraints are
in [`clock.json`](clock.json).

Full synthesis, route, post-route physical optimization and bitstream
generation completed. The strict outer timing gate **failed**:

- Setup WNS −0.695 ns; TNS −2549.285 ns with 12,378 failing endpoints.
- Hold WHS +0.008 ns; pulse-width slack +0.500 ns.
- Required setup allowance is −0.20 ns, so the build misses by 0.495 ns.
- Worst setup path is from
  `layer/sequence_control/FSM_sequential_state_reg[2]` to
  `layer/layer/FSM_sequential_state_reg[0]/CE`: 4.539 ns data delay across 9
  logic levels (1.528 ns logic, 3.011 ns routing).
- Final utilization: 95,032 LUT (81.14%), 82,092 registers (35.05%), 136 BRAM
  tiles (94.44%) and 612 DSP (49.04%).

`write_bitstream` reported success, but the outer gate reported
`Timing failed: WNS=-0.695 WHS=0.008`. The negative-setup result remains a gate
failure; the generated bitstream is not cleared for export or deployment. No
board test or throughput result was produced.

Final reports are [`timing.rpt`](timing.rpt),
[`utilization.rpt`](utilization.rpt),
[`timing-postroute-physopt.rpt`](timing-postroute-physopt.rpt), and
[`route-status.rpt`](route-status.rpt). The worst-path excerpt is
[`critical-path.txt`](critical-path.txt); terminal tool messages are in
[`build-gate-excerpt.log`](build-gate-excerpt.log).
