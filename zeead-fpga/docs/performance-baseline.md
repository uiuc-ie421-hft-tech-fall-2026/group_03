# Measured autonomous performance baseline

This is the historical single-head baseline. The [current parallel-head
measurement](parallel-lm-head.md) halves head latency and reaches 1.575 tokens/s
in the same short-context continuation test.

The single-head short-context continuation rate is **1.162 tokens/s**, measured over
four generated tokens in 3.442 seconds. The initial five-token prompt plus eight
outputs takes 8.386 seconds, with first output at 2.392 seconds. These figures
come from actual autonomous execution, excluding model load/readback overhead.

| LM-head measurement | Value |
| --- | --- |
| Resident bytes read per full vocabulary | 656,675,840 |
| Mean head execution time, 13 no-capture fixtures | 451.465 ms |
| Accepted read throughput | 1.455 GB/s |
| Accepted 128-bit beats per 100 MHz cycle | 0.9091 |
| Current interface ceiling | 1.600 GB/s |
| Read-only lower bound on this interface | 410.422 ms |

At least one 16-byte beat per cycle is needed to reach that ceiling. Therefore,
without reducing bytes or increasing available read bandwidth, eliminating all
other head overhead could improve the head by at most about **1.10×**. This is
an interface bound from measured traffic and cycles, not a claim that the entire
transformer or DDR controller is memory-bound.

The [concurrent-port benchmark](port-bandwidth.md) now measures 3.009 GB/s
aggregate reads on HP0/HP1 with negligible slowdown relative to separate runs.
The next optimization is to implement and evaluate parallel vocabulary rows
across head engines; the bandwidth test does not establish a head speedup.
Preserve exact arithmetic and lowest-index tie selection, drain all ports before
completion and suppress selection on either partition's failure. Extra arithmetic
on the same read interface alone cannot provide a large speedup. Removing
per-row scheduling gaps could still provide a smaller improvement.

Decoder and longer-context performance need separate instrumentation. Do not
extrapolate the short-context rate to full context, and do not report an untested
parallel-port speedup. Prefill rate versus context, compute/memory stall breakdown
and practical power measurements remain open requirements.

Reproduce with `.venv/bin/python -m tools.performance_report`. The
[source-bound report](results/performance-baseline-2026-09-12.json) links the
physical head and autonomous measurements used here.
