# RC5 candidate and RC4 Vivado handoff

## RC5 burst64 candidate on `performance-rc5`

RC5 is the selected short-context performance candidate; `main` remains on
stable RC4. Matched board decode means are **6.6109645 tok/s** at 8 input tokens
(+2.3836%) and **5.5302132 tok/s** at 32 (+2.0877%). Exact-token checks and
model readback passed. Timing is setup **−0.132 ns**, hold **+0.001 ns**, and
pulse width **+1.000 ns** at 200 MHz. It passed the bounded board check within
the setup allowance and is **not timing-closed**. Offline launcher acceptance
in board-side `~/bitnet-v1-rc5` passed, including cold load, warm reuse and chat/reset/quit.

Matching host project:
`.cache/performance-rc5-worktree/build/control/project/bitnet_control.xpr`.
The corresponding archived reports and provenance are in
[RC5 board evidence](results/rc5-burst64-2026-10-07/README.md).

## Stable RC4 Vivado handoff

The preserved `rc4` worktree contains the physically tested 200 MHz design:
`/home/kyle/fpga_transformer/.cache/rc4-worktree/build/control/project/bitnet_control.xpr`.
Run `scripts/open_control_project.sh` from that worktree; `--verify-only`
passed source, completed artifact and firmware identity checks.

Final routed utilization: **89,946 LUTs, 78,779 registers, 134 BRAM tiles,
1,194 DSPs**. Setup **-0.208 ns**, hold **+0.010 ns**, pulse width **+1.000 ns**.
This is a board-validated setup exception, not timing closure. The normal build
gate rejected it; the explicit bounded export preserved the original report.
See [export instructions](rc4-timing.md#explicit-setup-margin-candidate-export)
and [physical evidence](results/rc4-board-2026-09-25/README.md).

RC4 retains the RC3 architecture below, with exact arithmetic pipelining,
four DDR AXI register slices and a two-entry matvec output FIFO. PS still
handles tokenization, initialization and text I/O; PL runs the transformer
and generation scheduling. Keep this host worktree for the matching project.

For a fresh checkout, follow [host build setup](setup-host.md); generated
projects and bitstreams are not stored in Git. Historical RC3 implementation
and rollback evidence is retained in [RC3 acceptance](results/rc3-release-2026-09-25/README.md).
