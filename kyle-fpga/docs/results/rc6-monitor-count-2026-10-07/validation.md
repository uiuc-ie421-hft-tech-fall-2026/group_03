# RC6 passive monitor outstanding-count width candidate

Base: `e70afcd` on `performance-rc6-monitor-timing`. The prior placed probe
reported its worst path from reset to `bandwidth/outstanding[3][31]` at
−1.133 ns, with 17 logic levels and four CARRY8 cells. This candidate changes
only the monitor's **internal** outstanding read-burst count from 32 to 8 bits.
The exposed 32-bit counters, MMIO contract, window reset/freeze behavior,
protocol flags, and AXI traffic remain unchanged.

The production readers all instantiate `axi_read_stream`, whose default
`OUTSTANDING` is 8. The diagnostic `ddr_test_engine` also defaults to 8 and
the top does not override it. The shared quantization preparation reader is
serialized ahead of its matrix lane reader on HP0. Physical-port ownership
muxes select one producer at a time. Thus 255 outstanding bursts exceeds the
configured per-port limit; a 256th unpaired AR still saturates and raises both
overflow and protocol-invalid flags.

Bounded checks on this candidate:

- `tests/run_axi_bandwidth_monitor.sh`: passed with Icarus Verilog 12.0.
  Includes paired AR/RLAST at zero and 255, the 254→255 transition, saturation
  on the next AR, 32-bit counter overflow, and window reset/freeze.
- `python3 tools/run_bandwidth_mmio.py`: passed in XSim. Checks physical HP
  handshakes and top-level capability, magic, counters, flags, and freeze.
- `git diff --check`: passed.

No synthesis, place, board run, or timing improvement is claimed for this
candidate. The parent RC6 effort owns the next placement probe.
