# Ping-pong LM-head accumulator prototype: exact, but LUT-heavy

The prototype keeps the eight-lane product and indexed even/odd accumulation
order. Two physical accumulator banks let the current row accept one 128-bit
beat per clock while the completed row passes through a serialized exact
tree. Each finalizer column uses the original signed 42-bit lane values, four
43-bit pair sums, two 44-bit half sums, and one 45-bit column sum, in that
order. Ten columns take 30 clocks, followed by the unchanged ten-column fold
and BF16 round. The bank switches only after the last pipelined product
writes. On the next edge the finalizer reads that completed bank and the next
row's first product clears/updates only the other bank. RAM data is never
reset; per-bank valid bits gate unwritten bins and reset on command/reuse.

The bounded exact tests pass on the final RTL:

| Check | Result |
| --- | --- |
| `tools.sim_lm_head_engine --reference-root /home/kyle/fpga_transformer` | 25 commands, including 5 sampled model commands and 80 exact logit rows |
| `tools.sim_lm_head_dma --reference-root /home/kyle/fpga_transformer` | 42 commands, including 5 sampled model commands, exact logits/argmax and AXI faults; at most 19 rows per command |
| `tools.sim_lm_head_stream` | Two three-row commands: uninterrupted one-beat-per-clock boundaries, zero middle row, bank 0→1→0 reuse, command reuse, and held final beat under output backpressure |

The stream test also asserts the first-product bank, completed-bank capture,
opposite finalizer/write banks, finalizer availability at every last product,
and result presentation within 60 clocks of the last product. The
[engine](engine-results.json) and [DMA](dma-results.json) receipts include
source and fixture hashes.

The first synthesis probe mapped nested 5-entry arrays to registers despite
`ram_style`, giving 8,527 LUTs, 9,764 FFs, and 15 DSPs. One focused repair
changed each lane's bank into a separately inferred 8×42 asynchronous-read,
synchronous-write array. The final two-thread, out-of-context probe reports
32 distributed arrays, mapped to 2,688 LUTRAM LUTs. Vivado selected
dual-port `RAM16X1D`: the explicit write index and muxed read address remain
separate in the RTL, even though the active bank selects the update index.
The update additions also mapped into LUT fabric after the accumulator
register's `use_dsp` hint was removed. These choices explain much of the LUT
increase. The probe completed with no synthesis warnings or errors. Its 5 ns
unplaced timing estimate has +1.638 ns
worst slack, on `shifted_bin` through the accumulator read/add/write path to
a RAM write-data pin. This is not routed full-design timing.

| Resource per head | Supplied current baseline | Ping-pong probe | Change |
| --- | ---: | ---: | ---: |
| LUTs | 6,401 | 10,152 | +3,751 |
| FFs | 5,845 | 3,038 | −2,807 |
| DSPs | 94 | 15 | −79 |
| Distributed-RAM LUTs | — | 2,688 | — |

Four copies would add approximately 15,004 LUTs. The active placed design
uses 102,165 of 117,120 LUTs, so direct extrapolation reaches 117,169, even
before integration overhead. **This candidate should be parked rather than
integrated for a full build.** It demonstrates exact II=1 serialization and
large DSP relief, but misses the needed LUT-area goal. The previous unplaced
baseline slack was +1.873 ns; no route or board result exists for this
prototype. [Utilization](utilization.rpt), [timing](timing.rpt),
[paths](paths.rpt), [console](probe-console.log), and the [probe script](probe.tcl)
are archived for review.

Base commit: `4ce5d7c`. Baseline `rtl/lm_head_stream_dot.sv` SHA-256:
`d5b5ddc4200e788efffcd150dc9d258a409a9a8626e0534ef761376e6b408176`.
Final prototype SHA-256:
`f9e70a9e978eacb000f788fc3764c231add8f151188026e72f4c4e4c4437557b`.

No full-design synthesis, implementation, bitstream, or board test was run.
