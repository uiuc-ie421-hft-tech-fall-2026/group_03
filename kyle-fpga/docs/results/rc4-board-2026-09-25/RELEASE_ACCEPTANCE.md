# RC4 accepted release — 2026-09-25

Run `cd ~/bitnet-v1-rc4 && ./chat.sh` on Kria. SSH/sudo password: `uiuc1234`.
The launcher initializes the FPGA/model and prints performance per response.
Use `/reset` for a new conversation and `/quit` to exit.

- 200 MHz measured as 200.009 MHz on the board.
- Matched profile: 6.460 tok/s, 0.608 s TTFT; +76.6% decode versus RC3.
- Exact tokens and hidden states, autonomous pause/resume/second prompt passed.
- Fresh offline install, full model load/readback and interactive reset/quit passed.
- Setup -0.208 ns, hold +0.010 ns: accepted board-validated exception,
  not timing-closed. No long-context or all-temperature qualification this round.
- First cold model validation took 216.9 s; later launches can reuse resident
  weights on the same boot. This startup cost is excluded from response timing.

Archive source `ef6128bc56af9497030f7ae443f6f95c08a4b9c9`; archive SHA256
`2b5614178cbc96007ccf6dff63cc7b5c782687699fbaefdccd78d2d50a061cd0`.
This final acceptance supersedes pending-status text in the bundled documents.
Raw receipts: `docs/results/rc4-board-2026-09-25/`.

Matching host project:
`/home/kyle/fpga_transformer/.cache/rc4-worktree/build/control/project/bitnet_control.xpr`.
From that worktree run `scripts/open_control_project.sh`.
Rollback on Kria: `cd ~/bitnet-v1-rc3 && ./chat.sh`.
R&D for this release is complete.
