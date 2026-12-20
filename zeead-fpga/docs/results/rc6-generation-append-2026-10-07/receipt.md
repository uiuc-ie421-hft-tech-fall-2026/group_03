# Registered generation append write candidate

Base `20b7f11dc679d74bb4146cfcd14482da36eb2f05`. The controller now captures an accepted external append's 13-bit address, 17-bit token and valid bit, then writes token BRAM on the following clock. Append acceptance and `append_position` still advance on the original edge. Reset cancels pending validity; address and data registers do not need reset. A clear command may overlap the pending commit but then clears the token cursors. External appends and generated-token pushes are muxed into one indexed token RAM write port.

The pending append commits on the edge that can accept a subsequent start command. `READ_TOKEN` is entered on that edge and performs its synchronous RAM read on the next edge, so the final prompt token is available. The testbench asserts that a pending external write and generated push never overlap in reachable operation. `append_ready` retains its live busy/fault/output exclusion checks; no availability state was captured.

## Bounded verification

`/home/kyle/fpga_transformer/.venv/bin/python -m tools.sim_generation --quick` **PASS**: 23 commands with `CONTEXT=32`, mocked decoder/head children, 8 consecutive one-per-clock appends followed by an immediate start, pending-write reset cancellation (sentinel RAM check), generated-token push, clear/fault/reuse, output stalls, and full 32-token capacity. `build/generation_sim_quick/results.json` records the source hashes and scope. This is scheduling and token-order validation, not model arithmetic or DMA verification.

The unchanged base RTL was also elaborated with the same updated 32-token testbench (`PIPELINED_APPEND=0`, because the base lacks the new internal append-valid register; no candidate-only sentinel plusarg). Baseline and candidate both **PASS 23 commands and finish at 11730 ns**. The candidate enabled the pending-write sentinel and no-overlap assertions. The matching total deterministic test duration supports unchanged external scheduler cadence; no per-command physical latency measurement was made.

## Full-depth RAM inference and timing scope

The motivating full-system routed path was layer sequence state through matvec busy and generation append availability to token BRAM enable, −0.654 ns. An initial combined full synthesis with two separate indexed token writes reported `Synth 8-6849` (block RAM style infeasible) and mapped token storage into fabric, with core LUT rising from 91,460 to 94,887 and BRAM falling from 136 to 134. That build was stopped. The focused repair above gives synthesis one explicit write port.

After root confirmed that build stopped, one two-thread, 4 ns standalone OOC synthesis at `CONTEXT=4096` ran via `tools/probe_generation_append.tcl`. Vivado reports `tokens_reg` as **4K×17 in 2 RAMB36E2**, with no infeasible RAM-style warning or RAM64M8 token mapping. The synthesized controller uses **258 LUT, 171 FF, 2 BRAM, 0 DSP**; its standalone worst slack is **+1.565 ns**. Reports are under `build/generation_append_probe/`. These are unplaced, standalone results; no repaired full build, route, or board test was run. The new event adds one internal RAM-write cycle and nominally 31 event flops before synthesis optimization.

## Source hashes

| Source | SHA-256 |
|---|---|
| Base `rtl/generation_controller.sv` | `ea4b2c659eb1fd1891faa95d326a6f04c000ad0c132ab61fa881d244e6c74d27` |
| Candidate `rtl/generation_controller.sv` | `a8c0db1c9c67c2ea9143f9522b7300e6abefd6fd10265db3f4ad50b9e802e029` |
| `tests/generation_controller_tb.sv` | `b44d802f0dfddf33783dea2e3d9b2fbdd0995f6fb89f660797639582efc9c78c` |
| `tools/sim_generation.py` | `1991a62e3d88efae7b414ae257451b7084a145f441fff5229232db51b0ed4f7a` |
| `tools/probe_generation_append.tcl` | `9fc4c3f9ff64215d43d555c896c1a7f10c3c65fd29890b71aec5dec9d58e49b3` |
