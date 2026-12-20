#!/usr/bin/env bash
# One-command chatbot entry point on the configured KV260.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    cat <<'HELP'
Usage: ./chat.sh [--full-validation] [--max-new-tokens N] [--irq-timeout-ms N] [--prompt TEXT] [--results PATH]
Initialize the FPGA, load/verify the model, then start BitNet chat.
Default reuses a verified resident model on the same boot when identity matches.
--full-validation forces reload and full readback; use after suspected corruption.
Each response reports tokens, first-token latency, decode tok/s and context use.
Interactive commands: /reset, /quit. Requires the configured KV260 release bundle.
HELP
    exit 0
fi
if (( EUID != 0 )); then
    exec sudo -- "$PWD/chat.sh" "$@"
fi
model_mode=reuse
if [[ ${1:-} == --full-validation ]]; then model_mode=full; shift; fi
exec 9>/run/lock/bitnet-chat-launch.lock
flock -n 9 || { echo 'Another chatbot launch is active.' >&2; exit 1; }
for path in build/firmware/bitnet-control/manifest.json build/model/model.bin build/model/manifest.json build/tokenizer/tokenizer.json; do
    [[ -f $path ]] || { echo "Missing release asset: $path" >&2; exit 1; }
done
if [[ ! -x .chat-venv/bin/python ]]; then
    python3 -m venv --without-pip .chat-venv
    .chat-venv/bin/python build/pip.pyz install --no-index --require-hashes \
        --find-links build/chat_wheels -r requirements-chat-board.lock
fi
.chat-venv/bin/python -c 'from tools.chat_tokenizer import ChatTokenizer; ChatTokenizer("build/tokenizer")'
make -s -C ps control_smoke token_transport model_load
printf 'Checking reserved memory...\n'
python3 -m tools.board_memory verify
printf 'Initializing FPGA...\n'
python3 -m tools.board_deploy build/firmware/bitnet-control
ps/control_smoke
printf 'Loading and verifying model...\n'
python3 -m tools.board_model_cache build/model --mode "$model_mode" --results build/chat-model-load.json
printf 'Ready.\n'
exec .chat-venv/bin/python -m tools.chat "$@"
