# BF16 LM-head arithmetic audit

The LM head is a dense BF16 projection using the resident embedding table:
128,256 vocabulary rows by 2,560 hidden elements. It cannot use the ternary
projection path. The FPGA implementation and greedy selection are now physically
verified; see [deployment evidence](lm-head-deployment.md). Autonomous PL
generation and the chatbot remain unfinished.

`python -m tools.lm_head_audit` compares mathematical exact product accumulation
and sequential FP32 accumulation against the pinned full-model CPU logits.
It samples each prefix's top 32 logits, 32 nearest zero and regularly spaced
vocabulary rows. Integer rounding checks include ties, carry, signed results
and subnormal boundaries. The entire resident embedding tensor is scanned for
finite BF16 significand exponents.

Across 1,603 sampled row/prefix pairs, exact accumulation differs from the CPU
at 30 BF16 outputs and sequential FP32 accumulation differs at 22. The sampled
exact winners equal the reference winners for all five prefixes. This does not
prove full-vocabulary argmax agreement or universal numerical equivalence.
[Evidence](results/lm-head-audit-2026-09-12.json).

The model weight significand exponents range from -37 to -4. The five observed
final-normalized hidden vectors need conservative signed fixed-accumulator
widths of 74–78 bits if products are accumulated exactly. Those bounds apply
only to these observed vectors, not arbitrary BF16 activations. A hardware
choice must handle or explicitly reject values outside its numerical contract.

The initial full-product and generated-sequence gates below now support exact
integer accumulation as the first hardware contract. Preserve CPU logits as
independent comparison targets alongside exact arithmetic targets; do not
rewrite CPU captures to hide the documented differences.

## Full-vocabulary exact accumulation

`.venv/bin/python -m tools.lm_head_full_audit` now checks all 128,256 vocabulary
rows for each of the five recorded prefixes: 641,280 BF16 logits. It reconstructs
exact integer sums using two bounded limbs and crosschecks 2,505 rows against
the independent scalar arbitrary-integer implementation. Limb-capacity checks
reject unsafe exponent spreads instead of overflowing silently. Unit tests
cover signed sums, cancellation, zero and rejected ranges.

Exact accumulation differs from pinned CPU logits at 106 elements, but selects
the same winning token at all five prefixes. This closes the full-vocabulary
coverage gap for these traces. The separate autoregressive audit below checks
generated choices; neither test establishes universal CPU bit equivalence.
[Full-vocabulary evidence](results/lm-head-full-audit-2026-09-12.json).

## Autoregressive comparison and initial contract

`.venv/bin/python -m tools.lm_head_decode_audit` runs the pinned CPU transformer
with persistent KV for the five-token reference prompt, then compares CPU and
exact LM heads over all vocabulary rows at each generated step. All eight
choices match: `[1115, 374, 264, 4382, 3187, 315, 264, 13325]`. Because choices
match before each next input, both heads follow the same autoregressive history.
The audit would stop at the first divergence. It verifies every prompt-layer
output and KV tensor against the existing full-model trace before generation.

There are 164 differing BF16 logits across the eight generated choices. Also,
the CPU's single-token and batched calls differ at 16 logits for the identical
initial hidden vector, with the same winner. Bit equivalence to one CPU matrix
shape is therefore a narrower property than mathematical dot-product fidelity.
[Autoregressive evidence](results/lm-head-decode-audit-2026-09-12.json).

Use exact signed product accumulation, one ties-to-even BF16 rounding and
lowest-index argmax as the **initial LM-head hardware contract**. Simulation
must match the exact integer oracle bit for bit; deployment must compare logits
and generated IDs against both the exact oracle and preserved CPU traces.
The current evidence covers one prompt and eight generated choices, not all
prompts or contexts. Broaden those checks during integration, and investigate
any token divergence. This host audit provides no PL performance or chatbot
completion evidence.

## Exact accumulator sizing for hardware

The observed 74–78-bit bounds are insufficient as a general hardware contract.
For the pinned table, a finite weight is a signed eight-bit significand times
`2**e`, with `e` between -37 and -4. An arbitrary finite BF16 hidden value has
the same representation with `e` between -133 and 120. Thus every product is
an integer multiple of `2**-170`, and its shift from that base is at most 286.
Each product significand has magnitude below `2**16`; summing 2,560 products
adds at most twelve bits. A **315-bit signed accumulator** therefore holds the
exact dot product for every finite BF16 hidden row with this pinned table:
`1 + 16 + 286 + 12 = 315` bits. Zero terms contribute nothing.

This bound depends on the verified weight range and model identity. A future
implementation must enforce that model contract and reject nonfinite operands;
it must not silently truncate to a width inferred only from sample activations.
Exact integer sums allow interleaved lanes and a final reduction tree without
changing results. Round once to BF16 using ties-to-even, then choose the lowest
vocabulary index among equal maxima. Resource, timing and DDR measurements are
still required before choosing the lane count or accepting a throughput claim.
