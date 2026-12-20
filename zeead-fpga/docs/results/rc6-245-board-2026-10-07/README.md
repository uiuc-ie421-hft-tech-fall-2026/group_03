# RC6 245 MHz short board validation — 2026-10-07

RC6 passed the bounded autonomous token fixtures, pre- and post-profile model
readback, and the matched two-repeat 8/32-token profile on the Kria. The design
is **board-validated for these workloads, not timing-closed**. The final timing
receipt reports WNS **−0.125 ns**, WHS **+0.006 ns**, and pulse-width slack
**+0.541 ns**. The profile did **not** reach the 14.25 GB/s useful-weight goal.

## Matched decode results

Both profiles used two repeats, eight generated decode tokens, and synthetic
token prompts. RC5 rates are from its archived board comparison; RC6 is from
the archived profile. Useful bandwidth is 1,074,216,960 projection plus LM-head
weight bytes per generated output. RC5 has no HP counter telemetry, so its
useful rate is derived from decode wall time; RC6 also reports the full-window
hardware counter rate.

| Context | RC5 decode | RC6 decode | Change | RC5 useful rate | RC6 useful rate |
| --- | ---: | ---: | ---: | ---: | ---: |
| 8 tokens | 6.610965 tok/s | 9.285619 tok/s | +40.46% | 7.102 GB/s | 9.975 GB/s |
| 32 tokens | 5.530213 tok/s | 8.013357 tok/s | +44.90% | 5.941 GB/s | 8.608 GB/s |

RC6 useful rates are 70.0% and 60.4% of the 14.25 GB/s target at contexts 8
and 32. The counter report is a valid measurement, not a goal pass. Its HP
accepted-beat and stall counters cover each whole decode command; they do not
measure DDR-controller service bandwidth.

Stage sampling estimates RC6 head/projection/attention occupancy at about
50.5/37.0/11.1 ms per generated output for context 8 and
49.9/38.3/27.9 ms for context 32. RC5 projection sampling was about
36.8/34.1 ms per output. These approximate samples show that RC6's head and
attention times fell, while projection time did not improve with the higher
clock. Stage sampling is approximate occupancy, not stall telemetry.

## Exact checks

All five autonomous command segments completed with zero errors at 245 MHz:
the eight-token output, two pause/resume segments, and two second-prompt
segments matched the reference. All three 5,120-byte hidden captures matched
exactly with SHA-256
`f619b8f6ed8b17983c7fd6a858a61ccafc4e6db085a14f3d6b640d543bd289c8`.
The eight-token profile output IDs matched across all four cases:
`[0, 2650, 649, 358, 7945, 499, 3432, 30]`.

Model verification passed before and after profiling: all 542 tensors and
1,076,318,208 bytes matched the same model image and manifest hashes. This
receipt covers board verification and the short workloads above; it does not
claim product packaging acceptance or a fresh-directory installation.

The archive includes the autonomous records and captures, before/after model
verification receipts, profile and bandwidth report, build receipt, and
firmware manifest. `SHA256SUMS` covers every archived file, including this
README.

## Last projection counter snapshot

After profiling and model verification, two identical read-only idle snapshots
reported 69,614 cycles, 223,588 read beats, 320 write beats, 14,552 summed
reader-wait cycles, and **zero weight-consumer stall cycles**. The traffic is
consistent with the final 2,560 × 6,912 down projection (222,720 weight beats,
864 activation beats and four scale beats). Under that identification, useful
weight throughput is **12.541 GB/s** over **284.139 μs**. This is one retained
command, not a profile of every projection. Software descriptor registers were
not used to identify it; they are not the internal layer command metadata.
Summed lane waits cannot be subtracted directly from wall-clock cycles.

The zero consumer-stall count argues against widening this matvec compute
first. Separate activation preparation/startup from reader service gaps in
the next bounded measurement. The read-only snapshot script is archived.
