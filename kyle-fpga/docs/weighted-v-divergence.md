# Weighted-V divergence in the context-128 chat trace

The token mismatch at position 133 is preceded by a reproducible local
weighted-V rounding difference at **layer 7, position 15, query head 10,
element 84** (indices are zero-based). The recorded serial RTL produces BF16 `0x3fa2`;
the unchanged CPU reference produces `0x3fa1`. This is an open correctness
issue on the deployed firmware. The [replacement branch](weighted-v-reduction-fix.md)
now passes simulation and CPU contract tests; routed/physical validation remains.

## Evidence chain

1. Re-executing the agreed 134-token prefix on CPU captures all layer outputs
   and KV entries. Its final normalized hidden vector matches the earlier
   independent audit exactly, validating this trace's scheduling.
2. A physical replay captures all valid KV prefixes and retained scratch under
   the normal transport lock. Layers 0–2 match CPU across every captured key and
   value. Layer 3 first differs at position 110; a separate earlier-position
   difference appears in layer 8 at position 15. These observations locate
   candidates, not an arithmetic cause by themselves.
3. Isolated physical layers receive CPU-verified input vectors and build their
   own sequential KV state over positions 0–15. All 144 layer commands complete
   normally. Layers 0–6 and 8 match CPU output exactly at all positions. Layer 7
   matches through position 14, then differs in 1786 output elements at 15.
4. Unchanged CPU module hooks match the validated layer trace. Comparing retained
   PL intermediates finds exact input norm, Q/K RoPE and V. The first difference
   is one element of the attention output before sub-normalization. It propagates
   through output projection and FFN; later mismatches are not separate diagnoses.
5. Reconstructed CPU attention exactly matches the hook. The explicit serial
   model matches CPU logits and probabilities but differs in that one weighted-V
   output, matching physical PL exactly. A standalone RTL simulation fed the
   captured probabilities/V and unmodified CPU expectations fails at command 10,
   output beat 10 with precisely `0x3fa2` versus `0x3fa1`.

At the failing coordinate, the exact sum is 1.2617186903953552. Serial FP32
accumulation reaches 1.26171875 (`0x3fa18000`), a BF16 rounding midpoint, which
rounds to `0x3fa2`. CPU returns `0x3fa1`. Exact accumulation and an experimental
reversal of adjacent summation pairs both match CPU on this captured case.
Neither establishes a general replacement contract: a separate experiment with
reversed pairs still leaves four mismatches in the existing synthetic context
4096 workload. Keep its unresolved numerical coverage visible.

The [runtime log](results/context-kv-2026-09-12/onednn.log) identifies
`brg_matmul:avx512_core_bf16` for the captured `20x1x16 : 20x16x128` operation.
[PyTorch 2.8 CPUBlas source](https://raw.githubusercontent.com/pytorch/pytorch/v2.8.0/aten/src/ATen/native/CPUBlas.cpp)
contains the BF16 oneDNN dispatch path. Derive and validate the relevant reduction
behavior before implementing a replacement; do not change CPU expectations to
hide this failure. After fixing RTL, rerun this case, broad weighted-V arithmetic
and protocol tests, full layer/generation regressions, routed timing, physical
layer 7 and the complete failing chat trace.

## Reproduce

The [context audit](context-reference-audit.md) supplies the failing history and
reference vectors. From the host:

```bash
.venv/bin/python -m tools.context_layer_trace
.venv/bin/python -m tools.context_layer_probe prepare
.venv/bin/python -m tools.sim_weighted_v_repro
```

The archived serial-RTL run exits unsuccessfully with the captured CPU mismatch.
The replacement branch passes this command. Its unchanged expectations are preserved in the small tracked
[weighted-V case](results/context-kv-2026-09-12/weighted-v-case.npz).

Copy the updated `tools/context_hidden_capture.py` to Kria. With the installed
chat transport, run from `/home/ubuntu/bitnet`:

```bash
sudo .chat-venv/bin/python -m tools.context_hidden_capture \
  build/context-power-profile.json --context 128 --continuation 6 --kv \
  --output build/context-kv-capture
sudo python3 tools/board_model.py verify build/model \
  --results build/context-kv-model-after.json
```

Copy the capture directory to host `build/context_kv_capture`, then run
`.venv/bin/python -m tools.context_kv_compare build/context_kv_capture`.
Only valid KV prefixes are read; unused entries are excluded. The capture tool
performs no tensor math and releases context after the read-only snapshot.

For isolated layers, copy `ps/layer_sequence_probe.c` and `ps/Makefile` to the
board's `ps/`, and host `build/context_layer_probes/layer*.bin` to the board's
`build/context_layer_probes/`. On Kria:

```bash
make -C ps layer_sequence_probe
sudo -v
for layer in 0 1 2 3 4 5 6 7 8; do
  sudo ps/layer_sequence_probe \
    build/context_layer_probes/layer${layer}.bin \
    build/context_layer_probes/layer${layer}.capture.bin \
    build/context_layer_probes/layer${layer}.json || break
done
sudo python3 tools/board_model.py verify build/model \
  --results build/context-layer-probes-model-after.json
```

Copy the resulting JSON/capture files back to host `build/context_layer_probes`:

```bash
.venv/bin/python -m tools.context_layer_probe compare
.venv/bin/python -m tools.context_stage_compare
```

These are diagnostic inputs, not a PS inference path. The public layer engine
computes every operation and writes each position's KV. Inputs and outputs are
checked against the validated CPU trace. The probe captures its `0x26000`-byte
workspace plus 5120 output bytes per position. Large raw captures and CPU traces
remain in ignored `build/`; archived reports contain their hashes.

## Archived results

[CPU trace](results/context-kv-2026-09-12/cpu-trace.json),
[KV capture](results/context-kv-2026-09-12/kv-capture.json),
[KV comparison](results/context-kv-2026-09-12/kv-comparison.json),
[isolated layers](results/context-kv-2026-09-12/isolated-layer-comparison.json),
[stage comparison](results/context-kv-2026-09-12/stage-comparison.json), and
[RTL regression](results/context-kv-2026-09-12/rtl-repro.json) with
[log](results/context-kv-2026-09-12/rtl-repro.log).
Both [post-KV](results/context-kv-2026-09-12/context-kv-model-after.json) and
[post-layer](results/context-kv-2026-09-12/context-layer-probes-model-after.json)
model checks pass all 1,179,783,168 bytes on the same boot. Firmware is unchanged.

[Source and artifact provenance](results/context-kv-2026-09-12/provenance.json)
binds the remote diagnostic executable, sources, firmware and archived reports.
Nine focused host tests pass; the directed RTL test is intentionally recorded
as a failure until the implementation matches its unchanged CPU expectation.
