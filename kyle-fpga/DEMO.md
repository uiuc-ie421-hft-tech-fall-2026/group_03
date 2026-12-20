# BitNet demo on hft03

Clone the public demo branch over HTTPS from the Guacamole terminal on `hft03`. The script selects `0000:83:00.1`, the U55C user function on that machine.

```bash
git clone -b u55c-demo https://github.com/kyleStadler1/fpga_transformer.git u55c-demo
cd u55c-demo
```

The branch includes the 200 MHz image at `artifacts/u55c/bitnet.xclbin`. When run as a standalone file, `demo.sh` can also fetch its pinned image over HTTPS.

## Update an existing checkout

If you already ran `prepare-model.sh` successfully, use your existing clone and model. Confirm your group has the card, then run these commands in `~/u55c-demo`.

```bash
git pull --ff-only
bash demo.sh
```

The full run includes the register probe. Look for `BOS smoke PASS` and `Hello demo PASS` after the model readback check.

## First card test

Confirm your group has the card before running the probe. The probe loads the user image through XRT.

```bash
source /opt/xilinx/xrt/setup.sh
bash demo.sh probe
```

Expect `PROBE PASS`, with `ID=0x424e5431`, model ABI `2`, and two different tick values. The script checks the live shell interface UUID and the image's SHA-256. Then it compiles a small C++17 host using the installed XRT headers and library, loads the `.xclbin`, and reads the user-managed BitNet compute unit. It exits after the register check in `probe` mode. The lab host needs `g++` and the XRT development files. [Image build and verification](artifacts/u55c/BUILD.md)

## Run the demo

Prepare the model directly on `hft03`. The script downloads the pinned public checkpoint and NumPy over HTTPS, packs the ABI 2 model with the repo's packer, and verifies the output checksum. It works with the lab's Python 3.10 and uses the clone's local cache. Allow about 3 GB of free space for the checkpoint, model, and dependencies.

```bash
bash prepare-model.sh
bash demo.sh
```

`Ready: build/model/model.bin` confirms that the 1,076,318,208-byte model matches SHA-256 `757310a0169c55a4c42ab3ba96cb7a098cb6be8e4afc6df25d92c39057a6008e`. If you already have this file, place it at `build/model/model.bin` using the lab's approved transfer option. If the model is already on `hft03` at another path, set `BITNET_MODEL` to that file when running `demo.sh`. Keep the model out of Git.

The default run checks both file hashes, loads and probes the kernel, allocates the shared HBM group at device address zero, and uploads the model while reserving space for KV cache and scratch. It verifies the model by reading it back over PCIe. It then clears context, sends the prompt token IDs, sets a limit and reads the FPGA's output FIFO. The script compares the returned tokens, positions, and completion status with the reference, then clears context at the end.

| Input tokens | FPGA output expected |
| --- | --- |
| `128000` (BOS) | `11` and `BOS smoke PASS` |
| `128000 9906` (BOS + `Hello`) | `11`, `358` and `Hello demo PASS` |

Keep the terminal output for the presentation. It includes the tokens read from the hardware, stop reason, and FPGA cycle count. The fixed prompts exercise live inference and token feedback. The demo displays token IDs.

If the run completes with a token mismatch, keep the decoder and vocabulary-head summaries and the three BF16 scratch fingerprints. For the BOS smoke test the pinned reference has head token `11`, logit `0x4130`, and `128256` rows. The expected FNV-1a values are `b7c3e91b698483c0` for decoder ping after layer 29, `0d3d6fdc77581822` for pong after layer 28, and `f26e5521d14dd18c` for the final normalized hidden vector. Compare these values before changing the image or model.

## Compare decode throughput with the Kria

```bash
bash demo.sh bench
```

The benchmark runs both smoke tests, then reuses the model in HBM for the same synthetic prompts used in the board-verified Kria RC7 profile. At each context length it generates one token to prefill, times eight continuation tokens, verifies every output ID, and averages two repeats. Compare the reported decode tokens/s with the Kria's **9.479** at context 8 and **8.472** at context 32. The timed interval includes the host's generation command and token reads. Report model upload and prefill separately. [Kria comparison data](docs/results/rc7-exp2-board-2026-10-08/clean-comparison.json)

## Run the 16-lane image

When your group has the card on `hft03`, run these commands from the demo checkout.

```bash
git pull --ff-only
bash demo.sh banked bench
```

The first run splits the existing ABI 2 `model.bin` into sixteen checksum-verified weight files under `build/model/banked16`. Allow 1.1 GB of additional disk space. The script loads the new user image, confirms the 18 AXI interfaces, and uploads and reads back the model and all 16 weight images. The contiguous model, KV cache, and scratch use HBM banks 0–2. Weight lane 0 uses HBM bank 3, through lane 15 on bank 18.

The banked run checks the same BOS, Hello, and Kria benchmark token IDs. `Context 8` and `Context 32` report the mean continuation speed. `Weight-lane accepted read beats` prints the sixteen lane counters and their aggregate read rate over the host generation interval. These counters include shared operand reads through the lane interfaces. The RTL clock register reports the nominal 200 MHz target. Vitis packaged this image at 197 MHz after automatic scaling. For comparison, the four-lane build measured **8.962** and **7.861** decode tok/s. [Banked image build](artifacts/u55c-banked16/BUILD.md)

`bash demo.sh banked` runs just the smoke tests. `bash demo.sh bench` runs the four-lane benchmark and loads its image. Use one runner at a time on the shared card.

## Chat in English

```bash
bash demo.sh chatbot
```

At `You:`, type a message such as `What is a transformer?` The host formats and tokenizes your prompt with the pinned BitNet assets. The U55C generates up to 32 tokens per turn, and the host streams the decoded reply. Each response reports first-token latency and decode throughput. The first run downloads and verifies the tokenizer and its Python dependencies in the local build cache. The model stays in HBM for the session. Use `/reset` to start a fresh conversation or `/quit` to exit.

To set a different per-reply limit, run `bash demo.sh chatbot 64`. The limit can be 1 to 4096. An end-of-text token or a full context can stop a reply earlier.
