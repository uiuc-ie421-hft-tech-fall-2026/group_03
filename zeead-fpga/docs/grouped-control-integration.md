# Grouped attention through public control

This experiment preserves standalone one-head attention commands and uses
two/four queries per shared KV stream under layer ownership. GROUP_HEADS
propagates from bitnet_control through decoder_engine and layer_controller.
Its default remains one; the hardware wrapper has not yet selected a new
group width. The existing arithmetic operation order is preserved.

A latched cmd_single flag selects one active query inside the grouped QK,
softmax and weighted-V engines. Inactive children receive no commands or K/V
beats; their stale done/error/ready state cannot affect the active group. DMA
limits Q/Y lengths and its final write marker to the active query count.
Changing the flag while busy cannot change the in-flight work. Public commands
select single mode; layer ownership selects the configured group width. No
additional standalone attention datapath is instantiated in a grouped build.

Public control simulation passes at configured widths 1, 2 and 4, including
standalone attention numerical/traffic checks, IRQs, owner exclusion, other
DMA engines, head results/faults and 39 synthetic vector packets. This test
uses stub children for some generation checks; it is not complete generation.

At two physical heads, mixed-mode arithmetic passes 114 fixture commands
(38 grouped and 76 single), including exact probabilities/outputs at 4096
tokens, framing, causal masking, nonfinite operands, reset and stalls. The
same mixed fixtures pass AXI DMA plus 32 descriptor/fault/boundary/reset
cases. Alternating modes includes inactive-query nonfinite data and mode
changes after command acceptance. Four-head mixed-mode tests are running.
Complete layer execution through public control is also running.

The fixture adapter extracts individual query/reference outputs from accepted
grouped fixtures and checks original provenance and unchanged numerical
oracle sources. It recomputes per-query nonfinite flags so an inactive bad
query cannot poison a single-head command. Reproduce with:

```bash
.venv/bin/python -m tools.sim_grouped_modes --fixture-root /home/kyle/fpga_transformer/.cache/performance-grouped-qk-worktree
.venv/bin/python -m tools.sim_dot --control --group-heads 2
.venv/bin/python -m tools.sim_layer --control --group-heads 2
```

Before physical use, finish full public layer validation, select a compatible
head implementation, include grouped modules in the Vivado project and
choose the wrapper parameter. Then run complete synthesis, routing and board
acceptance with matched short/long-context profiles. Existing OOC resource
numbers predate dynamic single mode and do not prove combined fit or timing.
