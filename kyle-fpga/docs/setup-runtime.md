# Prepare runtime assets from a fresh clone

The release archive includes the ABI-2 model image, tokenizer files, the exact
hash-locked ARM64/Python 3.10 wheel set, and a pinned `pip.pyz`. These are
generated locally under ignored `.cache/` and `build/` paths. No machine-specific
home directory is used.

## Host preparation

Start from the intended release commit and install the small host-side packing
dependency:

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
```

If the host Python package does not provide `ensurepip`, create the venv
without pip, then bootstrap the pinned zipapp directly with Python's standard
library before installing the host packing dependency:

```bash
python3 -m venv --without-pip .venv
.venv/bin/python -c 'from tools.prepare_release_assets import _download_pip; _download_pip(".cache/pip.pyz")'
.venv/bin/python .cache/pip.pyz install -r requirements.txt
```

Prepare all runtime assets with one command:

```bash
.venv/bin/python -m tools.prepare_release_assets --python .venv/bin/python
```

This downloads the checkpoint pinned by `model/source.lock.json` (about 1.18 GB)
and the small tokenizer/configuration files, verifies their byte counts and
SHA-256 digests, and packs the checkpoint explicitly as model ABI 2. The same
command downloads a SHA-256-pinned pip 25.1.1 zipapp and uses the requirements
lock to fetch only binary wheels for CPython 3.10 on `manylinux2014_aarch64`.
It checks the exact dependency set and each wheel hash before staging them in
`build/chat_wheels/`. On a rerun, a fully verified ABI-2 image and exact wheel
set are reused. A nonempty output that does not match the current pinned
contract is preserved and rejected; choose a new output path to keep that data.

To pack an already cached, hash-verified checkpoint without contacting the
model host, pass `--reuse-model`; the packer checks it against
`model/source.lock.json`. The output paths can be changed with `--model-dir`,
`--model-output`, `--wheels-output`, and `--pip-output` for a separate staging
tree. `tools.release_bundle` reads only the default `.cache/model`,
`build/model`, `build/chat_wheels/`, and `.cache/pip.pyz` locations, so use the
defaults when creating its archive.

Before building an archive, complete the hardware build and ensure its receipt
matches the checked-out source. Then:

```bash
.venv/bin/python -m tools.release_bundle build \
  --firmware-build . \
  --output build/releases/bitnet-kv260-rebuild.tar
.venv/bin/python -m tools.release_bundle verify \
  --output build/releases/bitnet-kv260-rebuild.tar
```

The builder verifies the ABI-2 image, pinned tokenizer files, exact ARM64 wheel
hashes, firmware manifest and build receipt. It refuses to overwrite an
existing archive. Keep the printed archive SHA-256 with the release materials.

## Offline setup on the configured Kria image

On the host, write a checksum sidecar using the archive basename, then copy
both files to the configured board:

```bash
(cd build/releases && sha256sum bitnet-kv260-rebuild.tar > bitnet-kv260-rebuild.tar.sha256)
scp build/releases/bitnet-kv260-rebuild.tar build/releases/bitnet-kv260-rebuild.tar.sha256 ubuntu@kria.local:~/
```

On the board, verify before extraction and choose a new empty installation
directory (`mkdir` deliberately fails if it already exists):

```bash
cd ~
sha256sum --check bitnet-kv260-rebuild.tar.sha256
mkdir bitnet-release
tar -xf bitnet-kv260-rebuild.tar -C bitnet-release
cd bitnet-release
python3 -m tools.release_bundle verify --output ../bitnet-kv260-rebuild.tar
./chat.sh --max-new-tokens 8 --prompt 'Hello!'
./chat.sh
```

`release_bundle verify` uses only the Python standard library and verifies
every member against the archive manifest. The checksum sidecar verifies the
transfer; retain the original host checksum as the trusted comparison.

The release bundle contains its runtime Python assets, so first launch creates
`.chat-venv` and installs from the bundled wheels with networking disabled.
The configured reserved-memory device-tree setup and the supplied KV260
firmware are required. This describes runtime setup on that image; it does not
create or install an operating-system image. `./chat.sh --full-validation`
forces complete model reload and readback; the normal launcher may reuse a
validated resident image on the same boot.

To activate only the FPGA from an installed bundle (model loading/chat remain
separate), run:

```bash
sudo python3 -m tools.board_memory verify
sudo python3 -m tools.board_deploy build/firmware/bitnet-control
make -C ps control_smoke
sudo ps/control_smoke
```

The deployer verifies package hashes, checks the PS input clock, installs
`.bit.bin`/`.dtbo`/`shell.json` under `/lib/firmware/xilinx/bitnet-control`,
and uses `xmutil` to activate the design. A raw `.bit` alone is not the
Linux deployment package. Do not access model DDR before the memory check passes.
