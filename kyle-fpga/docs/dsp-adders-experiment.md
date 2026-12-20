# DSP adders with LUT sign selection

This variant starts from the registered binary reduction in performance-dsp-pipeline.
That design passes dot and four-port DMA correctness but uses 800 projection
DSPs, too many when combined with the rest of the accelerator.

Only reduction levels above the signed-term input stage force DSP use here.
The input stage explicitly requests LUT implementation. Arithmetic, register
boundaries, valid/ready flow and reset behavior are unchanged. Synthesis must
establish the resource savings; neither fit nor timing is assumed.

Four-port DMA validation and isolated synthesis are running. Full-layer tests,
physical timing, full-chip integration and board performance remain pending.

The four-port shared-quantizer DMA test passes all 190 commands, including
CPU-reference sums, padding, canaries, bounds, faults and reset. All receipt
source hashes verified. Synthesis resources and timing remain pending.

Source-verified synthesis completes: 30,935 LUTs, 19,068 fabric registers,
100 BRAM tiles, 248 DSPs. Compared with forcing DSPs at every stage, this
saves 552 DSPs at a cost of 2,236 LUTs. Full-chip LUT fit remains tight and
unproven; isolated routing and a fresh full-layer check are next.

Full-layer validation passes 20 commands, 126 stages and 434,560 exact BF16
intermediate values. Identical fixtures preserve baseline command/error/stage
and DDR counts; cycle differences are archived. Source hashes verified.

Isolated routing closes 100 MHz with setup +0.891 ns and hold +0.011 ns.
Both synthesis and route input manifests verified. Full-chip synthesis is
the next resource gate; this result does not establish complete accelerator
fit, timing, or physical chatbot performance.

Full accelerator core synthesis uses 115,362 LUTs (98.50%), 64,127 fabric
registers, 134 BRAM tiles and 777 DSPs. These numbers exclude interconnect
and top-level overhead; full-chip fit is not established and LUT capacity
is a serious risk. Source inputs verified; remaining IP synthesis is running.

Full project synthesis completed successfully and build-input verification
passes. Implementation is now the authoritative full-chip resource/timing
gate; the 98.5% core LUT usage alone does not prove fit.

Full implementation is rejected before placement by DRC UTLZ-1: 119,824
logic LUTs required versus 117,120 available (2,704 excess). The driver
terminated with exit 1; sources match the build manifest. No fit bypass,
accepted firmware or deployment. Further LUT savings are required while
preserving the four-port pipeline; isolated timing remains useful evidence.
