# RC6 FP32 add ordering comparison

The candidate changes only `fp32_order_add` in `rtl/bitnet_fp32_pkg.sv`.
Each operand's effective exponent is 1 when its encoded exponent is zero and
otherwise equals the encoded exponent. Two 9-bit differences and their
distance clamps are formed in parallel. Effective exponents are in 1..255,
so their difference is in -254..254 and the high bit of the 9-bit difference
identifies a negative result. It selects the corresponding positive distance.
When the effective exponents tie, both distances are zero, including a
subnormal versus exponent-1 tie. The original 31-bit magnitude ordering still
selects major/minor operand metadata and the original special-value branches
are intact.

XSim compiled the original package from commit `850b3eb` under a separate
package name. It compared every bit of the packed ordered output for all
256² exponent pairs, four sign pairs, four fraction-order patterns (including
zero, infinities and NaNs), plus 4096 seeded random operand pairs:
**1,052,672 comparisons passed**. Run with `tests/run_order_add_equiv.sh`.

Vivado 2025.2 routed registered input/output wrappers at 4.000 ns on
`xck26-sfvc784-2LV-c`, with two threads. The second wrapper places a six-way
registered operand mux before `fp32_order_add`, as in the QK accumulator.
The baseline package SHA-256 was
`f9131cabde699ce4ede41e34ff0180c005fe4f3477f1251c16d662ed871c7cf0`;
the candidate was
`e1a93ce74f401810009ea17a252ced3b4ae84e67027562d4127d2519e188557d`.
Run with `scripts/run_order_add_probe.sh`.

| Registered wrapper | Source | Setup slack | Worst data path | CLB LUTs | CLB registers |
| --- | --- | ---: | ---: | ---: | ---: |
| Direct | Baseline | +0.964 ns | 3.031 ns | 131 | 162 |
| Direct | Candidate | +1.292 ns | 2.542 ns | 124 | 162 |
| Six-way mux | Baseline | +0.576 ns | 3.418 ns | 176 | 325 |
| Six-way mux | Candidate | +0.900 ns | 3.096 ns | 193 | 325 |

The six-way mux baseline worst path ended at `ordered.distance[0]`; the
candidate worst path ended at `ordered.exponent[6]`. These are isolated routed
measurements, so combined-design placement may change the result. The original
package and all four Vivado logs and timing, path, and utilization reports are
archived alongside this note.
