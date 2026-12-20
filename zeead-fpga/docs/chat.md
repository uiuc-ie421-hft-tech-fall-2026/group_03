# PS tokenizer and FPGA chatbot

`tools/chat.py` formats prompts with the model's pinned chat template, tokenizes
them locally and streams text decoded from PL-selected IDs. Its child process,
`ps/token_transport`, owns UIO and sends only generation commands. Neither module
loads inference weights into a software model or computes transformer operations.
Physical greeting and two-turn chat now pass; see
[the deployed chatbot](autonomous-deployment.md).

Install host test dependencies with `requirements-chat.txt`. Tokenizer assets
come from `tools.fetch_model` and are checked against `model/source.lock.json`
before loading. The raw `Hello, world!` fixture reproduces IDs
`[128000,9906,11,1917,0]`. The pinned formatted `Hello!` prompt reproduces
`[1502,25,22691,0,128009,72803,25,220]` on both host and Kria.

The template renders role-prefixed messages with `<|eot_id|>` and an assistant
generation prefix. Its formatted output is tokenized with `add_special_tokens=False`
to avoid an additional BOS postprocessor, matching the documented
[chat-template workflow](https://huggingface.co/docs/transformers/chat_templating).
The native [Tokenizer API](https://huggingface.co/docs/tokenizers/api/tokenizer)
loads the local JSON and decodes output IDs; no model hub calls are used at runtime.

Across turns, preserve generated token IDs and KV state exactly. If generation
stops at its length limit rather than an EOS, append `<|eot_id|>` before the next
user message. Never decode/trim/re-tokenize earlier output and assume the old KV
cache still matches. Incremental display withholds an incomplete trailing UTF-8
replacement character until subsequent tokens complete it.

## Board dependency setup

The board uses Python 3.10. Reproduce its offline wheel set from the host:

```bash
.venv/bin/python .cache/pip.pyz download --only-binary=:all: --require-hashes \
  --platform manylinux2014_aarch64 --python-version 310 --implementation cp \
  --abi cp310 --abi abi3 --dest build/chat_wheels -r requirements-chat-board.lock
```

Then run `.venv/bin/python -m tools.kria_control push-chat`. It verifies the
tokenizer asset hashes and exact wheel set before transfer, compiles the token
transport, installs the locked dependencies offline and checks known chat token
IDs on Kria. This command has been verified on the current board. Use `--assets`
if the pinned files are outside `.cache/model`.

For the equivalent manual setup, transfer that directory, `.cache/pip.pyz` and `requirements-chat-board.lock` to
`/home/ubuntu/bitnet/build/`. Transfer `chat.py` and `chat_tokenizer.py` to its
`tools/`, and the three locked files `tokenizer.json`, `tokenizer_config.json`,
`generation_config.json` to `build/tokenizer/`. The normal firmware/software push
provides model source lock and compiled token transport. Install on Kria:

```bash
cd /home/ubuntu/bitnet
python3 -m venv --without-pip .chat-venv
.chat-venv/bin/python build/pip.pyz install --no-index --require-hashes \
  --find-links build/chat_wheels -r build/requirements-chat-board.lock
```

The wheel set has been installed and tokenization checked on Kria. Its hashes are
archived in [the dependency receipt](results/chat-wheels-2026-09-12.json).

## Run after autonomous firmware validation

Verify/load the resident model with the existing board workflow before chat.
Then run on Kria with autonomous generation firmware (currently `0x7fff`;
the earlier `0x3fff` firmware also supports this interface):

```bash
cd /home/ubuntu/bitnet
sudo .chat-venv/bin/python tools/chat.py --max-new-tokens 32
sudo .chat-venv/bin/python tools/chat.py --prompt 'Hello!' --max-new-tokens 8 \
  --results build/chat-results.json
```

Interactive commands are `/reset` and `/quit`. Context capacity is 4096 total
tokens; full context stops generation and requires reset. The initial mode is
deterministic greedy generation. Ctrl-C/exit can wait for the active PL command
to drain before the transport clears state and releases UIO.

`--results` saves submitted IDs, generated IDs, text and completion metrics. This
alone is not a CPU correctness comparison. Completion records now also expose
`clock_hz` and `last_head_cycles` for the [context/power profiler](context-performance.md).
Host tests cover pinned formatting,
Unicode, modified-asset rejection and the Python/C protocol using a mock device:

```bash
BITNET_TOKENIZER_ASSETS=.cache/model .venv/bin/python -m unittest \
  tests.test_chat tests.test_token_transport -v
```
