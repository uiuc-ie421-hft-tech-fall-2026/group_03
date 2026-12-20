# RC3 final acceptance — 2026-09-25

Run on Kria: `cd ~/bitnet-v1-rc3 && ./chat.sh`.
SSH: `ssh -o ConnectTimeout=8 ubuntu@kria.local`; SSH/sudo password: `uiuc1234`.
Use `/reset` and `/quit`; every reply prints token count, TTFT, decode rate,
generation time and context use. RC2 rollback remains at `~/bitnet-v1-rc2`.

Archive: `build/releases/bitnet-kv260-v1-rc3.tar`.
Source: `1cf48d75915de033afa8562a1b60b7181bfd0a91`.
SHA256: `6a8580179f141b99a45f6c75f61eaf629abdd575acdefcf843f96cbb123ad4a6`.
The immutable archive contains 1,397 files plus its manifest. Acceptance and
subsequent documentation updates are recorded separately; bundled status pages
reflect the packaging checkpoint. `RELEASE_ACCEPTANCE.md` on Kria is this handoff.

| Requirement | Evidence |
| --- | --- |
| Working transformer in PL | Selected hardware `6ded974`, source-matched build/package; all layers, attention, embedding, LM head, argmax and scheduling in PL; PS tokenization/I/O only |
| Routed timing and matching Vivado project | [Vivado handoff](../../vivado-handoff.md); 100 MHz, +0.268 ns setup, +0.012 ns hold; opener provenance check passed |
| Improved practical performance | [Matched profiles](../../performance-rc3.md): 3.658/2.398/1.143 tok/s at contexts 8/128/512, gains 26.1%/14.7%/3.3% over RC2 |
| Correctness and recovery | [Board evidence](../../rc3-timing-repair.md): 374 attention fixtures, 14 invalid descriptors, exact generation tokens/hidden states, pause/resume, second prompts, clear, model integrity |
| Full-context capacity | [Physical receipt](full-context-acceptance.json): 4,094-token prefill, stop at 4,096, append rejection, clear and matching short control; transport exit 0 |
| Host checks | [94 tests, zero skips](host-tests.json); checked source hashes still match tested code |
| Offline package | [Installation](offline-install.json), [cold launcher chat](launcher-chat.json), [full readback](launcher-model-load.json) |
| Final installed product | [Final acceptance](final-acceptance.json), [interactive replies](final-interactive.json), [model readback](final-model-load.json): offline dependencies, FPGA initialization, exact repeated replies across reset, clean quit |

Final interactive chat measured about 3.666 decode tok/s. Full-context synthetic
prefill took 10,462 seconds; the final-capacity decode took 5.164 seconds.
Capacity/recovery testing does not establish CPU numerical equivalence at full
context. Independent CPU/exact-head comparisons cover the recorded shorter
profiles. Performance depends strongly on context; no DDR-theoretical-maximum
throughput claim is made.

## Stop decision and later work

RC3 is the best verified practical candidate from this bounded round. Four-head
and two-lane QK attempts exhausted their routing budgets and are parked with
evidence; the earlier higher-clock combination failed timing. More width costs
routing/FMAX headroom, while attention dominates long contexts. No more R&D is
needed for this release. Future work, only when resumed: improve attention/KV
latency and prefill, then reconsider clock/width/port sharing using matched board
measurements and bounded experiments. Preserve the accepted Vivado worktree.
