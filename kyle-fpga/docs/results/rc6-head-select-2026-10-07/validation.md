# Registered LM-head winner selection

The controller now captures winners for heads 0/1 and 2/3 in parallel after
all launched children finish. On the next clock it compares those registered
pair winners and writes the selected token/logit. Each comparison prefers the
earlier partition on equal numeric BF16 values; the existing `greater`
function treats positive and negative zero as equal. Disabled heads and the
padding for PORTS=2/3 cannot win. The extra finish phase adds one busy cycle;
the child launch, counters, errors, acknowledgements, and reset behavior stay
on their existing paths.

`python -m tools.sim_lm_head_partition_select` passed 96 two-port, 50
three-port, and 51 four-port mocked-child controller commands. The bounded
tests cover tiny and uneven partitions, tie and signed-zero selection across
both comparison levels, staggered child completions, per-child and combined
errors, completed rows and beat counters, invalid descriptors, ack, and reset.
The 128,256-row descriptor case uses mocked children and does not simulate
128,256 row calculations. The [machine receipt](results.json) records source
and simulation-log hashes.

Base commit: `d949ac7`. Baseline controller SHA-256:
`6c561763ff406ab041788416a28f79d4d288ee4a9a663e4409a284ad8facf8b9`.
Candidate controller SHA-256:
`8f772b924c0bebace8940ba20ac4d37de170d83a6a36778fb06b1eeb3c1b5edb`.

The longest serial winner loop is removed from the selected-token path by the
pair registers. This is a structural timing repair. Matched standalone
out-of-context synthesis was then run for `lm_head_partition_controller`,
`PORTS=4`, on `xck26-sfvc784-2LV-c` with a 5 ns clock. Both runs completed.

| Metric | Baseline | Registered pairwise winner | Change |
| --- | ---: | ---: | ---: |
| LUTs | 953 | 937 | -16 |
| Flip-flops | 942 | 1,040 | +98 |
| DSPs | 0 | 0 | 0 |
| Worst setup slack | 0.090 ns | 1.505 ns | +1.415 ns |

The critical path moved from `logits_reg[0][0]` to `selected_token_reg[0]` in
the baseline to `split_quotient_reg[2]` to `pending_reg[3]` in the candidate.
This is isolated OOC synthesis timing at 5 ns; it does not prove the integrated
or routed timing result.

The baseline controller source SHA-256 is
`6c561763ff406ab041788416a28f79d4d288ee4a9a663e4409a284ad8facf8b9`; the
candidate source SHA-256 is
`8f772b924c0bebace8940ba20ac4d37de170d83a6a36778fb06b1eeb3c1b5edb`. Shared
package hashes are `bitnet_board_pkg.sv`
`5f9ac25ef3da851b81185ca23240aba4841740d21b179b1e2a81ebee358e1ff5` and
`bitnet_model_pkg.sv`
`6253356929cbd74fa429f0501817bee022df0159580612c330c05e73a9146ed1`.
Both source revisions use identical probe Tcl (SHA-256
`2413491c8897eb7e8ca1e69601d3e871784060b67ffea1b99020b4291f4446ec`). The
matched utilization and timing reports are archived as `baseline-*` and
`candidate-*` in this directory. Report hashes are baseline utilization
`de2d3c544a943a71defd32a93e8d931e7c559a5dddfa737cb820b8dd826a2eca`, baseline
timing `79f9d9be11be2cc87b3ae8ea0897864418becdafefc2775bb1ecf736e5838168`,
candidate utilization `ced4c18840dd25fb8815a88d1b26dc55d7a15091e9f9152f4f0d2dda36aad967`,
and candidate timing `b2d707524f3a6f9aba112537765242b5ad65b61598fc3c02847a9ec2247a9116`.
No board or long arithmetic simulation was performed for this OOC comparison.

## Core-only synthesis receipt

The current `system_control_0` synthesized-core report (Vivado 2025.2,
`xck26-sfvc784-2LV-c`, 2026-10-07 05:13:48) records 98,781 LUTs, 89,284
flip-flops, 136 BRAM tiles, and 964 DSPs. Compared with the QK-six core report
(98,749 LUTs, 89,186 flip-flops, 136 BRAM tiles, 964 DSPs), this is +32 LUTs
and +98 flip-flops, with BRAM and DSP counts unchanged. This establishes the
reported core fit only; full-design synthesis is still running. No final
routed timing or board result is claimed.

The archived report SHA-256 is
`15b44bfedbdfe1fbfa03a2d2c883baee30289bcf79b3c5f9ad580f09a5b5815e`; the
build input manifest `synthesis-inputs.json` SHA-256 is
`0d014433c354d34bfca1fd9f8a84953a1003a3e830c4074f83747150b398acbc`.

Full synthesis passed at 05:21:13 PDT on 2026-10-07 (process exit 0).
The queued implementation started automatically after input hash verification.
This is the combined four-port streaming head, RMS pipeline, banked accumulator,
six-row QK and registered winner-selection candidate. Routed timing and board
acceptance remain pending.
