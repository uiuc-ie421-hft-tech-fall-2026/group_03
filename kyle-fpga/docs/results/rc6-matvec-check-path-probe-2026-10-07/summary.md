# Final matvec-check path probe

Read-only Vivado 2025.2 probe of the final post-route-physopt checkpoint for RTL `7f0ce46`; two threads, exit 0. No source changes or board test.

The source-family list samples the worst 2,000 setup paths (one per endpoint), removing numeric indices for grouping; it is not exhaustive. The detailed report contains 30 paths.

Worst distinct families: FMA multiply −0.425 ns; grouped-attention descriptor validation −0.424 ns; QK rounding preparation −0.418 ns; matvec busy fanout into QK −0.417 ns; LM-head partition remainder into enabled lanes −0.408 ns. Shared rounding preparation also appears in square root (−0.403), RMS reduction (−0.385), and weighted V (−0.367).

Selected bounded trials: exact FMA split-product stage; registered grouped-attention endpoint/predicate validation; exact parallel normal/subnormal decision in shared rounding preparation. Other families remain unresolved; no timing-closure or throughput claim.
