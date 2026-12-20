# LM-head DMA captured descriptor validation

Base: `1fa247ba77f49e8a310b0114b3628c2d8bf07220` (`performance-rc6-head-validate`). The routed predecessor's selected path was `head_dma/controller/child_rows_reg[0][2]` to lane 0 DMA state CE, −0.759 ns at 250 MHz (4.435 ns data, 13 levels, four CARRY8). This candidate has not been synthesized or routed.

The child DMA now captures all command fields on handshake, computes row and 40-bit address endpoints in `DESC_PREP`, then checks the captured descriptor in `DESC_VALIDATE` before starting the head or AXI children. Bounds and overflow widths are unchanged. Head errors and logits are sampled only after launch, avoiding stale child status in the two new preparation states. A valid child command gains two startup cycles; a standalone invalid descriptor reports `done/error` after two busy cycles and issues no AXI command. The parallel wrapper still rejects its own invalid descriptors immediately (zero busy cycles). A disabled capture still ignores the logits address. Per-beat behavior and arithmetic are unchanged.

Bounded Vivado xsim checks use synthetic fixtures and no full vocabulary run. The largest case has 33 vocabulary rows to exercise a partition tail; it does not use 33 input/context tokens.

| Command | Result | Coverage |
| --- | --- | --- |
| `python -m tools.sim_lm_head_dma` | PASS, 37 commands | Exact logits/argmax, capture and in-place tails, bounds including overflowing rows, hostile command-pin changes immediately after handshake, invalid descriptors with no AXI activity, AXI faults, reset/reuse. |
| `python -m tools.sim_lm_head_parallel_dma` | PASS, 53 commands | Two datapaths, partition/tail cases, independent AXI faults, invalid descriptors with no AXI activity, immediate command-pin changes, reset/reuse. |

Machine-readable results and full source SHA-256 lists are in `standalone-results.json` and `parallel-results.json`. Key SHA-256: `rtl/lm_head_dma.sv` `245aa1715186dea830059da5b472b894ddec39f1b316d4e6ad1fa09a6dcc26b8`; standalone TB `9e366ed38ac53d99db3adde6748550f26f255d3280c64c3e8b17ea5573dab0e6`; parallel TB `4b90bc55df2d8a72622d76ce768b40be3260d108e0946ff98b7718c7552fbbeb`; unchanged parallel runner `4ca9238322ec9b20e3e62e6c7b32cb5af2073ecfc1357086bbf918a59a327365`.

No OOC or full Vivado build was run while the parent implementation was active. Physical timing and resource effects remain unmeasured.
