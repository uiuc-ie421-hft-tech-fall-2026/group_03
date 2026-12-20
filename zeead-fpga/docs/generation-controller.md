# Autonomous generation scheduler core

`rtl/generation_controller.sv` implements token storage, decoder/head sequencing,
prefill skipping of intermediate heads, generated token feedback and a sixteen
entry output FIFO. It is now integrated and physically deployed. See the
[autonomous chatbot evidence](autonomous-deployment.md).

The core accepts token appends only while idle, unfaulted, with no unread output,
and below the context/token bounds. Command admission takes priority over append.
A generate command latches the prompt boundary and positive output limit. Invalid
generate descriptors complete with error without issuing child commands. Busy
commands and ACKs are ignored. ACK cannot remove a fault or unread output.

Each successful decoder completion advances processing position after checking
the committed child KV prefix. Only the final prompt position runs the head.
Selected tokens are written to context and output storage together; the last
selected token remains unprocessed when generation ends, to be processed before
the next prompt. The head uses the decoder's result address directly. Its caller
must fix the remaining head descriptor to all vocabulary rows, no capture.

The output interface uses valid/ready, with stable data under backpressure. The
controller retains ownership while waiting for FIFO space, reserving space before
starting a head command. EOS IDs 128001 and 128009, generation limit and capacity
stop generation with distinct reasons. Context never wraps. Child failure or
unexpected KV prefix poisons the parent until successful context clear.

Clear is accepted while idle, including with pending output. It clears the child
decoder first; only success invalidates token/output state. A failed clear leaves
state and unread output intact. Active fabric reset must reset the child engines
and AXI fabric together. Token RAM contents need no reset because cursor validity
controls access. The default context capacity is 4096; FIFO depth must be a power
of two and at least two if overriding the synthesis defaults.

Reproduce from the generation worktree:

```bash
.venv/bin/python -m tools.sim_generation
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -source scripts/synth_generation.tcl
```

Simulation passes 21 commands with stalled child models: exact descriptors over
two turns, retained last token, queue backpressure and stable outputs, busy and
invalid commands, both EOS IDs, child errors, incorrect committed prefix,
invalid selection, failed-clear recovery, all 4096 context entries, and joint
reset during decoder/head activity. This does not test actual transformer
arithmetic, AXI transport or public MMIO ownership.

Out-of-context synthesis uses 257 LUTs, 141 registers, two BRAM tiles and no DSPs.
Estimated internal slack is +7.414 ns at 100 MHz, without external I/O constraints
or routing. [Simulation receipt](results/generation-controller-2026-09-12.json)
and [synthesis receipt](results/generation-controller-synthesis-2026-09-12.json)
bind the tested sources and results.

Public child muxes, ownership, token registers and IRQs are now integrated and
physically verified. Broader context/fault tests and optimization remain.
