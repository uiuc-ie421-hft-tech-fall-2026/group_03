# Reserved DDR access and measurement

Physical KV260 verification passes all 24 diagnostic commands. For transfers of
16769024 bytes, the single HP0 port sustains 1505.84 MB/s reads and 1347.34 MB/s
writes at 100 MHz. The full design closes timing with +4.864 ns setup slack and
+0.019 ns hold slack, using 3766 LUTs and 3603 FFs. Detailed measurements and
artifact/source hashes are in [the result record](results/ddr-2026-09-08.json).

`axi_read_stream.sv` and `axi_write_stream.sv` implement ordered AXI4 transfers
with 40-bit byte addresses and 128-bit data. Each command is nonempty, aligned
to 16 bytes, and a multiple of 16 bytes. Bursts split at 4 KiB boundaries. The
default geometry is 16 beats per burst with eight outstanding transactions.
Read data streams directly to a ready/valid consumer. Write address, payload,
and response progress independently; completion waits for the final B response.

The diagnostic `ddr_test_engine.sv` combines these channels into one master on
PS HP0 through SmartConnect. It rejects commands outside the board reservation
before issuing traffic. `boards/kv260/memory.json` and `model/layout.json`
generate both the PL bounds and the PS scratch addresses:

```bash
python3 -m tools.gen_board_spec
python3 -m tools.gen_board_spec --check
python3 -m tools.sim_axi
python3 -m tools.sim_axi --burst-beats 1 --outstanding 2
python3 -m tools.sim_axi --burst-beats 256 --outstanding 16
.venv/bin/python -m tools.sim_dot --control --checkpoint .cache/model/model.safetensors
```

The stream tests run 27 command cases at each geometry: page splits, full
40-bit address ordering, backpressure, response/ID/last errors, simultaneous
reads/writes, and fabric reset during transfers. The AXI-Lite integration test
adds pattern contents, canaries, checksums, corrupt data, reservation bounds,
busy rejection, argument latching, sticky completion and IRQ acknowledgement.

## Physical benchmark

Use the [control build and deployment commands](control-bringup.md), then:

```bash
python3 -m tools.kria_control test
python3 -m tools.kria_control ddr-test
```

`ddr-test` runs `ps/ddr_bench` as root and copies its JSON results to
`build/board/ddr-results.json`. The C program checks the live `no-map` reservation
and unmasked `/proc/iomem` before mapping scratch. It takes the same exclusive
UIO lock as the arithmetic application. All CPU DDR accesses are aligned volatile
32-bit loads/stores with barriers; DDR has no cached alias in Linux normal RAM.

For five sizes from 16 bytes through 16 MiB minus 8 KiB, the program writes a CPU
pattern and verifies it in PL, writes another pattern in PL and checks every word
on the CPU, compares a PL checksum with the CPU, and deliberately corrupts one
beat to test mismatch detection. Canaries surround each write. Every buffer and
canary stays in the generated scratch region. Invalid commands test rejection
below, across, and misaligned within the reservation.

Each JSON record reports cycles, beats, address stalls, data stalls, memory wait,
errors, mismatch count, and elapsed host time. MB/s is decimal, computed from
completed beats and PL cycles at the nominal clock. Host time includes MMIO and
interrupt overhead. For reads, `memory_wait` counts cycles with outstanding
transactions but no valid read data; for writes it counts completed payloads
awaiting a B response. These counters overlap and should not be summed as a
partition of elapsed time. They are DDR diagnostics, not inference benchmarks.

HP0 is AFIFM2; its read and write control registers at `0xfd380000` and
`0xfd380014` both read `0x000003b0` on this board. The low width bits select
128-bit transfers, matching the PL design. See AMD's
[AFIFM register reference](https://docs.amd.com/r/en-US/ug1087-zynq-ultrascale-registers/RDCTRL-AFIFM-Register)
and [HP-port traffic guidance](https://xilinx-wiki.atlassian.net/wiki/spaces/A/pages/688128001/Traffic).
No generated PS initialization script is executed at deployment.

The Tcl describes the SOM's four 8-Gbit, x16 DDR4 devices on its 64-bit bus and
enables high addressing. Its values follow Vivado's KV260 SOM preset. This makes
the high-DDR address segment available to SmartConnect; it does not reinitialize
the board's running DDR controller. The assigned segment must exactly match the
generated reservation base and size, or the build stops. Omitting the capacity
and high-address configuration initially caused an AXI decode error on the
first hardware read. The engine reported and completed that error correctly.

`boards/kv260/pl_clock.xdc` overrides the PS IP's calculated 96.969 MHz clock with
the measured physical 100 MHz. Packaging checks for a passing 10 ns timing report.
The master interface explicitly advertises its eight outstanding requests and
16-beat bursts so SmartConnect does not infer its default two-request capacity.

## DDR registers

Capability bit 2 advertises the diagnostic. IRQ-enable/status bit 2 is its sticky
completion source. The existing arithmetic ABI remains available.

| Offset | Meaning |
| --- | --- |
| `0x100` | Write operation: 1 pattern-check read, 2 pattern write, 3 checksum read; 0 invalid |
| `0x104` | Status: bit 0 busy, bit 1 done; bits 2/3/4 invalid-command/AXI/mismatch error |
| `0x108`, `0x10c` | Address low 32 bits and high 8 bits |
| `0x110`, `0x114` | Byte count and pattern seed |
| `0x118`, `0x11c` | Completed command cycles and transferred 128-bit beats |
| `0x120`, `0x124`, `0x128` | Address stalls, data stalls, memory/response wait cycles |
| `0x12c` | Number of mismatched 128-bit beats |
| `0x130` | Write bit 0 to acknowledge completion |
| `0x134` | XOR of all 32-bit words read |
| `0x138` | Upper 16 bits burst length, lower 16 bits outstanding capacity |

Pattern word `i` is `(seed + i) mod 2^32`, relative to the command start.
Arguments latch when a command is accepted. A start while busy returns SLVERR.
Acknowledgement clears done; the next command clears all results. Errors remain
visible until that next command. Invalid commands complete with zero counters.

There is no software abort for an outstanding AXI transaction. Reported response
errors are drained. Missing responses trigger the PS timeout; recover by resetting
the fabric and accelerator together through firmware reload. Do not reset only
the stream engine while the fabric still owns its requests.
