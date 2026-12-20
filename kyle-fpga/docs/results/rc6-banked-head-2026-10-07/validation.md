# RC6 banked LM-head accumulation prototype

Each eight-lane product is split into at most two adjacent 32-bit columns.
The columns have opposite parity, so each lane updates one indexed even bank
and one indexed odd bank per beat. The existing signed 42-bit columns, pair
tree, fold, and BF16 round order remain exact. A 17-bit row tag on each bank
entry makes untouched columns zero for the current row while the prior row is
being snapshotted. The engine limits a command to at most 128,256 rows, within
the tag range.

Vivado Simulator 2025.2 checks passed on 2026-10-07:

| Check | Result |
| --- | --- |
| `tools.sim_lm_head_engine` | 20 exact engine commands, including random BF16 rows, marker/model-range faults, reset, output stalls, argmax ties, repeated same-bin updates, opposite-sign cancellation, zero rows after nonzero rows, a shift at the bin 4/5 boundary, and maximum finite hidden plus maximum legal weight exponents (bins 8/9). No command exceeded 16 rows. |
| `tools.sim_lm_head_dma` | 37 exact DMA commands with capture, in-place output, AXI faults, canaries, and reset; at most 19 rows per command. |
| `tools.sim_lm_head_stream` | Three continuous rows accepted one beat per cycle through both boundaries, with a zero middle row and bounded backpressure at the last beat when output slots fill. |

SHA-256 of tested sources and generated exact fixtures:

| File | SHA-256 |
| --- | --- |
| Banked `rtl/lm_head_stream_dot.sv` | `d7d8a5dd24706b201f1b5def41bcd7992719ba3e1f36b040d55f9b09f981003c` |
| Baseline `rtl/lm_head_stream_dot.sv` | `b08194521f72b40f4498a6f79b9ccccedf2b104a0a493f4c2e29efd9ee994adf` |
| `rtl/lm_head_engine.sv` | `b7df406311431eab09b3c4515615b95b4d56f04d58d7053da3c391bddb4698b0` |
| `rtl/lm_head_round.sv` | `a9019b6cd3a4d73dc44cd423a3082442b4f29d6ec27db348b2feaa9b1884f6c6` |
| `tests/lm_head_stream_engine_tb.sv` | `2aa36c1efbe36b16cd2de94b4e1a8709189e025ff0f446205558c851a0163c61` |
| `tests/lm_head_engine_tb.sv` | `55d8beea7aeb19634535de83120918fd31bec9daa0de2c3c3fbe9106fe3fc09d` |
| `tests/lm_head_dma_tb.sv` | `5fb1ed920127fc7fc09161040177569cff9ada2bbee7e50c94c7810662accbd5` |
| `tools/sim_lm_head_engine.py` | `82594d614561009f409cf04c017a8138b7e918652da4a5d1036e112393f279c6` |
| `tools/sim_lm_head_dma.py` | `3da98817d289a3bb8ffdaf39cad344780009a7a357fc9064c3056b2602e63572` |
| `tools/sim_lm_head_stream.py` | `4cc207dfc640569272df2980b76fb3b944523145feaa3eb1eea52f5aa5388450` |
| Generated engine `vectors.txt` | `76e80d790daa5aa840fc3b44b58f723dfb72c58827bc1dfd8147b31b933113f5` |
| Generated DMA `vectors.txt` | `3129e6da915d25e4eae031d5bfe7b3a8dd36c657fef7f69b30731df2e73499ab` |

## Matched standalone synthesis

Both sources were synthesized out of context with Vivado 2025.2 for
`xck26-sfvc784-2LV-c`, using the same `lm_head_stream_dot` top and 5.000 ns
clock constraint. Both Vivado sessions exited successfully. The complete
probe Tcl, utilization report, timing report, and console log are archived
as `banked-*` and `baseline-*` files in this directory.

| Resource per head | Baseline streaming accumulator | Banked accumulator | Change |
| --- | ---: | ---: | ---: |
| LUTs | 5,401 | 6,978 | +1,577 |
| Flip-flops | 2,337 | 7,135 | +4,798 |
| BRAM tiles | 0 | 0 | 0 |
| DSPs | 158 | 94 | -64 |

The per-head tradeoff is **+1,577 LUTs, +4,798 flip-flops, and -64 DSPs**.
If four copies were integrated, direct multiplication gives an estimated
aggregate change of +6,308 LUTs, +19,192 flip-flops, and -256 DSPs. This is
only an estimate from standalone per-head synthesis; it does not prove the
four-head integrated mapping or fit.

At the standalone 5 ns constraint, synthesis timing reports setup slack of
1.873 ns baseline and 0.889 ns banked, hold slack of 0.079 ns baseline and
0.107 ns banked, and pulse-width slack of 1.738 ns for both. These are
out-of-context synthesis estimates, not routed timing or timing closure.
The banked variant trades LUTs and registers for fewer DSPs; its lower setup
slack makes the integrated timing result an open question.

The source revisions were banked `459e574e2ad96302db37d85c9ac2567b7ca7b84a`
and baseline `a12428e2a1f3ccdec690baee769c667f50b5734c`. Shared rounder
source SHA-256 is `a9019b6cd3a4d73dc44cd423a3082442b4f29d6ec27db348b2feaa9b1884f6c6`.

| Archived evidence | SHA-256 |
| --- | --- |
| `banked-run.tcl` | `c70d2c673e83dcc6436b55f82650e6deecb6a4f89dd8379fa804b5f2faff6c96` |
| `banked-utilization.rpt` | `929c2e5d75d22ff4b1abe2cec217b8a9713ff98f51eea0624346f8ad4ab725cf` |
| `banked-timing.rpt` | `ffae16db1bdadb85064a994c5013a69c361a8881d23d57cb9dabe40edfdf55d2` |
| `banked-console.log` | `701a0d439892ec23223fd248d62c1d836b42c75814d243ef4e0eb427fa5edd90` |
| `baseline-run.tcl` | `e50e6dd04ade0ab2b0eb7244702c339c3959bfd04829e6f987bb2d34bc1b444f` |
| `baseline-utilization.rpt` | `9684e4f1f1c0a98d149da21622d01628511d803da3799d99ad59cc016b6d8915` |
| `baseline-timing.rpt` | `6c9e9888a309039959e01142d3f30a94a5aa7dd71af30d7aa837e22ac88e06d7` |
| `baseline-console.log` | `d3b854ed50ff7edb9409c30286d02329a9562d6d5585c6cb31b1c6cfef6b0472` |

A separate full banked-design synthesis was still running when these reports
were captured. No integrated resource-fit, route, board, or full-vocabulary
result is claimed.
