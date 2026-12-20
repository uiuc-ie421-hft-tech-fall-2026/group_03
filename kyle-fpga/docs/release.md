# Release status: RC5 candidate and stable RC4

## RC5 burst64 candidate on `performance-rc5`

RC5 is the selected performance candidate on its separate branch; `main` remains
stable RC4. Matched short board comparisons measured **6.6109645 tok/s** at 8
input tokens (+2.3836%) and **5.5302132 tok/s** at 32 (+2.0877%). Exact-token
checks, three hidden captures, and full model readback passed. Timing is setup
**−0.132 ns**, hold **+0.001 ns**, pulse width **+1.000 ns** at 200 MHz: short
board-validated under the documented allowance, **not timing-closed**.

The archive and fresh-directory installation passed on the configured board
in `~/bitnet-v1-rc5`, including cold model load/readback, warm reuse, chat,
reset/quit and statistics. Run `cd ~/bitnet-v1-rc5 && ./chat.sh`.
Cold model validation took 173.681 s; warm model reuse took 0.055 s.
This does not qualify a freshly flashed OS or operation across temperatures. The matching host Vivado project is
`.cache/performance-rc5-worktree/build/control/project/bitnet_control.xpr`.
[RC5 board evidence and manifest](results/rc5-burst64-2026-10-07/README.md).

## Stable RC4 offline release

RC4 is accepted at **200 MHz** under the user's small setup-margin allowance:
setup **-0.208 ns**, hold **+0.010 ns**. It is board-validated, not timing-closed.
Exact autonomous tokens/hidden states, matched profiles, fresh offline install,
FPGA initialization, full model readback and chat/reset/quit all passed.
Matched decode is **6.460 tok/s (+76.6%)**, TTFT **0.608 s**.
[Acceptance and raw evidence](results/rc4-board-2026-09-25/README.md).

On Kria:

```bash
cd ~/bitnet-v1-rc4
./chat.sh
```

The launcher initializes FPGA/model and prints per-response statistics.
Use `/reset`, `/quit`, or `./chat.sh --max-new-tokens 8 --prompt 'Hello!'`.
First launch installs bundled dependencies and verifies the full model; the
measured cold model initialization took 216.9 s. Later launches reuse verified
resident weights when boot/file identity matches. `--full-validation` forces
reload/readback. RC3 rollback: `cd ~/bitnet-v1-rc3 && ./chat.sh`.

Archive: `build/releases/bitnet-kv260-v1-rc4.tar`, source `ef6128b`. SHA256:
`2b5614178cbc96007ccf6dff63cc7b5c782687699fbaefdccd78d2d50a061cd0`.
All 1,468 members verified on Kria before extraction; all 15 packages installed
offline. Final acceptance is separate from the archive's packaging checkpoint
and supplied as `RELEASE_ACCEPTANCE.md` beside the installed launcher.

To reproduce, use `python -m tools.release_bundle build --output <new-path.tar>`
from a clean RC4 checkout with the verified firmware/model/tokenizer/wheels.
The builder refuses overwrites and verifies source/artifact/asset hashes.
The matching Vivado project remains in the host RC4 worktree; see
[Vivado handoff](vivado-handoff.md). Prompts in this round are capped at 32
input tokens; RC4 has not been requalified at long context or across temperatures.

For complete fresh-host/board instructions, follow [host setup](setup-host.md),
[OS setup](setup-kria.md), and [runtime preparation](setup-runtime.md).
Historical RC3 rollback evidence is retained in
[its acceptance receipts](results/rc3-release-2026-09-25/README.md).
