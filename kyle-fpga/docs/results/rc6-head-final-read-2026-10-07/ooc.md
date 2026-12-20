# Standalone finalizer timing comparison

The [two-thread probe](../../../tools/probe_lm_head_final_read.tcl) synthesized `lm_head_stream_dot` out of context for `xck26-sfvc784-2LV-c` at 4 ns, sequentially for base `0c4b128` and candidate `b8bf7c8` RTL. Both Vivado runs exited 0. This is **unplaced synthesis**, not the full design's routed timing.

| Measure | Base | Registered-read candidate |
| --- | ---: | ---: |
| Total CLB LUTs | 5,455 | 5,470 |
| LUTs as distributed RAM | 1,344 | 1,344 |
| CLB FFs | 3,133 | 3,119 |
| BRAM tiles | 0 | 0 |
| DSPs | 15 | 15 |
| Overall setup WNS at 4 ns | +0.936 ns | +0.987 ns |
| `final_column` → pair stage, data delay | 2.309 ns | 1.660 ns |
| `final_column` → pair stage, setup slack | +1.684 ns | +1.908 ns |
| RAM output → pair stage, data delay | 2.099 ns | 1.186 ns |
| RAM output → pair stage, setup slack | +1.894 ns | +2.228 ns |

The base column path ends at `pairs_reg[0]/DSP_OUTPUT_INST/ALU_OUT[26]` and includes `DSP_ALU`; the candidate column path ends at registered `pairs_reg[1]/DSP_C_DATA_INST/C[33]` with no ALU in the same cycle. The candidate's RAM-output path ends at registered `pairs_reg[0]/DSP_A_B_DATA_INST/A[0]`. Vivado absorbed `final_operand` into DSP input registers, so the separate `final_operand_reg` name count is zero. These endpoints establish the intended clock boundary without requiring a bank-memory remap. Both variants infer 672 `RAM32X1D` plus 1,344 `RAMD32` primitives, 1,344 distributed-RAM LUTs, and no BRAM. The overall worst OOC path is elsewhere in the accumulator update logic, and its setup slack improves only 0.051 ns. Routed head timing remains to be measured in the combined build.

Archived [base](ooc/baseline/mapping.txt) and [candidate](ooc/candidate/mapping.txt) primitive inventories accompany each variant's `utilization.rpt`, `timing.rpt`, `column-to-pairs.rpt`, and `ram-output-to-pairs.rpt` under `ooc/`. Probe script SHA-256: `6e1bb095433baa946597cf41aba5659aac2fa46bbd4ffbb2ff0b8d02958524cc`.
