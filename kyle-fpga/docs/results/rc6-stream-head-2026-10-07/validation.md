# RC6 streaming LM head: bounded validation

The engine now accepts the next 320-beat row while the previous row moves
through its exact pair tree, column fold, and BF16 rounder. One eight-lane,
ten-column accumulator is reused. The original single-row `lm_head_dot`
remains available for baseline tests but is not instantiated by the engine.

Vivado Simulator 2025.2 checks passed on 2026-10-07:

| Check | Result |
| --- | --- |
| `tools.sim_lm_head_stream` | Three rows accepted at one beat per cycle across both row boundaries. With output blocked, the third row's final beat stalled after 959 beats were accepted, then resumed without losing or reordering logits. |
| `tools.sim_lm_head_engine` | 18 commands passed exact BF16 logits, lowest-index argmax, marker and model-range errors, output stalls, descriptor bounds, and reset. |
| `tools.sim_lm_head_dma` | 37 commands passed exact logits and argmax, capture and in-place cases, AXI faults, canaries, and reset. The largest case had 19 rows. |
| Four-port control elaboration | Passed with `MVM_PORTS=4, SHARED_QUANT=1` and the streaming engine instantiated. |

SHA-256 hashes of the tested datapath, testbenches, runners, and generated
engine/DMA fixtures:

| File | SHA-256 |
| --- | --- |
| `rtl/lm_head_stream_dot.sv` | `b08194521f72b40f4498a6f79b9ccccedf2b104a0a493f4c2e29efd9ee994adf` |
| `rtl/lm_head_engine.sv` | `b7df406311431eab09b3c4515615b95b4d56f04d58d7053da3c391bddb4698b0` |
| `rtl/lm_head_round.sv` | `a9019b6cd3a4d73dc44cd423a3082442b4f29d6ec27db348b2feaa9b1884f6c6` |
| `rtl/lm_head_dma.sv` | `93c0b99344626c97d0631527aecfb8dab0b7a600a4d56dbde65e2846ce9d8208` |
| `tests/lm_head_stream_engine_tb.sv` | `823ee3e1b33d313c192d71ed6c1397854be2dabbae6c95b333bf8dedf6dcbe6f` |
| `tests/lm_head_engine_tb.sv` | `55d8beea7aeb19634535de83120918fd31bec9daa0de2c3c3fbe9106fe3fc09d` |
| `tests/lm_head_dma_tb.sv` | `5fb1ed920127fc7fc09161040177569cff9ada2bbee7e50c94c7810662accbd5` |
| `tools/sim_lm_head_stream.py` | `4cc207dfc640569272df2980b76fb3b944523145feaa3eb1eea52f5aa5388450` |
| `tools/sim_lm_head_engine.py` | `1429a21b8fdd5213c6ac86a80f95308a5fa1e50899b8885b1888f84cb157a376` |
| `tools/sim_lm_head_dma.py` | `3da98817d289a3bb8ffdaf39cad344780009a7a357fc9064c3056b2602e63572` |
| Generated engine `vectors.txt` | `89ef17aa2dc7693892b3c2550c8739a73c30917006e58295f42db5e13323e54d` |
| Generated DMA `vectors.txt` | `3129e6da915d25e4eae031d5bfe7b3a8dd36c657fef7f69b30731df2e73499ab` |

No synthesis, routing, board action, full vocabulary run, or model checkpoint
run was performed for this candidate. The extra first-beat zero mux on the
accumulator input still needs a fresh 200 MHz timing and resource gate.

## Hardware checkpoint

Source `4f9b955` merges the streaming head with the RC6 bandwidth reporter and
controller checks. Full synthesis is running in `.cache/rc6-stream-head-worktree`,
log `build/rc6-stream-head-console.log`. Do not start another build in that
worktree or edit its hardware sources while the recorded process is live.
The earlier four-port/nonstreaming RC6 design completed full synthesis and is
retained separately in `.cache/performance-rc6-worktree`; neither has a routed
RC6 bitstream or a physical performance result yet. RC5 remains the board rollback.

Next gate: inspect streaming core LUT/DSP/BRAM fit, complete synthesis, then
run the existing build script with phase `implement` if fit is acceptable.
A separate RMS body-pipeline experiment is being prepared in
`.cache/rc6-rms-pipeline-worktree`; it must not alter this live build.
The whole-decode 75% DDR target remains open.
