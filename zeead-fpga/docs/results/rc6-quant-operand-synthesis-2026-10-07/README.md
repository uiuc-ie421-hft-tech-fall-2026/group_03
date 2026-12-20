# Quant-operand core synthesis checkpoint

Candidate RTL `c7f9dc2`, device `xck26-sfvc784-2LV-c`, 250 MHz target.
The `system_control_0` core synthesis completed successfully at 16:12:10 PDT
on 2026-10-07. Vivado reported 0 errors, 0 critical warnings, and 68 warnings.

Core synthesis utilization: **91,631 LUT, 74,267 FF, 136 BRAM tiles, and 612
DSP**. Against the previous full-build core checkpoint (91,531 LUT / 73,656 FF
/ 136 BRAM / 612 DSP), this is +100 LUT and +611 FF with BRAM and DSP
unchanged. `generation/tokens_reg` maps to two RAMB36 blocks; the run completed
without an infeasible block-RAM warning.

This is a core synthesis checkpoint only. Top-level synthesis and implementation
were still running when it was captured; it makes no timing-closure, board, or
throughput claim. The frozen build-input hash manifest is included.

Artifacts:

- `core-utilization.rpt` — Vivado utilization report for `system_control_0`.
- `core-synthesis.log` — complete core synthesis run log.
- `build-inputs.json` — source and build input SHA-256 manifest.
