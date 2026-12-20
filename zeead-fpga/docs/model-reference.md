# Full-model CPU numerical target

`tools/model_reference.py` runs the pinned checkpoint through all thirty
decoder layers, final RMSNorm and the tied BF16 LM head. It uses the unchanged
upstream numerical class/function bodies loaded by `reference_oracle` and the
same checkpoint decoding used by the verified layer reference. It runs only
on the development host and is never a PS inference fallback.

```bash
.venv/bin/python -m tools.model_reference
```

The default fixed token sequence is `[128000, 9906, 11, 1917, 0]`. For each
layer, the tool compares a causal batch against token-at-a-time execution with
an append-only KV peer. The peer concatenates upstream-computed keys/values;
it performs no attention arithmetic. Layers are loaded one at a time. The
BF16 LM head is evaluated in vocabulary row chunks, retaining each complete
2,560-term dot reduction. Greedy argmax chooses the first maximum vocabulary ID.

`build/reference/full_model/model_vectors.npz` contains embedding rows, both
batch and streamed outputs for every layer, each layer's streamed K/V, both
final-norm outputs and all vocabulary logits. `results.json` binds the source,
checkpoint and vector hashes. Old result status is invalidated before a run.

The five-token run matches exactly between batch and streamed execution at all
384,000 layer-output BF16 elements, all 12,800 final-norm elements and all
641,280 logits. Layer 0 also matches the independently recorded layer baseline.
Predicted next IDs for the five prefixes are `[11, 11, 358, 2268, 1115]`.
[Archived result](results/model-reference-2026-09-12.json).

These are teacher-forced CPU targets, not generated hardware tokens or an
autoregressive conversation. Matching this short prompt does not resolve the
separate 4,096-token weighted-V discrepancy. Next compare the integrated PL
embedding/all-layer/final-norm outputs, then validate the BF16 LM head and
multiple generated decode steps against the reference.
