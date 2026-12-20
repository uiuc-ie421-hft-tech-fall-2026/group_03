# DSP products and two reduction levels

This variant extends performance-dsp-hybrid by requesting DSP mapping for the
second reduction level as well as products and the first level. Register
boundaries, arithmetic and elastic handshakes are unchanged. It seeks more
LUT savings while keeping combined DSP demand within device capacity.

All 190 four-port shared-quantizer DMA commands pass. Source hashes verified
before archiving the receipt. Isolated synthesis is running; resource fit,
full-layer validation, timing and board performance remain unproven.

Source-verified isolated synthesis: 25,827 LUTs, 16,704 fabric registers,
100 BRAM tiles, 656 DSPs. Compared with selective adders, saves 5,108 LUTs
and adds 408 DSPs. Substitution into the earlier full design suggests LUT
and DSP fit, but only a fresh full-chip build can establish it. Isolated
routing and full-layer validation are the next gates.

Full public-layer validation passes: 20 commands, 126 stages, 434,560 exact
BF16 intermediate values. Source hashes verified. All per-command cycles,
DDR read/write counts, errors and stages match the selective-adder baseline
exactly on identical fixtures. Physical routing is still running.

Isolated physical timing passes 100 MHz: setup +0.873 ns and hold +0.011 ns.
Synthesis and route input hashes verified. Full-chip synthesis is next;
isolated fit/timing and layer simulation do not prove board performance.

The complete control core synthesizes at 109,965 LUTs, 61,719 fabric
registers, 134 BRAM tiles and 1,197 DSPs. Build-input hashes verified. This
is 5,397 fewer core LUTs than selective adders, at a cost of 420 DSPs.
Interconnect overhead and physical placement/routing remain to be checked;
full project synthesis is still running.

Full project synthesis completes successfully with unchanged source inputs.
Full-chip implementation is now the fit and timing gate; no physical
accelerator performance result is claimed yet.

Full-chip implementation failed detailed placement (Place 30-487):
120,505 combined LUTs against 117,120 available; 1,852 control sets.
Unplaced instances require 10,173 CLBs with 9,888 available to them.
Source hashes still match. No route, accepted firmware or deployment exists.
The next candidate must reduce physical resource/packing pressure; the
isolated synthesis savings did not establish full-device fit.
