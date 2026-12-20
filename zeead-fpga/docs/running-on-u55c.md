# Running bitnet on the Alveo U55C

Ordered steps from a clean clone to generated tokens on the U55C, for the
professor's machine reached over SSH from EWS.

**The build flow is Kyle's banked flow** (`boards/u55c/vitis/link_banked.sh`, from
`artifacts/u55c-banked16/u55c-banked16.patch` on `upstream/u55c-demo`, merged here). His
build of 4dd5a90 links at 200 MHz (Vitis scaled it to 197.6, routed setup WNS -0.059 ns)
and measured 20 tok/s, 9.88M cycles per token against 10.05M simulated. This branch adds
the 4-lane vector core and the matvec weight prefetch to the same kernel
(`VECTOR_LANES=4`, `WEIGHT_PREFETCH=4096`, `HEAD_INT8=0`); nothing else in the flow
changes. In simulation (full-token run, exactly this configuration, 2026-12-17) those two cut a
generated token from 10,050,072 to **8,104,860 cycles**, generating 11 then 358 as the
CPU reference does (20,163,655 cycles for the whole two-token run; LM head 3,735,458 per
pass, layers ~136-145k).

**That simulated number overstates the prefetch.** On the card (Kyle's image, `demo.sh banked
bench` with the per-channel counters, 8 decode tokens at context 8) the lanes read 537,844,480
beats in 74,481,522 cycles with 0 beats held by an engine and 11,193,233 cycles waiting on
memory: about 0.98 beats per cycle while reading, against the test memory's 0.69. Prefetch
only helps when memory is slower than the core, so it gains nothing on hardware (it stays
in; it costs ~1k LUT). Expected numbers for this build, calibrated on the card's measured
9.31M cycles per token at context 8 and 12.4M at context 32, counting only the vector core
(-1.418M cycles per token in simulation) and the clock, with the card's 1.4% host overhead:

| context | card today (197.6 MHz) | vector core at 197.6 MHz | vector core at 225 MHz |
|---|---|---|---|
| 8 | 20.94 tok/s (9.31M cycles) | 24.7 (7.89M) | 28.1 |
| 32 | 15.67 tok/s (12.4M cycles) | 17.7 (10.98M) | 20.2 |

Eight-dimension weighted V (`WEIGHTED_DIMENSIONS=8`, Kyle's performance-attention-eight)
is in this kernel: it saves another ~247k cycles per token at context 32 (20.2 -> 20.7
tok/s at 225 MHz) and ~141k at context 8 (28.1 -> 28.6). SLR0 post-route at 225 MHz with it:
WNS +0.067 ns, 0 failing, 273,640 LUT, 432.5 BRAM. These are projections, not measurements.

The int8 two-pass head stays out:
it adds 75-87k LUT and the full kernel would need 91-94% of SLR0's LUTs. **Neither
addition has been built or run on the card.**

## What has and has not been run

| step | status |
|---|---|
| 1. `platforminfo` / `xbutil examine` | **never run by us** (needs the card host) |
| 2. fetch, pack, verify the model | run on Windows (2026-12-02); same commands on Linux |
| 3-4. package and link (`link_banked.sh`) | Kyle's flow, run by Kyle on 4dd5a90 (200 MHz, WNS -0.059 ns). **Not run with `VECTOR_LANES=4` / `WEIGHT_PREFETCH=4096`** |
| 4. `v++ --link` | **never run** |
| 5. host `probe` | **never run on a card.** Only `--dry-run` has run |
| 6. host `single` | **never run on a card** |
| 7. host `generate` | **never run on a card** |

What *has* run is simulation, with `tests/full_token_tb.sv` driving the same `bitnet_control`
configuration this kernel wraps, through AXI-Lite only, with the U55C board package:
- 2026-12-16, per-channel images (each lane reads only its own `channelNN.bin`; the
  contiguous projection weights are overwritten with 0xFF so a stray read would fail):
  generated 11 then 358, matching the CPU reference, 10,050,072 cycles per generated token.
- 2026-12-16, **this kernel's configuration** (per-channel images packed with `--int8-head`,
  `VECTOR_LANES=4`, `WEIGHT_PREFETCH=4096`, `HEAD_INT8=1`): 11 then 358 again,
  6,260,508 cycles per generated token.

Cycle counts are against a test memory that stalls reads, not HBM. **Everything from step 4
on is untested by us.**

## Memory map (per-channel build)

| region | HBM address | pseudo-channels | written from |
|---|---|---|---|
| contiguous model (norms, input embeddings, scales) | 0 .. 1,076,318,208 | HBM[0..2] | `build/model/model.bin` |
| KV cache, scratch | up to 1,407,668,224 | HBM[2] | zeroed |
| channel image *i* (*i* = 0..15) | 1.5 GiB + *i* x 512 MiB | HBM[3+*i*] | `build/model/channelNN.bin` |

Lane *i* (`m_axi_chNN`) streams its matvec and LM-head weights from HBM[3+*i*] and is
connected to `HBM[0:3+i]`, one contiguous range as Vitis requires, so it also reaches
scratch. `CHANNEL_BASE` (`40'h0060000000`) and `CHANNEL_STRIDE` (`40'h0020000000`) are
compiled into `boards/u55c/vitis/bitnet_u55c.sv` by `tools/gen_u55c_kernel.py`.

Either channel-image packing works with this kernel. With `HEAD_INT8=0` the RTL reads the
same offsets in both (`rtl/bitnet_channel_pkg.sv` only appends the int8 slice):
- 68,079,616 B (`pack_model --split-only --channels 16`): Kyle's published images;
- 88,731,648 B (`... --int8-head`): needed only for a `HEAD_INT8=1` kernel.

## 1. Confirm the card and platform (seconds) - never run

```bash
source /opt/xilinx/xrt/setup.sh
source /tools/Xilinx/Vitis/2025.2/settings64.sh   # adjust to the install path
platforminfo -l                 # exact platform name, e.g. xilinx_u55c_gen3x16_xdma_3_202210_1
xbutil examine                  # the card's BDF and installed shell
xbutil examine -d <BDF>         # shell name/version must match the platform above
```

Write down the platform name `platforminfo -l` prints; step 4 needs it. If the
installed shell on the card doesn't match the platform, stop: the xclbin won't load.
While here, note the HBM entries in `platforminfo -p <platform>` (memory section). We
assume HBM[0] starts at address 0 (unknown 2 below).

## 2. Model image (minutes, ~1.2 GB download + 1.1 GB output) - run on Windows

```bash
git clone <repo> && cd fpga_transformer && git checkout u55c-port-control
python3 -m venv .venv && . .venv/bin/activate && pip install -r requirements.txt   # numpy only
python -m tools.fetch_model     # .cache/model, SHA-256 checked against model/source.lock.json
python -m tools.pack_model      # build/model/model.bin, 1,076,318,208 bytes
python -m tools.verify_model    # re-checks every tensor against the checkpoint
python -m tools.pack_model --split-only --channels 16 --int8-head
                                # build/model/channel00..15.bin (88,731,648 B each) + channels.json,
                                # embed_int8.bin (330 MB), ~1 min
```

No `torch` is needed for these. If the machine has no internet, copy `build/model/`
from another machine (check `sha256sum build/model/model.bin` against
`image_sha256` in `build/model/manifest.json`, and each `channelNN.bin` against
`channel_sha256` in `channels.json`). Both are needed: the kernel reads norms, input
embeddings and scales from `model.bin`, and every projection and LM-head weight from the
channel images. The split must be 16 channels. The host refuses any other split, because
`rtl/bitnet_channel_pkg.sv` (offsets inside each image) is compiled into the kernel.

## 3-4. Package and link (hours) - Kyle's flow

```bash
export PLATFORM=/path/to/xilinx_u55c_gen3x16_xdma_3_202210_1.xpfm
boards/u55c/vitis/link_banked.sh xo                       # package only -> build/u55c-vitis/run.*/repair/bitnet_u55c.xo
boards/u55c/vitis/link_banked.sh image                    # package and link
boards/u55c/vitis/link_banked.sh link /path/to/bitnet_u55c.xo   # link an existing .xo
```

The script checks that the generated files match `tools/gen_u55c_kernel.py` and the board
spec, packages through `package_kernel.tcl` (which runs `tools/inline_u55c_roms.py` to
inline the ROMs and scope the `BITNET_CHANNEL_*` defines to the files that use them),
repairs the `.xo` register map, links with `connectivity.cfg` (200 MHz) and the
`u55c_kernel_clock.tcl` hook, then checks timing (`check_u55c_timing.py`) and the HBM
connectivity of the image (`check_u55c_banked_image.py`).

What this branch changes in that flow, all through the generator:
- the kernel top passes `VECTOR_LANES=4 WEIGHT_PREFETCH=4096 HEAD_INT8=0 WEIGHTED_DIMENSIONS=8`;
- every one of the 18 masters goes through an `axi_master_slice` (a two-entry register
  slice per AXI channel) at the kernel boundary, so no engine logic drives the HBM
  interconnect combinationally (`BOUNDARY_SLICES` in the generator; ~+9k LUT estimated);
- every `axi_read_stream` registers its output toward the engine (`OUT_SKID`, on under
  `BITNET_CHANNEL_PORTS`);
- `package_kernel.tcl` adds `stream_fifo.sv`, `fp32_cascade_sum_wide.sv`,
  `bf16_vector_core_wide.sv`, `lm_head_int8_pass.sv` and `lm_head_two_pass_lane.sv`;
- `vector_dma.sv` and `lm_head_parallel_dma.sv` now have `BITNET_CHANNEL_*` branches, so
  `inline_u55c_roms.py` gives them the defines too. It now refuses to run if any other RTL
  file has such a branch, since that file would silently build its KV260 version.

**Kernel clock: 225 MHz** (`memory.json`; `tools.gen_board_spec --board u55c` and
`tools.gen_u55c_kernel` carry it into the board package, `connectivity.cfg`
`kernel_frequency=0:225` and `u55c_kernel_clock.tcl`, which constrains the MMCM as 9/4 of
the 100 MHz reference). Out-of-context place-and-route of `bitnet_control` in SLR0, this
configuration: 200 MHz +0.108 ns, 225 MHz +0.001 ns (0 failing endpoints, default
directives), 245 MHz -0.48 to -0.65 ns (route-dominated, placement-spread paths). The
link now runs `phys_opt_design` and a post-route `phys_opt_design` with
`AggressiveExplore`, which recovered 0.19 ns at 245. The shell, interconnect and kernel
ports are not in those runs. If the link misses 225, Vitis scales the clock down on its
own (as it scaled 200 to 197.6). Any rate the MMCM can make from 100 MHz is a
`memory.json` edit; 250 MHz (5/2) is not reachable today.

Expected cost (OOC synthesis, not the link): +8.2k LUT for the vector core,
+0.9k LUT and 32 URAM for the prefetch FIFOs. Both modules had +0.5 ns or better
at 270 MHz alone. Whether the routed kernel still closes at 200 MHz is untested.

## 5-7. Host, in order: probe, single, generate - never run on a card

Kyle's HBM loader and benchmark on `upstream/u55c-demo` are what ran on the card; use them
with the banked image. `tools/u55c_host.py` below predates the banked flow: it reads
`CHANNEL_BASE` from the kernel top, so its addresses follow HBM[3+*i*], but its single
buffer from address 0 has not been tried against the banked connectivity.

The host is `tools/u55c_host.py` (Python + pyxrt, standard library only). pyxrt
ships with XRT; `source /opt/xilinx/xrt/setup.sh` puts it on `PYTHONPATH`. Use
the system `python3` that matches XRT's pyxrt build (not the numpy venv, unless it can
import `pyxrt`). Check with `python3 -c "import pyxrt"`.

Any mode can be rehearsed with no card: add `--dry-run` and it prints every register
access and buffer step it would make.

### 5. probe (seconds)

```bash
python3 tools/u55c_host.py probe --xclbin build/u55c_link/bitnet_u55c.xclbin
```

Loads the xclbin, opens the kernel as `xrt::ip` (user-managed), and reads the identity
registers. Expect `PROBE PASS` with `identity 0x424e5431`, `clock 200000000`,
`model ABI 2`, `ports 18`, and the tick counter advancing. It also lists the xclbin's
memory banks: send that list back, since step 6 picks a bank from it. If probe fails
with the wrong ID or a stopped tick counter, the kernel isn't responding (clock,
reset or the IP name); nothing later will work.

### 6. single token (a few minutes, mostly copying ~2.2 GB)

```bash
python3 tools/u55c_host.py single --xclbin build/u55c_link/bitnet_u55c.xclbin --verify
# channel images elsewhere: add --channel-dir <folder with channels.json and channelNN.bin>
```

Before touching the card, the host checks `model.bin` and the channel images. The split
must be 16 channels of `CHANNEL_IMAGE_BYTES` (from `rtl/bitnet_channel_pkg.sv`), and every
`channelNN.bin` must exist at that size.

It then allocates **one device-only buffer from address 0 to the end of channel 15's
image**: 8 GiB + 15 x 512 MiB + 88,731,648 = 16,731,729,920 bytes, across all 32
pseudo-channels. That one buffer fixes every address the RTL uses. Being device-only, it
has no 15.6 GB host shadow. The host checks the buffer landed at device address 0, then
writes through a 64 MB staging buffer (`bo.copy`): `model.bin` at 0, `channelNN.bin` at
8 GiB + NN x 512 MiB, and zeros over the KV cache and scratch. The gaps between images are
left as they are, since nothing reads them. With `--verify` it reads back every copied
byte of the model and of every image. Then it clears the context, appends prompt
[128000, 9906], sets limit 1 and starts. Expect `TOKEN 11` and `MATCH`. `--dry-run` prints
every copy with its device address.

Failure modes it reports:
- `Buffer landed at 0x...`: unknown 2. The RTL addresses HBM absolutely from
  `DDR_BASE=0`, and the channel images at `CHANNEL_BASE` + *i* x `CHANNEL_STRIDE`. Stop and
  send the address and the probe's memory listing.
- buffer allocation fails: the buffer spans all of HBM except the last ~450 MB, so it
  needs a grouped `HBM[0:31]` bank. If the default pick fails, rerun with `--mem-index N`
  for that entry in the probe listing. If XRT refuses that too, nothing else can be using
  HBM. Send the error and the listing.
- `channels.json is a N-channel split` or `no int8 head slice`: rerun `python -m
  tools.pack_model --split-only --channels 16 --int8-head`. Images packed without
  `--int8-head` are 68,079,616 B and only work with a kernel built with `HEAD_INT8=0`.
- `Context clear failed`: rerun after reloading the xclbin (`xbutil reset -d <BDF>`, or
  reload) with `--skip-clear`, which issues exactly the simulated sequence (no clear,
  valid only on a fresh load). The clear (`0x800 = 3`) is what the KV260 host does on
  every run but it hasn't been simulated in the 16-channel mapping.
- `Generation fault` or a wrong token: send the full output; status and stop reason
  are in it.

### 7. full generation

```bash
python3 tools/u55c_host.py generate --xclbin build/u55c_link/bitnet_u55c.xclbin --max-tokens 2
python3 tools/u55c_host.py generate --xclbin ... --prompt 128000 9906 --max-tokens 32 --results build/u55c_run.json
```

With the default prompt and 2 tokens the expected output is 11 then 358 (`MATCH`).
Longer runs print tokens as they arrive; there's no reference beyond token 2 unless
`build/reference/full_model/results.json` covers the prompt. Decoding to text happens
only if the `tokenizers` package and `.cache/model/tokenizer.json` are present; it's
optional.

The JSON record includes wall-clock seconds and the kernel's cycle counter (mod 2^32).
Per the team's rules, speed is only claimed with exact output plus board timing; see
unknown 3 before reading anything into the number.

**Per-lane counters.** In this build they sit at `0x0a00 + 0x20*port` (ports 0-15 are
the lanes, 16 `vec`, 17 `attn`): +0 read beats, +4 write beats, +8 beats the engine held
off (`rvalid && !rready`, i.e. compute-bound), +0xc cycles with a read outstanding and no
beat (memory-bound), +0x10 AR stalls. `0x0920 + 0x20*port` is the KV260 block and only
covers ports 0-3. `demo.sh`'s `report_banked_reads` uses it for all 16 lanes, so it shows
port 0 again as lane 7, lanes 8-15 as ports 1-8, zeros for lanes 4-6, and never shows
ports 9-15. This branch carries `demo.sh` (from upstream/u55c-demo) with that fixed, the
held/wait sums printed, a 225 MHz nominal clock accepted, and `BITNET_XCLBIN=<path>` to
run a locally linked image instead of the pinned one.
Port 0 legitimately reads 83,520 beats per token more than the others: the shared
quantizer loads each projection's activation over lane 0 (30 x (6 x 320 + 864) beats).

## Known unknowns

1. **SystemVerilog top packaging** and 2. **the flat HBM address map** are settled by
   Kyle's build: the SV top packaged and linked, and the kernel read HBM[*n*] at
   *n* x 512 MiB with `DDR_BASE=0`, generating correct tokens.
3. **Bandwidth is not measured.** Weight streaming is now spread across 16
   pseudo-channels (HBM[3..18], one per lane, ~14 GB/s each). That is most of the
   traffic, but the vector engine, attention, KV cache, scratch and the contiguous model
   still share HBM[0..2]. Simulation says nothing about HBM: its memory model is not HBM
   and has no switch. Do not read a token rate into the first run.
4. **The `.N` switch-port suffix in `connectivity.cfg`** (`HBM[0:31].16`) has never been
   through `v++`. If the link rejects it, use `connectivity_global.cfg` (step 4).

Smaller unknowns, for the record:
- pyxrt API names (`pyxrt.ip`, `bo.address()`, `xclbin.get_mems()`) are from the XRT
  documentation and not run here. If a call is missing in the installed XRT version,
  the error names it; the C++ `xrt::ip` API has the same calls.
- The `0xf000+8i` pointer arguments in `kernel.xml` only exist to bind each `m_axi` to
  memory. The host never writes them (the RTL returns an error for those addresses).
- There's no DDR test engine on this build (`m_axi` isn't exported). Don't try the KV260
  `ddr_bench`.
