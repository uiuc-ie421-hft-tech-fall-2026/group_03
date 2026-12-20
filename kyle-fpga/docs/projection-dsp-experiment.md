# DSP mapping for four-port projections

The shared four-port control core exceeds the LUT capacity despite fitting
BRAM. This candidate requests `use_dsp="yes"` on the ternary dot-product's
reduction trees, including the upper reduction. Arithmetic, elastic pipeline
stages and packet/error behavior are unchanged. The request is a synthesis
hint: resource reports must establish whether it actually saves LUTs and
whether the DSP increase remains within the full accelerator budget.

The shared four-port DMA suite passes all 190 commands against independent
checkpoint-derived results, including response faults, drain and reset.
The source-bound receipt is `results/projection-dsp-2026-09-20/dma-results.json`.
Standalone synthesis is starting; timing and full-accelerator fit remain
unverified. No board deployment or chatbot speedup is claimed.


Standalone synthesis passes with 25,332 LUTs, 13,655 registers, 100 BRAM tiles
and 504 DSPs. Against the shared-LUT baseline, this saves 6,224 LUTs and costs
488 DSPs. The control core previously used 537 DSPs, so the approximate total
would remain below 1,248, but standalone deltas cannot prove full-design fit.
Source hashes match the completed run and reports are archived. Full-layer
validation is starting; complete synthesis and routed timing are next gates.
