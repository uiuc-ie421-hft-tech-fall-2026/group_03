# RC3 focused timing repair

The initial combined-width build failed its final acceptance gate: setup
WNS -0.067 ns, hold +0.010 ns. It must not be deployed.

Two failing setup endpoints motivate this single focused repair:
- Head partition setup (-0.067 ns): validate the full descriptor, then register
  bounded row arithmetic across two setup cycles before launching children.
- Weighted-V merge (-0.013 ns): reuse the drained normal pipeline's operand
  registers and FP32 adder for block merging, preserving arithmetic order.

Source-bound quick checks in `results/timing-repair-2026-09-25/` passed 186
partition commands across 2/3/4 ports and nine weighted-V commands (1,560 tokens,
1,152 outputs). Coverage includes descriptor bounds, overlap, setup resets,
511/512/513-token block boundaries, stalls and error handling.

Core synthesis completed at 95,167 LUTs, 54,651 registers, 134 BRAM tiles
and 1,197 DSPs: 3,966 fewer LUTs than the initial candidate. Full-chip
acceptance and board results are recorded below. Build with
`vivado -mode batch -source scripts/build_control.tcl`; deploy only after its
setup/hold acceptance gate passes. Compare matched RC2 chat outputs and speed.
If this repair fails, park the candidate instead of extending the repair loop.

Placement passed at 100,110 LUTs (85.48%), 134 BRAM tiles and 1,197 DSPs.
This leaves 17,010 LUTs; the isolated two-engine QK estimate adds 9,736,
so QK widening is plausible as a separate trial, not a proven fit. Final setup/hold acceptance passed (+0.268 ns / +0.012 ns). Placed utilization is archived
beside the synthesis evidence.

## Board acceptance

The accepted firmware passed chat and matched RC2 output tokens at contexts
8/128/512, improving decode throughput by 26.1%/14.7%/3.3%. See
[the experiment journal](performance-rc3.md) for timings and build identity.

Physical attention also passed all 374 reference fixtures and rejected 14
invalid descriptors. This includes 4096 tokens at positions 4095 and 0,
in-place output, nonfinite input handling and output canaries.
[Results](results/rc3-timing-board-2026-09-25/attention-results.json) bind the
fixture manifest and verified board firmware/source hashes. This establishes
single-head attention coverage, not full-model 4096-token chat acceptance.

Autonomous generation acceptance also passed: five segments across three
scenarios cover uninterrupted output, pause/resume, a second prompt and clear
between scenarios. Output tokens and all three final hidden-state captures
match the audited reference exactly; the complete model image matched before
and after execution.
[Receipt](results/rc3-timing-board-2026-09-25/rc3-timing-generation-results.json).
The fixture generator refreshed old model-layout metadata from the validated
CPU references before this run. Active-reset fault injection and full-model
4096-token completion remain separate checks.

The host transport now uses a finite six-hour per-interrupt wait by default,
configurable with `./chat.sh --irq-timeout-ms N` (1,000–86,400,000 ms).
This accommodates slow full-context prefill; it does not improve throughput.
All 11 focused chat/statistics/transport/capacity-validator tests passed with
the pinned tokenizer assets and no skips. Hardware source/build inputs are
unchanged.

For an optional rerun after loading the selected firmware:

```bash
sudo .chat-venv/bin/python -m tools.full_context_acceptance \
  --results build/full-context-acceptance.json
```

It processes a 4094-token prompt, checks the 4096-capacity stop, then clears
and repeats a short control prompt. Partial progress is saved every 30 seconds.
Expect hours of hardware prefill. The completed release result is below.

The rebuilt ARM64 transport and updated chat frontend passed a physical
8-output Hello check with identical tokens, 0.914 s first-token latency and
3.682 tok/s decode. [Result](results/rc3-timing-board-2026-09-25/timeout-chat.json).
This short check validates the changed host path, not the long timeout duration.

Full-model context acceptance passed on 2026-09-25: 4,094-token synthetic
prefill completed in 10,462.44 seconds, continuation stopped at append capacity
4,096, further prompt append was rejected, and clear restored the identical
short-prompt output. Transport exited successfully. This validates physical
capacity/recovery, not CPU numerical equivalence at full context. Receipt:
[full-context acceptance](results/rc3-release-2026-09-25/full-context-acceptance.json).
The receipt's hardware and runtime source hashes match this checkout.
