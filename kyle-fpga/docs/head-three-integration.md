# Three-port exact LM head integration

This experiment starts from the accepted arithmetic candidate on performance-rc2.
The parameterized partition/DMA modules and DSP arithmetic attributes come from
performance-head-dsp at cfe220b. No numerical format, model image, MMIO ABI, or
chat interface changes are introduced.

The head uses HP0, HP1, and HP2 concurrently. The existing head busy interval
owns all three ports until every child drains. HP2 returns to vector DMA after
completion; valid/ready response gating prevents an inactive engine consuming
another engine's transactions. Existing command exclusion keeps vector work
and the head sequential. Attention retains HP3.

The public AXI-Lite integration simulation passes all existing control,
projection, vector, attention, and generation cases. The head tests now cover
three partitions, exact captured logits and argmax ties, isolated writes and
canaries, read/write faults on HP2 as well as the original two ports, and
rejection of competing vector commands/ACKs during head ownership. The separate
head-width experiment provides checkpoint-vector DMA coverage at each width.
The control receipt is in results/head-three-2026-09-20/control-results.json.

Full implementation is the next fit/timing gate. This candidate is not deployed
and has no measured chatbot speedup. DSP primitive functional validation is
running separately on performance-head-dsp; both numerical and routed timing
gates must pass before board activation.
