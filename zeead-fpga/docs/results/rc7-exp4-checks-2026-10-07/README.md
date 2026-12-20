# RC7 four-exponential softmax bounded checks

These archived receipts cover the committed RC7 four-engine softmax change at `51ede087cd497dbb31d151d5d644608a9e619d78` (branch `performance-rc7-exp4`). All four receipts report `passed: true`. Their recorded source hashes match the current worktree sources: 11/11 for the short softmax run, 8/8 for the stage comparison, and 20/20 for each grouped-attention run. This confirms the archived evidence corresponds to the checked-in source snapshot; it does not independently rerun the simulations.

## Commands and scope

The runner entry-point commands are:

```sh
.venv/bin/python -m tools.sim_softmax_short
.venv/bin/python -m tools.sim_softmax_stage
.venv/bin/python -m tools.sim_grouped_attention --quick
```

`sim_softmax_short.py` runs Vivado `xvlog`, `xelab softmax_row_tb -s softmax_short_sim`, and `xsim softmax_short_sim -runall` with 27 cases and 317 outputs. Every row is at most 32 score tokens. It checks equal and random rows, mixed exponential latency, numeric edge cases, marker faults, nonfinite inputs, output stalls, reset, and invalid descriptors against the host contract.

`sim_softmax_stage.py` recompiles the stage test with the parent baseline RTL fetched from `52e7748:rtl/softmax_row_engine.sv` and renamed as a separate module. It invokes `xvlog` on the current candidate and that baseline, then `xelab softmax_stage_tb -s softmax_stage_sim` and `xsim softmax_stage_sim -runall` for the same 27 rows / 317 outputs. The test has no output stalls and measures cycles after the final input beat while requiring exact baseline, candidate, and host probability equality. The original baseline source has SHA-256 `5d3f89862e18bc8f9c7e771fb0352d5171ab200f15390a445371455afb132b65`, matching the receipt's embedded-baseline hash. The archived copy is module-renamed for coexistence in the testbench and hashes to `9a9e3abbeaf3a869a169348b53e5037eaa051f0bd4f680965e034d389a4b78dd`.

`sim_grouped_attention.py --quick` compiles and runs its bounded synthetic grouped-attention fixture twice, with `HEADS=2` and `HEADS=4`. Each run passes 15 commands, with at most 32 context tokens, including synthetic, causal, marker-error, and nonfinite cases. The receipts are separate because the runner loops over both head counts.

## Matched grouped-attention comparison

The archived RC6 order-final and RC7 exp4 grouped-attention receipts use identical fixture hashes and records for both head counts. Their source manifests also match except for `rtl/softmax_row_engine.sv`. `grouped-comparison.json` records both original receipt hashes, all 15 per-case cycle counts and ratios, the shared source hashes, and the verified fixture/record identity. These bounded quick fixtures include no 8-token context case.

| 32-token case | RC6 order-final | RC7 exp4 | Change |
|---|---:|---:|---:|
| Synthetic, 2 heads | 20,557 cycles | 12,934 cycles | 37.1% lower; 1.589× speedup |
| Synthetic, 4 heads | 32,929 cycles | 17,790 cycles | 46.0% lower; 1.851× speedup |
| Causal at position 0, 2 heads | 10,798 cycles | 10,892 cycles | 0.9% higher; slight regression |
| Causal at position 0, 4 heads | 13,505 cycles | 13,644 cycles | 1.0% higher; slight regression |

Q/K/V beat counts and probability/output counts match case by case. The dense synthetic gain and flat causal result are complete grouped-attention timings; they do not isolate QK, weighted-V, softmax, or control time. These results remain bounded simulation evidence, not long-context or board validation.

## Stage cycle comparison

All values are cycles from the archived no-stall stage comparison. They measure row-stage latency only, after the last input beat.

| Row kind / tokens | Parent baseline `52e7748` | RC7 four-engine | Change |
|---|---:|---:|---:|
| Random / 16 | 2,957 | 1,138 | −1,819 (61.5% lower, 2.60× faster) |
| Random / 32 | 5,917 | 2,122 | −3,795 (64.1% lower, 2.79× faster) |
| Mixed exponential latency / 8 | 1,006 | 646 | −360 (35.8% lower, 1.56× faster) |
| Equal / 32 | 1,050 | 1,082 | +32 (3.0% higher, +1 cycle/token) |

The equal-input case is a small measured regression; the other listed cases improve. These are bounded simulation results, not timing or resource closure. No physical implementation, board validation, long-context run, or full chatbot acceptance is established by this archive.

## Synthesis-only area probe

After the active full build reaches a terminal state, run the following sequentially (one Vivado process at a time):

```sh
vivado -mode batch -source scripts/probe_softmax_exp4.tcl -tclargs baseline
vivado -mode batch -source scripts/probe_softmax_exp4.tcl -tclargs candidate
```

The script independently synthesizes the archived parent RTL from `52e7748` and the RC7 candidate with the same FP packages, FMA, exponential, and divider sources. It uses two synthesis threads, part `xck26-sfvc784-2LV-c`, and a 4.081632653 ns (245 MHz) reporting clock. Each invocation writes flat and hierarchical utilization reports, a timing summary, constrained register-to-register paths, a synthesis checkpoint, and a JSON receipt under `build/softmax-exp4-probe/{baseline,candidate}/`. The result parser uses the flat utilization report and reports BRAM36-equivalent capacity as `RAMB36 + RAMB18 / 2.0`. It performs synthesis only: no placement or routing. The unplaced timing report is diagnostic and does not establish timing acceptance or board timing closure.
