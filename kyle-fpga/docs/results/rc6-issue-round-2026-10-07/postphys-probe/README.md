# Issue-round integrated post-physopt probe

This probe reads the integrated `system_wrapper_physopt.dcp` checkpoint at
250 MHz (`Physopt postPlace`). The worst setup slack is -0.871 ns; this is
post-physopt evidence, **not final routed timing**. The path runs from MVM
`result_fifo_count_reg[1]` through the scaler/multiplier, radix-3 dot and
decoder ready chain to the memory-slice AXI R-pipeline payload enable. It has
13 LUT levels and 4.613 ns data delay, of which 3.663 ns (79.4%) is estimated
routing. The current worst-family list also includes workspace-to-attention
validation at -0.870 ns.

The prior targeted AXI issue/address and head-rounding families do not appear
in this probe's top-30 worst source families. Root validated an isolated
captured-attention validation fix (`aeb4fb5`), which is not integrated. A
separate isolated two-entry, 33-bit core-result FIFO is being implemented to
break the matvec output ready chain. No full-build or RTL inputs were changed
for this receipt.

At capture, integrated `impl_1` remained live in Phase 5.1 global rerouting
(PID 601531). No board run or performance gain is claimed.

SHA-256:

- Timing report: `92c4c7ae0e2f7d9067aae80e4bf1ef221e9c76ec9206e584ce7a76a2cc33d9cc`
- Worst-family list: `e621f78c5010b8ccbaf443926c4d691c06fe0c0f1a9aa056ac6a67108f2c3ffa`
- Probe Tcl: `ab29d66d81c7a244c7ed74e0c24940a6cce4e3bc4ffc416d815b06fb25b9e75b`
