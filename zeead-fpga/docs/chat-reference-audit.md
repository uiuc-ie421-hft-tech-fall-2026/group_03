# Independent CPU audit of physical chat histories

All **31 generated token IDs** from the physical greeting and two-turn
name-recall conversation match the pinned CPU transformer/cache and exact BF16
head. This includes EOS tokens and the retained final token processed before
the second prompt. Physical append, processing and committed KV positions agree
with the reconstructed CPU history through position 41.

The audit uses the submitted prompt IDs from the saved board results. It runs
each CPU transformer layer independently and compares full-vocabulary CPU logits
with the exact-head arithmetic contract, then compares both greedy selections
with the recorded PL token. It stops at the first divergent choice rather than
teacher-forcing later physical outputs into the reference history.

There are **128 differing BF16 logits among 3,975,936 CPU/exact-head comparisons**;
all selections agree. This extends the documented arithmetic-contract evidence.
It does not claim physical logit/hidden equality for these chat prompts: those
intermediates were not captured by the chat frontend. Earlier fixed-token
physical tests retain their separate exact hidden/logit verification.

Reproduce:

```bash
.venv/bin/python -m tools.chat_reference_audit \
  docs/results/autonomous-2026-09-12/chat-hello-results.json \
  docs/results/autonomous-2026-09-12/chat-multiturn-results.json
```

Use the pinned CPU PyTorch environment. The audit verifies checkpoint and
reference-source hashes, binds saved physical input hashes, checks cache
continuity and records each comparison. Host hidden vectors and both sets of
full logits are saved in `build/chat_reference_audit/vectors.npz`, with a checksum
in the [archived result](results/chat-reference-audit-2026-09-12.json).

This proves the recorded traces, not arbitrary prompts or full-context numerical
equivalence. Broader context/fault coverage and the known long-context weighted-V
reduction difference remain open.
