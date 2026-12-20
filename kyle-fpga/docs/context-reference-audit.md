# Independent audit of context benchmark outputs

The deployed SLEEF firmware now **passes all 27 choices** from fresh 8/32/128-token
histories, including the former failure at position 133 and continuation through
position 135. All 30 isolated layers also match all 134 trace positions.
[Fresh audit receipt](results/sleef-physical-2026-09-12/context-reference/context-results.json),
[reference result](results/sleef-physical-2026-09-12/context-reference/reference/results.json)
and [physical profile](results/sleef-physical-2026-09-12/context-profile.json).
The first 512-token history passes nine choices through position 519. Both physical repeats
match and final full model readback passes; broader context coverage remains open.

## Historical failure on the earlier firmware

The 2026-09-12 audit **fails at context position 133** (zero-based): CPU and
exact-BF16 selection choose token 578, while PL chooses 720. The preceding
24 choices match, including all choices for the 8- and 32-token prompts.
The audit stops at this first divergent choice; it does not validate the two
remaining recorded outputs. Both host heads give token 578 a logit of 11.0
and token 720 a logit of 10.9375. This is a correctness issue to investigate
before further performance changes, not a passing longer-context audit.

[Adapter receipt](results/context-reference-2026-09-12/context-results.json) and
[independent reference result](results/context-reference-2026-09-12/reference-results.json)
preserve the failure and source/input/vector hashes.

The context profiler checks physical transport invariants and repeated output
IDs. This separate host audit compares its saved choices with the pinned CPU
transformer, independent cache and exact BF16 vocabulary head.

```bash
.venv/bin/python -m tools.context_reference_audit \
  docs/results/context-power-2026-09-12/context-power-profile.json \
  --output build/context_reference_audit
```

Use the same pinned checkpoint, PyTorch environment and verified reference setup
as the [chat reference audit](chat-reference-audit.md). The adapter validates all
physical prompt/output IDs and completion cursors, checks repeated histories
before deduplicating them, then audits one history per prompt length. The first
command processes the prompt and selects one output. The continuation has no
new input IDs: the reference must process the retained final token before
selecting each following output. It stops at the first divergent selection.

The existing independent CPU implementation is unchanged. It runs all thirty
layers and final normalization, compares full-vocabulary CPU and exact-BF16
logits, then compares both selected IDs with the recorded physical choice.
The audit preserves CPU hidden vectors and both host logit arrays in
`reference/vectors.npz`; it does not claim equality to uncaptured PL
intermediates. CPU/exact-head logit differences remain visible even if argmax
matches. This test covers the recorded prompts, not arbitrary text or full
context 4096.

`context-results.json` binds the original physical report, adapter source and
reference result by SHA-256. The reference result binds its own implementation,
checkpoint, derived histories and vector artifact. Progress appears after each
choice in `reference/progress.jsonl`. A failed or incomplete audit is not a
passing correctness result; inspect the first divergence before continuing the
shared history.

## Decoder/head boundary diagnosis

A physical replay through the first divergent output reproduces all seven
saved outputs (one prefill output plus six continuation outputs). Read-only
capture of the final normalized vector finds **2487/2560 BF16 differences**
from CPU, with maximum absolute difference 0.03125. An independent exact head
on this captured vector selects **720**, agreeing with PL. Its candidate logits
are 10.6875 for 578 and 10.8125 for 720. Thus the observed divergence already
exists before the head; the earlier decoder/KV root cause remains unlocated.

The [capture receipt](results/context-reference-2026-09-12/capture.json),
[5120-byte physical hidden](results/context-reference-2026-09-12/hidden.bin) and
[boundary comparison](results/context-reference-2026-09-12/hidden-comparison.json)
retain the evidence. The CPU comparison rechecks checkpoint and source hashes,
verifies that capture replayed the audited history, and evaluates all 128256
vocabulary rows. It does not replace the CPU oracle with physical intermediates
for subsequent generation.

To reproduce the diagnostic, copy `tools/context_reference_audit.py` and
`tools/context_hidden_capture.py` to the board's `tools/` directory alongside
the installed chat transport. Then run on Kria:

```bash
cd /home/ubuntu/bitnet
sudo .chat-venv/bin/python -m tools.context_hidden_capture \
  build/context-power-profile.json --context 128 --continuation 6 \
  --output build/context-divergence-capture
sudo python3 tools/board_model.py verify build/model \
  --results build/context-divergence-model-after.json
```

The capture tool holds the normal transport lock throughout inference and the
read-only `/dev/mem` capture, then clears context on exit. It obtains scratch
base from the generated `ps/board_config.h` and uses the documented decoder
result offset `0x44000`. No PS tensor computation is involved.

Copy `capture.json` and `hidden.bin` to the host and compare with:

```bash
.venv/bin/python -m tools.context_hidden_compare PATH_TO_CAPTURE_DIRECTORY
```

The default reference is `build/context_reference_audit/reference`; use
`--reference` if stored elsewhere. The original derived history files must
remain available at their recorded paths for provenance validation. Next trace
per-layer outputs and KV values on the same agreed prefix, verify the CPU trace
against the saved final hidden, and locate the earliest difference before
changing arithmetic or pursuing more throughput.

[Post-replay model verification](results/context-reference-2026-09-12/context-divergence-model-after.json)
passes all 1,179,783,168 bytes on the same boot;
[diagnostic provenance](results/context-reference-2026-09-12/diagnostic-provenance.json)
binds the last pre-replay model receipt, installed firmware, remote sources and
archived artifacts. Both physical and host audit jobs have exited.

The subsequent [layer/KV diagnosis](weighted-v-divergence.md) isolates a
weighted-V rounding failure at layer 7, position 15 and reproduces it in
standalone RTL. Weighted-V, normalization, QK ordering and exponential
corrections are now deployed; the fresh results at the top supersede this
historical failure.
