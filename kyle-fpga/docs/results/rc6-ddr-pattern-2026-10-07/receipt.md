# Registered DDR diagnostic pattern candidate

Base `ded5a6e086373874add38c85e97cbcb0907a1e4f`. The diagnostic now captures four 32-bit pattern words (`seed + lane`) with a command and advances each by four only on an accepted read or write beat. `word_index` remains for write-last and beat count. The pattern and mismatch comparison are stable during AXI stalls. No command state or AXI scheduling stage changed.

## Bounded verification

- `.venv/bin/python -m tools.sim_dot --control --ddr-only`: **PASS**. Control-register DDR tests cover deterministic address/data stalls, a 512-beat write/read/checksum, 32-bit wrap, a mismatch in the final beat, the legal final DDR address, invalid commands with no bus activity, and reset followed by reuse. The runner's `build/control_sim/results.json` contains the full source manifest. This mode stops before MVM, vector, attention, head, and generation tests.
- Baseline and candidate DDR RTL, under the same final testbench, each **PASS**. The 18 command `(op, beats, cycles)` lines are identical, SHA-256 `57a40d0c486e59e52af5836e9a2d223669debbdcd736b72e1d8409e18a9038aa`; representative 512-beat write is 1011 cycles, 512-beat pattern check 769, two-beat wrap write 14, two-beat check 8. This is identical measured command cadence in the deterministic AXI model, not a board throughput claim.
- The full control simulation stops later at `MVM invalid dimensions not reported`, testbench line 409, time 67900 ns **on both unchanged baseline DDR RTL and this candidate**. DDR diagnostics complete before that assertion. No MVM RTL or oracle was changed here.

## Standalone 4 ns out-of-context synthesis

`vivado -mode batch -source tools/probe_ddr_pattern.tcl -tclargs baseline|candidate SOURCE` synthesized `ddr_test_engine` with two threads. Reports are under `build/ddr_pattern_probe/{baseline,candidate}/`. These are **synthesized, unplaced** estimates, and cannot establish full-system timing closure. The actual motivating full-system post-place path was seed → mismatch CE, −0.567 ns in `docs/results/rc6-address-bf16-2026-10-07/postphys-probe/critical.rpt`.

| Metric | Baseline | Candidate |
|---|---:|---:|
| Worst standalone slack | +1.095 ns | +1.262 ns |
| Worst mismatch CE slack | +1.095 ns, word_index → mismatches CE | +1.954 ns, operation → mismatches CE |
| LUT | 1133 | 1172 |
| FF | 919 | 1015 |
| CARRY8 | 115 | 127 |
| BRAM / DSP | 0 / 0 | 0 / 0 |

The candidate's overall standalone worst path is writer `issue_left` → `prepared_beats`, outside this change. The targeted mismatch path improves 0.859 ns in the standalone estimate. The registered pattern costs 39 LUT, 96 FF, and 12 CARRY8 in this module. No full synthesis, placement, routing, or board test was run for this candidate.

## Source hashes

| Source | SHA-256 |
|---|---|
| Base `rtl/ddr_test_engine.sv` | `bb0c92247a199bd694806f953473b5b6f156dbc9ce77c02625f16e0cafb57b43` |
| Candidate `rtl/ddr_test_engine.sv` | `2de544c0aae4cc5b4ee04320b4eb7977d23864f6aa0133c3766842de63d32754` |
| `tests/bitnet_control_tb.sv` | `76de1db791c0d98690c8d5110010aa64ae79a808e5c1f8284df6df5844884905` |
| `tools/sim_dot.py` | `0bd760d35823a19a2fdf1d3f2cde93b8993e400705e4f7980364a29479192a7b` |
| `tools/probe_ddr_pattern.tcl` | `9a003805f7fbeabcaf44388836a4ac6963f7751d1507811a790e5895dbeacee0` |
