# RC6 merged-head 250 MHz core synthesis receipt

Vivado core-only synthesis reported 96,798 LUTs, 72,784 FFs, 136 BRAM tiles,
and 646 DSPs. Relative to the scale-only 250 MHz core receipt (95,593 LUTs,
83,928 FFs, 136 BRAM, 962 DSP), this is +1,205 LUTs, -11,144 FFs, unchanged
BRAM, and -316 DSPs.

The utilization figures cover `system_control_0` only. Full synthesis,
including all IP and the top-level wrapper, subsequently passed at 07:36:29 PDT
on 2026-10-07 (process exit 0); see [completion log](full-synthesis-tail.log).
The source-input check passed before implementation was launched from this
completed synthesis. Placement, routing, timing and board performance remain
unverified. The captured input manifest is included here.

SHA-256:

- Core utilization report: `b25e4def99a5bccae3413326f2b4389516e9c7deaaf8b34f35abe25ca2fad011`
- Build input manifest: `38bd6b2779a100c5ac62aba8302a20b17297f5977cad5360d27cc3a7865ba7b7`
