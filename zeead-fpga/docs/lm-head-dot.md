# Exact BF16 LM-head dot core

This component is now integrated and physically verified; see
[deployment evidence](lm-head-deployment.md). The standalone measurements below
record its earlier component verification.

`rtl/lm_head_dot.sv` accepts eight paired hidden/weight values per beat and
accumulates an exact dot product. It supports aligned lengths 8–2560. Products
use eight-bit significands, are aligned to base exponent -170, converted to
signed integers, accumulated in eight 315-bit lanes, and combined in a three-
level registered tree. `lm_head_round` rounds the result once to BF16.

Weights must be zero or have BF16 exponent field 97–130, the verified pinned
table range. Hidden operands may be any finite BF16, including subnormals and
signed zero. The 315-bit bound covers maximum same-sign sums, not just observed
activation ranges. A mathematically overflowing BF16 result becomes signed
infinity; invalid operands instead set an error and return canonical NaN.

Commands are accepted only while idle. The length is latched, input last markers
are checked against that length, and all expected beats are consumed even after
a marker or operand error. Input gaps are allowed. Busy commands and ACKs are
ignored. Done/result/errors remain stable until a new command; idle ACK clears
done. Reset cancels all pipeline work. This is an arithmetic core: an enclosing
DMA engine must drain external traffic before resetting it independently.

| Error bit | Meaning |
| --- | --- |
| 0 | Empty, unaligned or oversized descriptor; no input accepted |
| 1 | Early or missing input last marker |
| 2 | Nonfinite hidden value or weight outside the pinned model range |

From the isolated worktree, reproduce model-backed simulation with:

```bash
/home/kyle/fpga_transformer/.venv/bin/python -m tools.sim_lm_head_dot \
  --reference-root /home/kyle/fpga_transformer
```

Omit `--reference-root` for synthetic-only verification. The test checks exact
integer arithmetic, minimum/maximum finite inputs, cancellation, signed zero,
model-range rejection, command errors, stalls, active reset and completion
handling. Model cases sample vocabulary rows from five recorded prefixes and
eight autoregressive steps. These are sampled dot products, not a complete
vocabulary hardware test. With no input gaps, a full row takes 331 simulation
cycles, including command and completion overhead.

The out-of-context synthesis probe reports 17,917 LUTs, 10,454 registers,
zero BRAM and zero DSPs. Estimated internal setup slack is +4.201 ns at 100 MHz.
This is not routed timing, constrained external-I/O timing, DDR throughput or
integrated FPGA fit. The subsequent cached engine, DDR DMA, argmax and
diagnostic capture are now integrated; see deployment evidence above.
