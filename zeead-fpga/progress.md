# FPGA transformer handoff

Updated 2026-10-08. `main` is the short-board-verified **RC7 exp2 at 245 MHz**.
Model: `microsoft/bitnet-b1.58-2B-4T`, ABI-2 radix-3. Transformer, KV management,
head and generation run in PL; PS handles setup, tokenization and text I/O.

## Current best and next work

Clean matched decode is **9.479 / 8.472 tok/s** at contexts 8 / 32, +2.06% /
+5.61% versus RC6. Exact short tokens, three hidden captures, pause/resume and
model integrity passed. Useful weight throughput is **10.183 / 9.102 GB/s**;
the 14.25 GB/s goal remains unmet. Setup −0.161 ns, hold +0.001 ns, pulse
+0.541 ns: board-validated within the allowance, not timing-closed.
[Evidence](docs/results/rc7-exp2-board-2026-10-08/README.md).

The current board's matching project is
`.cache/rc7-exp2-worktree/build/control/project/bitnet_control.xpr`.
RC5 remains the packaged product rollback; RC7 offline launcher/fresh-install
acceptance is pending. RC4's old main is tagged `rc4-main-before-rc7-exp2`.

An interleaved exact-softmax pipeline is undergoing full implementation on
`performance-rc7-exp-pipeline`; it is not board-validated. Finish timing/route
checks, then short exact FPGA tests and matched profiles. Promote each stable
new best to `main`, push it, and branch the next experiment from that commit.
See [RC7 plan](docs/performance-rc7.md).

## Working product

- Matched eight-token-prompt decode: **6.460 tok/s**, **0.608 s TTFT**,
  +76.6% versus RC3. Exact outputs, hidden-state captures and pause/resume passed.
- Packaged offline install, model readback, chat/reset/quit and statistics passed.
- Timing: setup **−0.208 ns**, hold **+0.010 ns**. This is a user-accepted
  board-validated exception, not timing closure or temperature qualification.
- All current physical checks use at most **32 input tokens**. RC4 has not been
  requalified at long context; preserve the historical RC3 capacity evidence.
- [Raw acceptance](docs/results/rc4-board-2026-09-25/README.md).

## Selected performance candidate: RC5 burst64

- Matched physical decode means: **6.6109645 tok/s** at 8 input tokens
  (+2.3836%) and **5.5302132 tok/s** at 32 (+2.0877%). Exact outputs,
  autonomous pause/resume, second prompt, three hidden captures, and full model
  readback before/after passed. [Evidence](docs/results/rc5-burst64-2026-10-07/README.md).
- Timing at 200 MHz: setup **−0.132 ns**, hold **+0.001 ns**, pulse width
  **+1.000 ns**. Short board-validated under the documented setup allowance;
  still not timing-closed.
- RC5 archive integrity was verified in board-side `~/bitnet-v1-rc5`.
  Cold load, warm reuse, chat/reset/quit and per-response statistics passed.
  Run `cd ~/bitnet-v1-rc5 && ./chat.sh`. The older RC4 package remains available as an additional rollback.
- Matching project on the development host:
  `.cache/performance-rc5-worktree/build/control/project/bitnet_control.xpr`.

## Start from nothing

Follow [host/Vivado](docs/setup-host.md), [fresh Kria OS](docs/setup-kria.md),
and [runtime/assets/install](docs/setup-runtime.md). The clean-board OS flow is
documented from official sources and guarded against incompatible boot images;
a physically reimaged spare board has not been tested.

On the existing development board:

```bash
ssh -o ConnectTimeout=8 ubuntu@kria.local
cd ~/bitnet-v1-rc4
./chat.sh
```

Development-board SSH/sudo password: `uiuc1234` (explicitly non-sensitive).
The launcher initializes FPGA/model and prints per-response performance.
`/reset` clears context; `/quit` exits. RC3 rollback is `~/bitnet-v1-rc3/chat.sh`.
Cold model initialization can take several minutes; verified same-boot reuse
is faster. The complete accepted RC4 archive is on the development host at
`.cache/rc4-worktree/build/releases/bitnet-kv260-v1-rc4.tar`; a fresh clone
recreates runtime assets and hardware using the guides above.

## Vivado and development

Current best implementation: `.cache/rc7-exp2-worktree/build/control/project/bitnet_control.xpr`
on the development host. Its source worktree is retained so its XPR references
remain valid. A fresh clone creates its own project under `build/control/`.
Run `scripts/open_control_project.sh --verify-only` before inspecting a completed
build. [Vivado handoff](docs/vivado-handoff.md).

Use `git status`, stage only intended files, and commit with a concise description
and validation. Promote each stable, exact, repeatably faster implementation to
`main` and push it; branch subsequent work from that main commit. Preserve
source/build identity and previous verified images. Never force-push main.

## Next performance round

Measure matched short-context time in LM head, projections and attention.
Pick one bounded change based on the dominant measured cost. Balance FMAX,
real DDR throughput, datapath width, buffering, backpressure and routing together.
No long simulations or rabbit holes: one focused implementation/repair, then
FPGA measurement or park it. Preserve exact arithmetic and main rollback.

Use subagents only as needed: Astra medium for root architecture/supervision,
Sol high for chosen heavy RTL implementation, Luna high for scripting and
verification. No performance claim until exact output and board timing agree.

## Existing project skill

[ssh-kria](.agents/skills/ssh-kria/SKILL.md) contains direct-Ethernet login,
SSH control-socket reuse, the development password, and connectivity diagnosis.
Other installed Codex skills are workstation plugins, not project dependencies.
