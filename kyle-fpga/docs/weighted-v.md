# Weighted V

The RTL now implements a reversed-pair, blocked FP32 reduction that passes the
[captured CPU regression](weighted-v-divergence.md). The deployed firmware still
uses the earlier serial reduction; routed build and physical validation of this
fix remain. See [fix status and evidence](weighted-v-reduction-fix.md).

`rtl/attention_weighted_v.sv` consumes 1–4096 BF16 probabilities and matching
128-element cached V heads, then emits one 128-element BF16 output head.
For each output dimension:

1. Start a positive-zero FP32 total and split the token sequence into consecutive
   blocks of at most 512 tokens.
2. Start a positive-zero FP32 partial sum for each block. Process adjacent pairs
   in reversed order: 1, 0, 3, 2, … relative to the block start. An unpaired final
   token is processed last.
3. Multiply each BF16 probability/value in FP32 and round every FP32 addition.
   Add each completed partial sum to the running total in increasing block order.
4. Round the final total to BF16 with round-to-nearest-even.

`tools/weighted_v_contract.py` expresses this hardware contract for verification.
The independent CPU implementation and captured expectations are unchanged.
Agreement is verified for the pinned model geometry and CPU environment; this is
not a claim about every CPU backend's reduction order.

The external stream remains in normal token order. One BF16 probability precedes
sixteen 128-bit V beats per token. A 16-word distributed RAM saves the first
member of a pair so the second can be accumulated first. Two 128×32 BRAM banks
hold block partials and running totals. The existing FP32 adder performs block
merges. First-use zero selection avoids a RAM reset sweep.

Both `last` markers refer to their entire input streams. Output is sixteen
128-bit BF16 beats; `out_last` marks the final beat and completion waits for its
acceptance. Marker errors retain transfer counts. Error bits remain: 0 invalid
descriptor, 1 marker mismatch, 2 non-finite arithmetic/output. NaNs are canonicalized
at BF16 output; zero-probability times infinity is still evaluated and reported.
Reset discards partial work, pair buffers and blocked output through control
state; no stale partial or total is reused by a new command.

```bash
.venv/bin/python -m unittest tests.test_weighted_v_contract
.venv/bin/python -m tools.sim_weighted_v_repro
.venv/bin/python -m tools.sim_weighted_v
.venv/bin/python -m tools.sim_attention_head
.venv/bin/python -m tools.sim_attention_dma
.venv/bin/python -m tools.sim_layer --control
```

The new RTL passes 200 weighted-V commands / 104422 tokens / 25600 output
comparisons, including captured CPU data, 512-token boundaries, malformed streams,
non-finite cases, backpressure and reset. Complete attention passes 233 cases;
attention DMA passes 265 commands. Public layer simulation passes 20 commands
and 434560 exact BF16 intermediate comparisons. The cached-attention audit now
matches CPU at contexts 128, 512 and 4096, including the earlier five differences.

Standalone synthesis uses 2143 LUTs, 501 registers, two RAMB18 blocks (one BRAM
tile) and two DSPs, with +0.929 ns setup slack at 100 MHz. This is not routed
full-design timing or physical verification of the fix. Earlier serial results
are preserved in [the original test receipt](results/weighted-v-2026-09-11.json).
