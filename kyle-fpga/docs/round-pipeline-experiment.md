# Attention rounding pipeline experiment

The combined 125 MHz route exposes long weighted-V partial-result-to-error
and accumulation paths. This isolated branch adds `fp32_prepare_round` and
`fp32_finish_round`, separating leading-bit/exponent/shift selection from the
variable shift and round-to-nearest-even increment. The existing monolithic
function remains unchanged as a compatibility reference. NumPy reference
checks exercise both forms for addition and multiplication.

Weighted-V uses the two-stage rounder for products and sums. The issue/drain
pipeline grows from three to five stages, operand/address delays follow the
new valid stages, and block merging gains one normalization cycle. Reversed
pair order, 512-token blocks, separate FP32 multiply/add rounding and final
BF16 output rounding remain unchanged. FP32 addition alignment is not split
by this experiment, and other reported timing paths remain unresolved.

Validation passes 204 weighted-V commands / 104,430 tokens / 26,112 BF16
outputs, including 4096-token CPU cases, captured checkpoint cases, block
boundaries, nonfinite errors, independent stalls and reset. The NumPy FP32
suite passes 163,600 vectors (40,900 per operation), checking staged and
original add/multiply as well as unchanged divide/square root. Source-bound
receipts are in `results/round-pipeline-2026-09-20/`.

Full-layer validation is next. Resource cost, routed timing, complete-design
fit and physical performance are unverified. Extra cycles must be offset by
a measured frequency/throughput benefit before integration into the final
chatbot. The live board and active physical builds use separate worktrees.
