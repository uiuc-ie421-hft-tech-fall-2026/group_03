# AXI burst descriptor preparation

Base commit `2c37092`. Each reader/writer now registers a burst beat count
computed from remaining beats, `BURST_BEATS`, and the next 4 KiB boundary.
The AR/AW descriptor is valid only after this preparation edge, stays stable
while the address channel stalls or outstanding slots are full, and is
consumed on handshake. Address and remaining-count registers then update from
the **registered** count. This puts the burst minimum and 40-bit address
increment on different clock edges. Read data, write data, responses, sticky
errors, command validation, counters, and reset protocol are unchanged.

The queue can prepare the next descriptor on the clock after an address
handshake, so there is one initial preparation cycle and one gap between
accepted AR/AW bursts when the fabric is continuously ready. At the production
64-beat setting, this still supports a 128-bit data beat every cycle. The
same 512-beat, no-stall AXI testbench run against old and new RTL measured:

| 64-beat bursts, 8 outstanding | Baseline cycles | Candidate cycles | Data beats |
| --- | ---: | ---: | ---: |
| Reader | 513 | 514 | 512 |
| Writer | 514 | 515 | 512 |

Both had zero address stalls. This is one startup clock, with no observed
steady-state loss for production-size bursts. For `BURST_BEATS=1`, the
architecture intentionally caps issue rate at one address every two clocks;
the candidate's 512-beat read/write cases took 1,025/1,026 clocks. That
parameter setting has a throughput cost and is not the production setting.

Bounded XSim checks passed:

| Test | Result |
| --- | --- |
| `tools.sim_axi --burst-beats 16` | 27 reader/writer commands, 8/8 peak outstanding |
| `tools.sim_axi --burst-beats 64` | 27 commands, 8/8 peak outstanding and above throughput profile |
| `tools.sim_axi --burst-beats 256 --outstanding 2` | 27 commands, 2/2 peak outstanding, maximal 4 KiB bursts |
| `tools.sim_axi --burst-beats 1 --outstanding 2` | 27 commands, 2/2 peak outstanding, quantified throughput cost |
| `tools.sim_vector_dma --quick --no-reference` | 47 vector-DMA commands with synthetic model-width vectors, canaries, bounds, faults, reset; pass |

The AXI testbench checks maximal legal burst length at each address, exact
4 KiB splits and tails, stable AR/AW/W payload under stalls, full ordered
read/write data, response faults, invalid commands, and in-flight reset.
The baseline throughput comparison used the **same candidate testbench** with
old RTL files from `2c37092`. [Vector-DMA case metadata](vector-dma-cases.json)
is archived; test source hashes are below.

Vivado 2025.2 synthesized old and new 64-beat modules independently with
[two-thread probe Tcl](probe.tcl), xck26-sfvc784-2LV-c, and 4 ns clock.

| OOC per module | Reader old | Reader new | Writer old | Writer new |
| --- | ---: | ---: | ---: | ---: |
| CLB LUT | 333 | 372 | 342 | 382 |
| FF | 277 | 287 | 281 | 291 |
| Worst unplaced slack | +0.408 ns | +1.716 ns | +0.432 ns | +1.716 ns |
| Worst path into issue address | +0.408 ns | +2.640 ns | +0.432 ns | +2.640 ns |

The reader/writer issue-address paths now begin at `prepared_beats` instead
of `issue_left`, and their reported logic depth drops from 13 to 7 levels.
The new standalone worst path is `issue_left` to `prepared_beats`, with six
levels. Both modules use zero DSPs and zero BRAMs. Reports:
[reader old](baseline_reader/issue_addr_paths.rpt),
[reader new](candidate_reader/issue_addr_paths.rpt),
[writer old](baseline_writer/issue_addr_paths.rpt), and
[writer new](candidate_writer/issue_addr_paths.rpt); each folder also contains
full path, timing, and utilization reports.

The triggering **post-place physopt** full-design checkpoint, not final
route, showed −1.025 ns on vector reader `issue_left[12]` to
`issue_addr[38]`, 4.664 ns data delay, 13 levels. The writer family was
−1.017 ns. [Critical-path excerpt](placed-critical-excerpt.rpt) and
[source-family list](placed-source-families.tsv) record this context. Other
clock-limiting paths remain; isolated unplaced improvement is not proof of
250 MHz full-design closure. No full candidate build, route, bitstream, or
board run was made.

Candidate SHA-256: reader
`cb3712780f2a62d1ce8429fff207b07be61191ff686e1e9cf177d75d2ab54e48`,
writer `9621e22a72df2b65a033b119f0bc4f04a24e762bc18f0786d8df075cf39857c3`,
AXI testbench `99001eb5a55033078b403186485f2a0dca77a65d1b68225bd3b9e12ec282b449`.
