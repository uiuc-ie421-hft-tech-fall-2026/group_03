# QK query capture register

Base: `fb87cc4`. Prior full-chip final timing in `.cache/rc6-axi-validate-worktree/build/control/timing.rpt` (SHA-256 `1099dbedd1e794085ed249a4975bdc9094beb364fe8723a889041f92261418a3`) reported WNS −0.829 ns on the grouped-attention FSM to head-0 QK query write-enable path, with 4.418 ns data delay dominated by routing. This branch has no full-chip timing result.

Each accepted LOAD_Q beat now captures the 128-bit data and four-bit beat number, then writes the query slice on the following clock when `q_capture_valid` is set. The input handshake, beat count, marker checks, and LOAD_Q→LOAD_K transition remain on their original cycles. The final query write overlaps the first LOAD_K cycle, far before ISSUE; reset clears the capture valid bit. No arithmetic or score ordering changed.

| Bounded validation | Result |
| --- | --- |
| `tools/sim_attention_qk.py --max-tokens 32 --no-reference` | PASS, 20 exact QK commands, 176 scores, four invalid descriptors, 16 query beats per valid command, random stalls, continuous 16-beat query/reset recovery sequence, and output backpressure |
| `tools/sim_grouped_attention.py --quick` | PASS, 15 exact grouped-attention commands each at HEADS=2 and 4, maximum 32 tokens |
| `tools/sim_grouped_modes.py --fixture-root .` on quick fixtures | PASS, 45 arithmetic and 77 DMA commands each at HEADS=2 and 4, including single and grouped modes, maximum 32 tokens |

Two sequential, two-thread standalone OOC synthesis runs used a 4.000 ns clock and `tools/probe_qk_query.tcl`. Full utilization, timing, critical, and targeted query-CE reports are archived in `ooc/`.

| Standalone QK | Base | Candidate |
| --- | ---: | ---: |
| LUT | 3046 | 3020 |
| FF | 3241 | 3376 |
| BRAM / DSP | 0 / 1 | 0 / 1 |
| Worst overall slack | +0.175 ns | +0.170 ns |
| Worst query CE path | `beat_reg[2]` → `query_reg[0]/CE` | `q_capture_beat_reg[1]` → `query_reg[0]/CE` |
| Query CE data delay | 1.163 ns, 2 levels | 0.864 ns, 1 level |
| Query CE slack | +2.711 ns | +3.010 ns |

The overall OOC worst path remains the unrelated `sum_partial`→`sum_round` family. The target query enable now starts inside QK after the capture register, and its standalone estimated delay drops 0.299 ns. OOC synthesis has no full-chip placement, congestion, or clock-tree context; this does not prove a routed 250 MHz result.

SHA-256: base `attention_qk_engine.sv` `c84c715ac760f6c5f5e839d3288ac220b83c11630a75eed3abd2b4abdbae5430`; tested candidate `attention_qk_engine.sv` `41e2428bb8f24fe4dd0c291792e80e239d79a7b823ae19eab9dee6cbe6abae36`; `sim_attention_qk.py` `7761b682354b56f8fd89b921a336ce1b59787b1fc6a6f71d87e36c741a1d22de`; `probe_qk_query.tcl` `fcee8e9deefd0552c3b5c6d4cb295b9da2510e567a7f5ce2b6551911bbead572`; existing `attention_qk_tb.sv` `4ff1905473cdc9a7fc9c17acbd2a276491ffc03333dbfbd7d81d0f383c1902b8`.
