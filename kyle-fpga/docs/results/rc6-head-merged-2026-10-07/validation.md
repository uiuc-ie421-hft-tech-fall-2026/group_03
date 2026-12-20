# Merged ping-pong LM-head accumulator

Each lane and column parity now uses one 16×42-bit distributed RAM for two
rows. The update port reads and writes the same `{write_bank,bin}` address;
the second, read-only port serves `{final_bank,column}`. This retains the
accepted one-beat-per-clock accumulation, including repeated same-bin and
opposite-sign updates. The completed bank and its valid bits remain stable
while the next row accumulates in the other half of the RAM. The serialized
pair, half, column, fold, and BF16 round order is identical to the parked
ping-pong prototype. RAM data has no reset; per-bank valid bits gate
unwritten bins and are cleared at command start and the first product of a
reused bank.

Bounded exact tests passed on this final RTL:

| Check | Result |
| --- | --- |
| `tools.sim_lm_head_engine --reference-root /home/kyle/fpga_transformer` | 25 commands, including 5 model-vector cases and 80 exact logit rows |
| `tools.sim_lm_head_dma --reference-root /home/kyle/fpga_transformer` | 42 commands, including 5 model-vector cases, exact logits/argmax, AXI faults and reset; at most 19 rows per command |
| `tools.sim_lm_head_stream` | Two three-row commands: continuous bank 0→1→0 reuse with a zero middle row, then held final beat under blocked output; assertions check bank separation/swap and finalizer presentation within 60 clocks |

The [engine](engine-results.json) and [DMA](dma-results.json) receipts contain
source and fixture hashes. The stream runner exited with its expected `PASS`.

A two-thread, out-of-context synthesis at a 5 ns constraint inferred 16
dual-read 16×42 RAMs (1,344 LUTRAM LUTs), half the parked prototype's LUTRAM.
It completed with no synthesis warnings or errors. The `use_dsp` attribute
is present on all 16 update results, but Vivado kept their additions in LUT
logic; the measured count is 15 DSPs, not an assumed 31. The worst *unplaced*
setup slack is +1.873 ns, on the shared rounder's magnitude-selection path.
This is not full-design routed timing.

| Resource per head | Supplied current baseline | Parked two-array banks | Merged RAM |
| --- | ---: | ---: | ---: |
| LUTs | 6,401 | 10,152 | 6,636 |
| FFs | 5,845 | 3,038 | 3,051 |
| DSPs | 94 | 15 | 15 |
| Distributed-RAM LUTs | — | 2,688 | 1,344 |

Against the supplied baseline, the merged variant changes **+235 LUTs,
−2,794 FFs, and −79 DSPs per head**. Four-head direct extrapolation is
+940 LUTs, −11,176 FFs, and −316 DSPs. This is a plausible resource-fit
candidate, but full integration, placement, routing, and congestion remain
unmeasured. [Utilization](utilization.rpt), [timing](timing.rpt),
[paths](paths.rpt), [console](probe-console.log), and [probe Tcl](probe.tcl)
are archived.

Base commit: `6275992`; prior accumulator RTL SHA-256:
`f9e70a9e978eacb000f788fc3764c231add8f151188026e72f4c4e4c4437557b`.
Merged accumulator RTL SHA-256:
`43f22553e8eb4d12926df94521b2eb941ac6eb3a34cffda11a23dcc5d3fd8e8e`.

No full-design synthesis, implementation, bitstream, or board run was made.
