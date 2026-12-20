# RC7 four-port head 300 MHz OOC probe

The `lm_head_parallel_dma` four-port OOC trial at 300 MHz completed placement
and routing, but fails timing. Its original report pass failed after routing
because the generated XDC used unsupported `remove_from_collection`; 740 input
ports consequently had no input delay. The routed checkpoint was preserved.
A report-only recovery opened that checkpoint, added provisional 0 ns min/max
input delays, and regenerated reports. It did not rerun placement or routing.

The recovered report has 0 inputs without delay, 0 outputs without delay, and
0 unconstrained internal endpoints. Register-to-register setup slack is
−0.307 ns and hold slack is +0.034 ns. The separate shifted-bin-to-memory
setup paths are −0.277 ns (even RAM) and −0.307 ns (odd RAM). The overall
post-constraint summary, which also includes boundary paths, reports WNS
−0.307 ns and WHS −0.130 ns; therefore the internal hold result does not imply
positive hold for all paths. All 43,256 routable nets are routed. Routed OOC
resources are 24,376 LUT, 18,090 registers, 8 BRAM36, and 60 DSP.

This gate fails its 300 MHz timing objective. The input-delay correction was
applied only after route and is a provisional report assumption, not a physical
implementation result or timing-closure claim. The checkpoint is not archived;
its SHA256 is recorded in `evidence-summary.json`. The original and recovered
logs, scripts, XDC, and reports are retained here.

`evidence-summary.json` records the preserved checkpoint hash, the source RTL
hashes at the archived worktree commit, and the original/recovery script and
XDC hashes. The checkpoint itself is intentionally omitted because it is a
large generated file. `SHA256SUMS` covers every retained receipt file.
