# Physical output FIFO backpressure

The current SLEEF deployment also passes the two-second FIFO hold and drains to
the same 32 outputs as immediate streaming. [Current physical receipts](results/sleef-physical-2026-09-12/fifo-results.jsonl).
The serial weighted-V measurements below are historical. Full physical context
capacity and broader fault/reset coverage remain open.

`ps/generation_backpressure.c` checks the autonomous generator on the physical
board while holding the shared UIO lock. It uses token/control registers only;
the complete inference runs in PL. The diagnostic clears context before each
run and after draining it, so it must be run separately from an interactive chat.

The pinned tokenizer formats “Count from 1 to 100.” into 14 prompt IDs.
The diagnostic requests 32 outputs twice: first draining immediately, then
withholding reads until the FIFO contains 16 outputs and the decoder has
processed the last appended token. It checks stable status/cursors for at least
two seconds before draining. Both runs must stop at the requested limit with
identical IDs and consistent append/processing/KV counters. Early EOS does not
count as a successful backpressure test. A signal causes accepted work to be
drained before cleanup; a hardware timeout is an error requiring inspection.

On the existing serial weighted-V / parallel-head firmware, both runs pass.
During the hold, status is `0x109`, generated count is 16, and append,
processing and KV cursors are all 30. After draining, status is `0x102`,
generated count is 32, append is 46, and processing/KV are 45. Holding takes
2.000718 seconds; total times are 27.207713 and 29.209442 seconds. These are
diagnostic wall times, not an independent numerical accuracy audit. The known
weighted-V issue remains open on that deployed image.

Evidence: [raw run records](results/generation-backpressure-2026-09-12/serial-results.jsonl),
[prompt and source hashes](results/generation-backpressure-2026-09-12/input.json),
[board boot and installed firmware](results/generation-backpressure-2026-09-12/board.json),
the preceding [model verification on the same boot](results/context-kv-2026-09-12/context-layer-probes-model-after.json),
and the [post-test model verification](results/generation-backpressure-2026-09-12/model-after.json).

## Reproduce

On the host, with the pinned tokenizer assets already fetched:

```bash
mkdir -p build/generation_backpressure
.venv/bin/python - <<'PY'
from pathlib import Path
from tools.chat_tokenizer import ChatTokenizer
ids = ChatTokenizer('.cache/model').encode_chat([
    dict(role='user', content='Count from 1 to 100.')])
Path('build/generation_backpressure/prompt.txt').write_text(
    ' '.join(map(str, ids)) + '\n')
PY
```

Copy `ps/generation_backpressure.c` and the prompt file into the corresponding
paths in `/home/ubuntu/bitnet` using the authenticated SSH connection described
in [the handoff](../progress.md). On the board:

```bash
cd /home/ubuntu/bitnet
cc -O2 -std=c11 -Wall -Wextra -Werror -o ps/generation_backpressure \
  ps/generation_backpressure.c ps/uio_control.c
sudo ps/generation_backpressure build/generation_backpressure/prompt.txt \
  > build/generation_backpressure/results.jsonl
sudo python3 tools/board_model.py verify build/model \
  --results build/generation_backpressure/model-after.json
```

Require process exit zero and all three JSON records to report `passed: true`.
The model must already have a successful resident-DDR verification on the
current boot before testing; also verify it afterward. Preserve receipts and
firmware/source hashes with the result. Rerun this test after each firmware deployment. Physical capacity, injected faults and reset recovery remain
separate coverage gates.

Do not deliberately issue rejected append writes through raw UIO. A later
experimental invalid-MMIO test coincided with the board becoming unreachable;
that test was removed. [Incident and recovery](board-recovery.md).

## Host transport capacity guard

The actual `ps/token_transport.c` now has a focused host test that rejects a
4096-token prompt before append writes, accepts a 4095-token prompt with room
for one output, reports capacity stop with append 4096 and processing/KV 4095,
and rejects continuation or another prompt until clear. After clear, a fresh
generation succeeds. Mock UIO asserts that invalid append/start requests never
reach its register interface. Both transport tests pass.
[Source-bound test evidence](results/token-capacity-2026-09-12/results.json).

This verifies parsing, cursor handling and register-call guards on the host;
it does not prove 4096-token inference on the board. Physical testing must use
valid requests and the supported transport, without deliberate rejected raw
MMIO writes.
