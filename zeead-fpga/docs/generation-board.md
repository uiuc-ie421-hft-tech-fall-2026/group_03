# Autonomous generation board verification

The test submits prompt IDs through `0x808`, starts generation once per segment,
then collects output IDs via IRQ and `0x80c`. The PS performs no transformer
arithmetic and issues no decoder/head commands. It checks final hidden values
after each scenario and brackets the suite with full resident-model readbacks.
This is a fixed-token diagnostic; tokenizer/chat integration remains separate.

Generate the source/hash-checked fixtures from the existing head audits:

```bash
.venv/bin/python -m tools.generation_board_fixtures
```

In the isolated generation worktree, add
`--reference-root /home/kyle/fpga_transformer`. This refreshes that worktree's
head fixtures and writes `build/generation_fixtures/sequence.bin` plus a manifest.
The binary contains a 32-byte header, five prompt IDs, eight expected output IDs
and 2560 final BF16 hidden values. It is 5204 bytes; all expected values are
comparison data only.

After building, packaging and deploying capabilities `0x3fff`:

```bash
.venv/bin/python -m tools.kria_control push
.venv/bin/python -m tools.kria_control push-generation
.venv/bin/python -m tools.kria_control autonomous-test
```

Append `--socket /home/kyle/fpga_transformer/.cache/kria-ssh.sock` when using the
isolated worktree. `push` transfers/compiles software; `deploy` is the separate
firmware activation command. Do not execute the autonomous test on `0x1fff`.
The older `generation-test` remains the PS-scheduled decoder/head diagnostic.

The suite checks three scenarios against one audited autoregressive history:

| Scenario | Operations | Expected final state |
| --- | --- | --- |
| Uninterrupted | Five prompt IDs, generate eight | append 13, processed/KV 12 |
| Pause/resume | Same prompt, generate four, drain, generate four | append 13, processed/KV 12 |
| Second prompt | Same prompt, generate three, append the reference fourth output as user input, generate four | append 13, processed/KV 12 |

The third case checks the retained last generated token followed by a new input;
its second output segment must match reference outputs five through eight. The
suite therefore compares 23 output IDs and three final hidden vectors (7680 BF16
elements), with five generation commands. Each scenario starts with clear; final
clear releases ownership before the model readback. Delayed output consumption
is exercised, but these short traces do not fill the sixteen-entry FIFO.

The board wrapper validates model/fixture hashes and exact record order, tokens,
cursor/committed-prefix values and completion status. It independently compares
all downloaded hidden captures. Results and dumps are retrieved under
`build/board/autonomous-results.json*`, including on benchmark failure.

Results include host time to first token, operation time, IRQ count and hardware
cycles. The hardware cycle counter is 32-bit (wraps after about 42.95 seconds at
100 MHz); these short scenarios fit within that bound. Use host elapsed time for
longer runs. Interrupt waits allow prompt processing to exceed two seconds.

All three scenarios now pass on physical hardware, including independent capture
comparisons and model readbacks. See [deployment evidence](autonomous-deployment.md). The integrated
layer regression passes 20 commands, 126 retained stages and 434,560 exact BF16
elements with generation admission checks. See
[its receipt](results/generation-layer-control-2026-09-12.json).
