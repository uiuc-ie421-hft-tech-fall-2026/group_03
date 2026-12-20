# Grouped attention DMA captured descriptor pipeline

Base: `3c07e90c5634dbc5a15f91319dc639bd04abe414`. The selected final routed path was `y_addr[21]` to grouped attention `errors[2].CE`, −0.424 ns at 4 ns (4.148 ns data, ten levels), through address-end and descriptor comparisons. This candidate has not been synthesized or routed.

Command fields were already captured on handshake. PREPARE now registers 41-bit Q/K/V/Y endpoints; VALIDATE registers 13 exact predicates for token/position bounds, four alignments, four DDR ranges, K/V non-overlap and Q exact-in-place-or-non-overlap; CHECK alone decides admission. Cached K/V cannot be overwritten, and single-query mode still selects 256-byte Q/Y spans. Core ACK remains asserted across all preparation phases; prior core/writer completion is sampled only after START has launched the children. Invalid descriptors launch no child or AXI request. Valid startup gains two cycles; invalid completion gains two wall-clock cycles, while the public invalid-command `cycles` counter remains zero as before. Per-beat AXI and arithmetic paths are unchanged.

Bounded exact xsim results, with at most 32 context tokens:

| Check | Result |
| --- | --- |
| `python -m tools.sim_grouped_attention --quick` | PASS, 15 independent arithmetic fixtures each for HEADS=2 and HEADS=4. |
| Baseline grouped DMA with the same fixtures | PASS, 47 commands per head count, using base RTL/testbench. |
| `python -m tools.sim_grouped_attention_dma` | PASS, 52 commands per head count, exact DDR outputs/canaries/faults/aliases and reset. |

The candidate adds two single-query cases (separate Y and exact Q in-place) and reset/reuse checks in PREPARE, VALIDATE and CHECK. Existing tests poison live command pins after valid and invalid acceptance; invalid descriptors remain busy through the two new phases and cause no AXI traffic. The first 15 baseline/candidate fixture commands have identical read/write beat counts and exact expected outputs. Completion-cycle differences vary with the queued AXI memory's periodic stalls, so those profiles are not a standalone throughput claim. Boundary descriptors include the 4096-token limit as an invalid/bounds check; no long 4096-token computation ran.

Archived arithmetic/candidate JSON files contain source and fixture SHA-256 values; baseline and candidate logs include PASS/profile evidence. Base RTL SHA-256 was `c79c80b7a54adf7ed77fd1bc2a872c93f0794f92d22dd9aa5dbc52f26afc6f8f`. Changed source SHA-256: `rtl/attention_group_dma.sv` `eae88a025675272042706f8e5b7e1a81f3e7844aff87de15b8d5a1c7c89d3abc`; `tests/attention_group_dma_tb.sv` `7b4f563080d8f5a8777de6ad2375c13fba0897f357d80c52d12ba62cd8e20bc6`; `tools/sim_grouped_attention_dma.py` `c3cd5d681bb8f530406729fc5bbfcd10cb2cc86dbc506a452ee90d1dd5322c89`. The production wrapper instantiates `GROUP_HEADS=2`; candidate-only, two-thread 4 ns `HEADS=2` OOC script SHA-256 is `cd07dbb7f621397020d36229ed6386b3859f9c3c077497c93833705558a33ca4`. The script reports captured address → endpoint → predicate → decision paths and the direct/live address → decision cuts. It has not been run. No OOC, full build, or board action was run; physical timing and resources remain unmeasured.
