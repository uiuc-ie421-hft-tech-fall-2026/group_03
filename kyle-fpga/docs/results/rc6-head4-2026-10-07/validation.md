# RC6 fourth head lane: bounded validation

Vivado Simulator 2025.2 was used on 2026-10-07. These checks exercised the
four-way partition controller, HP3 arbitration, and unchanged ternary arithmetic
after the DSP mapping hint changed. They did not synthesize, route, or measure
200 MHz timing.

| Check | Result |
| --- | --- |
| `lm_head_partition_multiport_tb`, `PORTS=4` | PASS: 45 commands, including small partitions, reset, invalid descriptors, and maximum row-count partition with stub children; completed at 5891 ns. |
| `ternary_dot_tb` | PASS: 39 scalar-reference packets, 3857 beats, 5188 cycles, plus 16 pipeline-age resets and fresh-packet recovery. No checkpoint rows. |
| `tools/run_head4_ownership.py` | PASS: HP3 head, four-port projection, and attention arbitration. Checks AR/AW/W routing and read/write response gating. |
| Full `bitnet_control` elaboration | PASS for default parameters and for `MVM_PORTS=4, SHARED_QUANT=1`, with `lm_head_parallel_dma(PORTS=4)` elaborated. |

SHA-256 of the sources and generated vectors used for the partition and ternary
checks (paths relative to the repository unless noted):

| File | SHA-256 |
| --- | --- |
| `rtl/lm_head_partition_controller.sv` | `6c561763ff406ab041788416a28f79d4d288ee4a9a663e4409a284ad8facf8b9` |
| `tests/lm_head_partition_multiport_tb.sv` | `585d08a68100964dbfa80b700304768c4860e987a96ba2f41fa718f52d65f6ec` |
| `rtl/ternary_dot.sv` | `1bbe9b217d8f34b9421bef67ed4cfe493959d2c22f8e21c34008e7b0df492330` |
| `tests/ternary_dot_tb.sv` | `47a9d5c5f0b1f9f4059086626de3ecbb3c982754b007de8f212252bb8ee609fc` |
| `tools/dot_vectors.py` | `a1584ebf0d407084dde05ffc45ddb6b33928511bbc4c4942a38adb88932f9931` |
| Generated `dot_beats.hex` | `c13844f79ec11f4457162fb82e4dfa5a2cdd9fcf1a0f2d1ea9a7bfb2f4057e9d` |
| Generated `dot_expected.hex` | `ba227cb9db2114d6d3ec80cf40785f2cf9702ea4beae425f4b293746f9556d36` |

The arithmetic vector generator used seed 260. The output vectors were generated
without a model checkpoint. The reusable HP3 test is in
`tests/head4_ownership_tb.sv`; its runner compiles the control project's source
list in an isolated temporary directory and adds the bandwidth monitor if the
source list has not yet been updated.

Passive monitor integration: bounded HDL test covers stalls, concurrent AR/RLAST,
window reset/freeze, invalid traffic and overflow. `tools/run_bandwidth_mmio.py`
passed against the actual controller, checking capability/magic, all four
read ports, HP3 writes and HP0 address stall through MMIO. Seven host transport
and reporting tests pass, including RC5 compatibility and counter conservation.
These are protocol/measurement checks; physical RC6 inference remains untested.
