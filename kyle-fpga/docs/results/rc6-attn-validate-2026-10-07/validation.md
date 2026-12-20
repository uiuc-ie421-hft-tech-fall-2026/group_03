# Captured multihead command validation

Base commit `77f3145`. `multihead_attention_controller` now captures the Q/Y
addresses, layer, and position on the IDLE command handshake and validates
those registers in the existing `CACHE_PREPARE` state. The old IDLE check
combined the parent layer's workspace+Q address addition with the multihead
query-end addition and bounds/alias comparisons before deciding its state.
The new boundary separates those operations by one register edge. No new
state or arithmetic approximation was added.

A valid command still takes IDLE → CACHE_PREPARE → CACHE_ISSUE, so its normal
cache-copy/attention launch cadence is unchanged. Clear still bypasses
descriptor validation. A malformed command now takes
IDLE → CACHE_PREPARE → FINISH → IDLE, completing **two clocks after the
handshake**, with descriptor error 1 and no child command. A faulted command
still completes on the handshake edge with needs-clear error 8, even when
the submitted descriptor is malformed. The controller test asserts those
latencies (2 and 0 busy cycles) and poisons every command input immediately
after its handshake. `CACHE_PREPARE` does assert the existing internal cache
ACK, which clears status/lookup validity only; no cache operation is issued
for a rejected command.

Bounded behavioral-engine XSim tests passed:

| GROUP_HEADS | Multihead commands | Layer commands |
| --- | ---: | ---: |
| 1 | 176 | 384 |
| 2 | 126 | 334 |
| 4 | 101 | 309 |

These runs use `--bounded`, which reduces only the long all-position sweep;
they retain selected valid layers/positions, 4095/4096 bounds, aligned and
overflowing address boundaries, Q/Y overlap, clear recovery, every copy and
attention fault position, sticky ACK behavior, in-flight reset, and engine
descriptor/stall checks. All six controller cases change input command ports
to invalid values immediately after capture, proving validation uses the
latched fields. [Multihead 1](multihead-1-results.json),
[2](multihead-2-results.json), [4](multihead-4-results.json) and
[layer 1](layer-1-results.json), [2](layer-2-results.json),
[4](layer-4-results.json) receipts include source hashes.

Vivado 2025.2 synthesized the unchanged issue-round source and this candidate
with [two-thread probe Tcl](probe.tcl), `GROUP_HEADS=4`, xck26-sfvc784-2LV-c,
and 4 ns clock:

| OOC | Old LUT / FF / DSP | New LUT / FF / DSP | Worst unplaced slack |
| --- | ---: | ---: | ---: |
| Multihead controller | 603 / 1064 / 2 | 612 / 1064 / 2 | +0.178 → +0.178 ns |
| Layer wrapper | 1644 / 1585 / 3 | 1638 / 1585 / 3 | +0.097 → +0.178 ns |

The old layer-wrapper worst path was `workspace_reg[13]` to
`attention/FSM_sequential_state_reg[0]/CE`, 3.777 ns data delay and 14 logic
levels. It is absent from the candidate's 30 worst paths; its worst path is
now cache-copy address arithmetic. [Old layer](baseline_layer/paths.rpt),
[new layer](candidate_layer/paths.rpt), [old multihead](baseline_multihead/paths.rpt),
and [new multihead](candidate_multihead/paths.rpt) are archived alongside
utilization and timing summaries. These are **unplaced OOC** estimates.

The motivating [full-design post-route timing excerpt](final-route-critical-excerpt.rpt)
is from the previous build: −1.440 ns at 4 ns, `workspace_reg[15]` to the
attention FSM CE, with 5.176 ns data delay (3.333 ns route) and 13 levels.
The candidate has not been synthesized or routed in the full design. The
standalone result shows structural path separation, not 250 MHz closure.
No bitstream or board run was made.

Candidate controller RTL SHA-256:
`87f9d3c9f50ab85fc0f21216185aeeb8135fd5b9e7de652a2a27dcc4dba77657`.
