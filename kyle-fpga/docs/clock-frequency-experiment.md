# Configurable PL/AXI clock experiment

Current integration: `performance-grouped-125`, based on `06b3cab`, with
three-port column head, two-query attention and the extra FMA normalization
stage. The original clock-only preparation was `performance-clock-config`.

This is a prepared 125 MHz experiment, not an accepted hardware build or a
measured chatbot speedup. RC1 remains the protected baseline; the board currently runs the four-port
100 MHz candidate. Full-design
implementation and physical validation are still required before integration.

## Clock contract

`boards/kv260/memory.json` defines `pl_clock_hz`. Run
`.venv/bin/python -m tools.gen_board_spec` after changing it. The generator
updates the RTL package, native header and Vivado Tcl together. Register 0x0c
reports that frequency and remains read-only.

The existing PS PL0 input remains nominally 100 MHz. A Clocking Wizard drives
the accelerator, all five SmartConnects, the PS control AXI interface and all
four HP AXI interfaces from a single output. The reset controller waits for
MMCM lock. This experiment introduces no asynchronous accelerator boundaries
and does not change the DDR memory clock or Linux clock rates.

The PS configuration uses IOPLL and a 33.333333 MHz reference, matching the
board's observed IOPLL source. Its generated metadata says 99,999,992 Hz;
the physical board clock readback was 99,999,999 Hz. The input constraint
remains a nominal 10 ns. The project checks that the MMCM divider ratio
produces the requested output from that input. At 125 MHz the ratio is
48.125 / 4 / 9.625 = 1.25.

`build_control.tcl` checks the clock propagated to the actual control module,
its output period and normal setup/hold timing. The source-bound build receipt
includes `clock.json`. Packaging checks this clock record against the board
configuration. Deployment checks that the board still supplies nominal
100 MHz PL0 before loading firmware. The existing runtime clock-tick smoke
check must also pass after deployment.

## Evidence

See `results/clock-config-2026-09-20/`:

- Generated Clocking Wizard simulation passed 512 measured output periods at
  125 MHz, including reset and relock.
- Standalone synthesis of that generated IP, constrained with a 10 ns input,
  derived `clk_out1_system_clkgen_0` at 8.000 ns. This verifies clock naming and
  propagation assumptions; it does not establish full-design timing.
- Public control simulation passed 39 synthetic packets / 3,857 beats,
  including clock register readback and rejected writes. No checkpoint rows
  were used in this control test.
- Project generation and block-design validation completed successfully with
  all intended interfaces connected to the generated output.
- Six host clock/build-receipt tests passed. Generated board files match the
  configuration.

Reproduce project generation with the existing
`scripts/create_control_project.tcl`, then run
`.venv/bin/python -m tools.sim_control_clock` and
`.venv/bin/python -m tools.sim_dot --control`.
The archived standalone Tcl probe runs from the repository root after project
generation. The full build remains `scripts/build_control.tcl`.

## Next acceptance steps

First resolve full-design routing/timing at 100 MHz in the performance branch.
Then integrate this clock configuration into a separate complete build and
try 125 MHz. Accept only a source-matched build that passes setup and hold,
physical clock readback, full model validation, exact numerical fixtures and
end-to-end generation. Benchmark identical contexts and include power and
energy/token; preserve the chatbot command and interaction flow.

At 100/125/150/200 MHz the four 128-bit interfaces have ideal aggregate
ceilings of 6.4/8.0/9.6/12.8 GB/s. These are not sustainable DDR measurements.
Higher clocks help only where the active engines can consume the bandwidth;
resource pressure, routing, DDR contention and stage dependencies remain.

## Current combined integration

The common-clock change has been integrated with the staged build driver and
its per-run synthesis thread limit. Clock configuration is loaded even when
entering the implementation-only phase in a fresh Vivado process. Board
configuration consistency and eight host clock/build-receipt tests pass.
Public control passes all 39 synthetic vector packets with two-query grouping,
standalone single-query compatibility and the read-only 125 MHz register.
The inherited vendor clock receipts above describe the original experiment;
Fresh combined project generation and block-design validation pass. The generated
vendor MMCM simulation also passes 512 periods at 125 MHz, including reset and
relock; receipts are in `results/grouped-125-2026-09-20/`. The complete public
layer numerical regression with the added FMA stage is running. Full-design
synthesis, timing closure and physical clock/performance checks remain pending.
