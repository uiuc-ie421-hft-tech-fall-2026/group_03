# Quant-operand full implementation

Candidate RTL `c7f9dc2`, 250 MHz control clock, target device
`xck26-sfvc784-2LV-c`. Frozen build inputs matched the source manifest
(verifier exit 0). The full implementation reached route, post-route physical
optimization, and bitstream generation. `write_bitstream` completed, producing
`system_wrapper.bit` locally; the outer strict timing gate exited 1 and the
bitstream was not exported or deployed.

Final post-route-physopt timing failed the required **−0.20 ns** setup limit:
WNS **−0.747 ns**, TNS **−3729.628 ns**, with 18,541 setup-failing endpoints.
Hold passed at WHS **+0.005 ns**, THS **0.000 ns** with no failing endpoints;
pulse-width WNS was **+0.500 ns**, with no failures. The timing report found
zero unconstrained internal endpoints. The final worst path is in the vector
core: `first_shifted_reg[retained][1]` to `first_fp32_reg[12]`, 4.467 ns total
data delay (1.062 ns logic, 3.405 ns route), across eight logic levels. This
post-route-physopt path supersedes the earlier router report's
generation-to-head-controller path.

Final utilization is **95,417 LUT, 83,257 FF, 136 BRAM tiles, and 612 DSP**.
The preceding core synthesis checkpoint was 91,631 LUT / 74,267 FF / 136 BRAM /
612 DSP. No board validation or throughput claim exists for this candidate.

Artifacts:

- `timing.rpt` and `timing-summary-postroute-physopt.rpt` — final timing
  summaries; the latter contains the detailed worst paths.
- `utilization.rpt` and `clock.json` — final resource and clock reports.
- `build-inputs.json` — frozen source/build input SHA-256 manifest.
- `full-build.log` and `full-build-console.log` — implementation and strict
  gate output, including successful bitstream generation and the gate failure.
- `critical-path.txt` — concise excerpt of the final worst path.
