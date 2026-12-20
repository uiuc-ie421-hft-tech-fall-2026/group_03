# BF16 multiply 250 MHz core synthesis receipt

The `system_control_0` core synthesis reports 95,982 LUTs, 72,425 FFs, 136
BRAM tiles, and 624 DSPs. Compared with the merged-head core receipt
(96,798 LUTs, 72,784 FFs, 136 BRAM, 646 DSP), this is -816 LUTs, -359 FFs,
unchanged BRAM, and -22 DSPs.

The utilization figures cover the core only. Full synthesis, including the
remaining IP and top-level wrapper, subsequently passed at 08:17:53 PDT on
2026-10-07 (process exit 0); see [completion log](full-synthesis-tail.log).
`python3 -m tools.control_build inputs` passed before implementation launched.
Placement, routing, timing and board performance remain unverified. The
captured input manifest is included here.

SHA-256:

- Core utilization report: `649016f4989b9e54bd12caea9bc151cd1a4072c57bde02825ef8e45c7854ca7d`
- Build input manifest: `968dff9b03fc5d278cbed6a0fcc66c18021289326cbd35035957e0f110c3bbd1`
