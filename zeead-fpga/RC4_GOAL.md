# RC4: 200 MHz or faster transformer

Branch `rc4` starts at verified RC3 `e879c4d`. Target: the complete transformer
at **at least 200 MHz**, correct chatbot output, and matching clock metadata.
Start at 200 MHz (5 ns) to finish quickly; retain useful pipeline improvements.
RC3 remains the rollback. **Complete:** RC4 is installed at `~/bitnet-v1-rc4`;
exact short board checks and the offline chatbot launcher pass. Measured
decode is 6.460 tok/s (+76.6% over RC3); setup -0.208 ns, hold +0.010 ns.
[Acceptance evidence](docs/results/rc4-board-2026-09-25/README.md).

- Simplify and pipeline measured critical paths; overlap independent work.
- Preserve exact arithmetic unless an approximation has demonstrated benefit.
- Keep development lean; use bounded parallel tasks and short checks.
- **At most 32 input tokens; no long-context tests this round.**
- Aim for routed setup/hold closure. The user accepts a tiny negative setup
  margin if the board works: report the exact margin and tested conditions,
  and label it board-validated rather than timing-closed. Do not hide violations
  or change timing corners. Short testing cannot prove all-temperature operation.
- Compare exact short-context token output, tok/s and TTFT against RC3.
- Finish with matching Vivado project, chatbot launcher and documented evidence.

The 200 MHz minimum supersedes the earlier 250 MHz target. Configuration and
isolated timing estimates alone do not establish a working hardware release.
