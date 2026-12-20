# RC6 250 MHz core synthesis receipt

Vivado 2025.2 synthesized the `system_control_0` core for
`xck26-sfvc784-2LV-c` with the 250 MHz candidate, including the exact
single-DSP QK scale change (`dc98f86`). The report records 95,593 LUTs,
83,928 flip-flops, 136 BRAM tiles, and 962 DSPs. Against the 200 MHz
bank-valid core report (95,817 LUTs, 84,047 flip-flops, 136 BRAM tiles,
964 DSPs), this core report is lower by 224 LUTs, 119 flip-flops, and two
DSPs; BRAM is unchanged.

The utilization report is **core-only**. Core synthesis completed with zero
errors and zero critical warnings. Full synthesis, including remaining IP and
the top-level wrapper, subsequently passed at 06:54:36 PDT on 2026-10-07
(process exit 0). The [completion log](full-synthesis-tail.log) records that
result. The source-input check `python3 -m tools.control_build inputs` passed
after completion. Implementation has not started; routed fit, timing and board
performance remain unverified.

The report SHA-256 is
`02efee71072e981b7793cc5fdc6dd068cbdbf3ee8c10a723deb570a0b7d9f048`; the
captured source manifest `synthesis-inputs.json` SHA-256 is
`0adea69e9e2235d084bc77386f0ba116cfbdb18b6b655d5ee8e3ed2a4f3d3404`.
