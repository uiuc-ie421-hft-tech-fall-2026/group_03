# Captured AXI command validation

Base `09e5e8a`. Reader and writer now capture the address and beat count on
command handshake, plus one flag for nonzero low byte-count bits. They check
alignment, nonzero length, and 40-bit end-address overflow during the **existing
first burst-descriptor preparation edge**. A valid command still presents its
first AR/AW on the same clock as before. An invalid command completes one
clock later with its error set and no AR, AW, W, or read-data activity. Ending
exactly at `2^40` remains legal; ending beyond it is rejected. The writer's
sticky-error update is gated during validation so it cannot overwrite the
validation error on the same edge.

Bounded XSim checks passed after poisoning `cmd_addr` and `cmd_bytes`
immediately after every handshake:

| Check | Result |
| --- | --- |
| `tools.sim_axi --burst-beats 1 --outstanding 2` | 30 commands, 2/2 peak outstanding |
| `tools.sim_axi --burst-beats 16` | 30 commands, 8/8 peak outstanding |
| `tools.sim_axi --burst-beats 64` | 30 commands, 8/8 peak outstanding |
| `tools.sim_axi --burst-beats 256 --outstanding 2` | 30 commands, 2/2 peak outstanding |
| `tools.sim_vector_dma --quick --no-reference` | 47 synthetic vector-DMA commands with bounds, faults, canaries, and reset |

The AXI testbench checks no bus traffic for invalid commands, 4 KiB splits,
maximal legal bursts, 16-byte tails, command wrap at `2^40`, rejection beyond
that boundary, backpressure stability, faults, and reset. The 64-beat
no-stall 512-beat case took **514 reader / 515 writer cycles** in both the
base and candidate, with zero address stalls. Burst-1 still has the prior
one-address-per-two-clocks throughput limit; its 512-beat case took
1,025/1,026 cycles. [Test output](validation-output.txt) and
[vector-DMA case metadata](vector-dma-cases.json) are archived. Grouped
attention DMA had no pre-existing short fixture in this worktree, so the
bounded vector-DMA integration test was used.

Vivado 2025.2 synthesized old and new readers/writers independently with
[two-thread probe Tcl](probe.tcl), `BURST_BEATS=64`, xck26-sfvc784-2LV-c,
and a 4 ns clock. Input delays were fixed at zero for the comparison.

| Unplaced OOC | Reader old | Reader new | Writer old | Writer new |
| --- | ---: | ---: | ---: | ---: |
| CLB LUT | 372 | 369 | 382 | 377 |
| FF | 287 | 289 | 291 | 293 |
| Worst setup slack | +1.716 ns | +1.800 ns | +1.716 ns | +1.556 ns |

The old direct `cmd_addr/cmd_bytes → busy` path had +2.108 ns slack and
9/10 logic levels in reader/writer; the candidate reports **no direct path**.
The new `issue_left → busy` validation path is registered from the previous
command-capture edge. The writer's standalone worst slack worsened by
0.160 ns, so this probe does not establish overall timing improvement.
[Reader old](baseline_reader/cmd_to_busy.rpt),
[reader new](candidate_reader/cmd_to_busy.rpt),
[writer old](baseline_writer/cmd_to_busy.rpt), and
[writer new](candidate_writer/cmd_to_busy.rpt) are archived with full
worst-path and utilization reports.

The motivating [previous full-design post-route path](previous-route-critical-excerpt.rpt)
was −1.102 ns at 4 ns from grouped-attention FSM to reader `busy`, with
4.780 ns data delay, 69% routing, and 11 levels. The candidate has not had
full-design synthesis, placement, or routing; OOC path separation alone does
not prove 250 MHz closure. No bitstream or board run was made.

Candidate SHA-256: reader
`c4dcc36f2f0c86c94d970fc3d1aa1e6b3fe6309e74a30d5a1bbacf9f3f2b0a01`,
writer `691e5f51f2bc56408e983757b77a4081554fa42732b17033db028aaaf950ac70`,
AXI testbench `a9b16aa6fa87ca79aa67795df2fd47e8e83b2ab89983b85845d5525060621872`.
