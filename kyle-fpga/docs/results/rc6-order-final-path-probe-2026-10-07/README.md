# Order-final critical-path probe

Read-only final post-route checkpoint, Vivado 2025.2 with two threads; exited
successfully 2026-10-07 19:36:01 PDT. `critical.rpt` contains the 30 worst
setup paths; `source-families.tsv` samples 2,000 setup endpoints and removes
numeric indices when grouping. This is not an exhaustive path-family census.

Worst setup is -0.223 ns: matvec ownership/busy fanout into activation RAM
enable and partition row-count preparation. Other independent families extend
through softmax, RMS, head rounding/accumulation, KV control and AXI gating at
-0.221 to -0.20 ns. No export or deployment was performed.

Next bounded trial: unchanged compute RTL at 245 MHz. Four 128-bit ports have
15.68 GB/s raw capacity; the unchanged 14.25 GB/s useful-decode goal requires
90.88% of that ceiling, including non-weight overhead. Clock reduction is an
experiment, not an assumed timing pass or bandwidth achievement. Rebuild and
validate actual clock metadata, full timing and exact short board results.
Keep the 250 MHz candidate and its reports for comparison.
