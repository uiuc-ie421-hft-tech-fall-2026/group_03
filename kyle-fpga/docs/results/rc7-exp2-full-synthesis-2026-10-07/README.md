# RC7 exp2 core synthesis receipt

The two-engine softmax candidate completed `system_control_0` synthesis on 2026-10-07 at 23:13:32 PDT. The synthesized core reports 94,883 CLB LUTs, 76,418 CLB registers, 136 BRAM tiles, and 614 DSPs. Against the RC6 245 MHz core synthesis baseline (93,078 / 74,931 / 136 / 612), this is +1,805 LUTs, +1,487 registers, no BRAM change, and +2 DSPs. Against exp4 core synthesis (98,413 / 79,300 / 136 / 618), exp2 uses 3,530 fewer LUTs, 2,882 fewer registers, the same BRAM count, and 4 fewer DSPs.

This is core synthesis evidence only. It does not establish placement, routed timing, bitstream acceptance, board correctness, or a generation speedup. The full-design implementation run was active when this receipt was prepared; its results are pending in the worktree build area.

`build-inputs.json` records the 76 frozen build inputs (SHA256 `ed35b9ea74b01029998f3463dbeab6be32d3bde3fe1e57319f7353b66ec38fad`). `source-hashes.json` records the exp2 RTL commit and verifies its SHA256 against the frozen manifest. The archive includes the synthesis utilization report and run log; it does not include DCP checkpoints.
