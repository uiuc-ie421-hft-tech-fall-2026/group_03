# PS token transport for the chatbot

`ps/token_transport` holds the shared UIO lock and provides a line protocol for
the tokenizer/frontend. It accesses only generation control registers: it does
not map tensor DDR, perform inference, or schedule decoder/head operations.
Autonomous-generation firmware is required. The transport now works on Kria
through the [deployed chatbot](autonomous-deployment.md).

Input commands, one per line:

```text
clear
generate 8 5 128000 9906 11 1917 0
generate 4 0
quit
```

`generate LIMIT COUNT IDS...` appends the supplied IDs and starts a PL operation.
Zero input count continues from the retained final generated token. The full
input line is validated before any append. Limit is 1–4096, token IDs must be
below 128256, and context must leave space for generation. Pending output,
faulted/busy state and unusable context produce an error event without writes.
Capacity may stop generation before the requested limit.

Stdout contains one JSON object per line: initial `ready`, `cleared`, `token`
with `id`, `done` with timing/cursors/status, or `error` with a message. Mapping
diagnostics go to stderr. The frontend must inspect done status/reason; a token
stream alone is not proof of successful completion. Hardware cycles are explicitly
named `cycles_mod_2_32`, while host timing handles counter wrap on long runs.

The transport may reopen idle retained generation context so the frontend can
clear it. It rejects active hardware on opening. SIGINT/SIGTERM during generation
request exit after draining the active PL operation; they do not abort AXI traffic.
A closed stdout is tolerated while draining. Normal EOF/quit clears context and
releases the lock. A hardware timeout/failure can still require explicit recovery;
do not start diagnostic clients against an active generation controller.

Host validation compiles the actual C transport with a mock control device and
checks malformed input rejection, JSON output, continuation cursor semantics and
exit clear. Run `.venv/bin/python -m unittest tests.test_token_transport -v`.
This verifies the protocol, not physical inference. The next step is the pinned
PS tokenizer/chat frontend and a physical protocol test after deployment.
