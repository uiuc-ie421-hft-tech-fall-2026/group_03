# Physical validation after the SLEEF build

The host-prepared bundle is `build/sleef_validation`. Its
[preparation receipt](results/sleef-validation-preparation-2026-09-12/preparation.json)
binds 367 attention fixtures, 30 isolated-layer input sequences of 134 positions,
the audited autonomous-generation sequence and a FIFO prompt. The receipt is
explicitly **not** a physical pass. It targets firmware source `01b8d88`.

The frozen full build from `01b8d88` completed in `.cache/sleef-worktree`.
Source/artifact verification and packaging pass; final 100 MHz setup/hold are
+0.014/+0.009 ns. Session 65087 has exited. The verified package is ready at
`.cache/sleef-worktree/build/firmware/bitnet-control`; it is now deployed with
passing control smoke. Model reload/readback and all 367 attention fixtures
pass, including three expected-error fixtures; 14 rejected descriptors also
pass. All 30 layers match 134 CPU-trace positions each (10,291,200 BF16 values).
The fresh 8/32/128-token profile passes its independent CPU audit: all 27
choices match, including positions 133–135. The two 512-token repeats also match, all nine distinct choices pass the CPU
audit through position 519, and final model readback passes. Autonomous generation passes all
five scenarios (23 IDs and 7680 hidden values); the two-second FIFO hold
preserves the same 32 outputs as immediate streaming.
[Build evidence and package identity](sleef-integration.md).

## Recovery, transfer and activation

Follow [board recovery](board-recovery.md) first. SSH is
`ssh -o ConnectTimeout=8 ubuntu@kria.local`; the authorized development SSH/sudo
password is `uiuc1234`. Restore the safe `ps/generation_backpressure.c` from this
checkout; the remote copy may still contain the unsupported invalid-MMIO mode.
Transfer the current tracked PS sources and needed tools, then compile on the
board. Do not transfer host-native executables as board programs.

Copy the prepared bundle and the verified package into `/home/ubuntu/bitnet/build`.
For example, on the host after packaging:

```bash
scp -o ConnectTimeout=8 -r build/sleef_validation ubuntu@kria.local:/home/ubuntu/bitnet/build/
ssh -o ConnectTimeout=8 ubuntu@kria.local mkdir -p /home/ubuntu/bitnet/build/sleef_firmware
scp -o ConnectTimeout=8 -r .cache/sleef-worktree/build/firmware/bitnet-control ubuntu@kria.local:/home/ubuntu/bitnet/build/sleef_firmware/
```

On the board, from `/home/ubuntu/bitnet`:

```bash
set -e
make -C ps control_smoke generation_backpressure layer_sequence_probe attention_bench generation_bench token_transport model_load
sudo python3 tools/board_deploy.py build/sleef_firmware/bitnet-control
sudo ps/control_smoke
sudo python3 tools/board_model.py load build/model --results build/sleef_validation/model-load.json
sudo python3 tools/board_model.py verify build/model --results build/sleef_validation/model-before.json
```

Record the current boot ID and installed package manifest with results. Prior
DDR receipts do not establish residency after a reboot. Stop on failed activation,
smoke or model verification. Serialize all physical clients through the UIO lock.

## Arithmetic and generation gates

Run on the board with `set -e` and no interactive chat holding context:

```bash
sudo python3 tools/board_attention.py build/sleef_validation/attention build/sleef_validation/attention-results.json
for layer in 3 28 {0..2} {4..27} 29; do
  sudo ps/layer_sequence_probe "build/sleef_validation/layers/layer${layer}.bin" \
    "build/sleef_validation/layers/layer${layer}.capture.bin" \
    "build/sleef_validation/layers/layer${layer}.json"
done
sudo python3 tools/board_generation.py build/sleef_validation/generation build/model build/sleef_validation/generation-results.json
sudo ps/generation_backpressure build/sleef_validation/fifo-prompt.txt > build/sleef_validation/fifo-results.jsonl
sudo python3 tools/board_model.py verify build/model --results build/sleef_validation/model-after.json
```

After attention succeeds, use `tools.attention_profile` on its result as described
in the [measurement plan](performance-measurements.md).

Copy raw outputs back to the matching host `build/sleef_validation` directory.
Do not overwrite the original CPU trace. Compare isolated layers on the host:

```bash
.venv/bin/python -m tools.context_layer_probe compare --directory build/sleef_validation/layers --layers {0..29} --positions 134
```

The comparator now exits nonzero on any numerical mismatch, while retaining
`comparison.json` and mismatch examples. Hardware completion alone is insufficient.
A failed layer should trigger stage diagnosis before broader performance claims.
The loop deliberately starts with the previously failing layers 3 and 28.

## Fresh profile and independent full-model audit

After numerical and model-integrity checks, measure on the board:

```bash
sudo .chat-venv/bin/python -m tools.generation_profile --contexts 8 32 128 --decode-tokens 8 --repeats 2 --results build/sleef_validation/context-profile.json
```

Copy the profile to the host, then run:

```bash
.venv/bin/python -m tools.context_reference_audit build/sleef_validation/context-profile.json --output build/sleef_validation/context-reference
```

Require the new physical history to match the unchanged CPU/exact-head oracle,
including continuation through and beyond position 133. Do not reuse the old
failing profile as evidence for new firmware. If it passes, extend context and
continuation coverage and collect the remaining bandwidth/utilization/stall
measurements against the then-current project goals. Valid capacity, EOS, restart and reset coverage remained
open; deliberate rejected raw MMIO writes stay in simulation.

These are the next execution steps, not a completed end-to-end acceptance claim.
