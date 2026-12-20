# RC6 passive-monitor input sampling candidate

Base: `679641e` on the isolated `rc6-bank-valid-worktree`. The preceding placed
probe identified a path from upstream reset and ARVALID logic into the
monitor's outstanding counter. This change registers the physical HP
handshakes, backpressure, AR stall, and `start`/`active` window controls
together before counter arithmetic. It leaves the 8-bit internal outstanding
count, all exposed 32-bit counters, MMIO addresses, and AXI behavior intact.

Each input cycle is accounted one clock after it is sampled. A coincident
`start` and `active` clears the window and discards that cycle's traffic, as
before. The first subsequent active cycle and the last active cycle are both
counted. Final counts settle at the first clock that samples `active=0`;
an undrained-burst invalid flag settles at the following clock. Thus the full
snapshot is stable within two clocks of the window closing. The AXI-Lite
post-completion read path allows this settling, and the top-level test covers
the earliest normal read of the invalid flag.

Bounded verification on this candidate:

- `tests/run_axi_bandwidth_monitor.sh` passed with Icarus Verilog 12.0. It
  checks start/active overlap, first and last beats, the five-cycle window,
  reset/freeze, simultaneous AR/RLAST at zero and 255, 8-bit burst saturation,
  32-bit counter saturation, and delayed invalid-drain detection.
- `python3 tools/run_bandwidth_mmio.py` passed in XSim. It checks physical
  HP0–HP3 events, delayed final count, frozen MMIO values, and post-completion
  invalid flag visibility.
- `python3 -m unittest tests.test_token_transport
  tests.test_generation_bandwidth_report` passed: seven host tests.
- `git diff --check` passed.

This receipt does not claim synthesis, placement, board correctness, or a
timing gain. The parent RC6 effort owns the next full build and measurement.
