# Layer-17 RMSNorm defect and candidate correction

The first full-token failure is isolated to layer 17's input RMSNorm. A physical
single-layer probe uses the exact captured layer-16 output, reproduces the
same 935 layer-output differences and finds the first 17 BF16 differences at
input normalization. Its later mismatches follow from that changed input.
Full model readback passes before and after the probe.
[Probe evidence](results/layer17-probe-2026-09-12.json) and
[retained physical workspace](results/layer17-probe-capture-2026-09-12.bin).

The original physical input-normalization output exactly matches the historical
serial model, retained as `tools.rms_reduction_audit.serial_norm`.
The serial square sum is 34,960,179,200;
the pinned CPU sum is 34,960,134,144. The resulting FP32 means differ too:
13,656,320 versus 13,656,302. This changes BF16 rounding and downstream
projections. The input bytes, tensor addresses and capture window are verified.

The pinned [PyTorch sum kernel](https://github.com/pytorch/pytorch/blob/v2.8.0/aten/src/ATen/native/cpu/SumKernel.cpp)
uses a cascade reduction. Its dispatch uses AVX2 rather than AVX512 for this
kernel. For the supported lengths, the required order uses eight lanes, four
streams, sixteen-row chunks, then ordered stream/lane combination. The local
`DispatchStub.h` corroborates the AVX512 fallback.

`python -m tools.rms_reduction_audit` implements a candidate matching order and
checks 287 rows: all thirty input normalizations and final norm for five tokens,
the available full intermediate traces and synthetic boundary lengths. It has
zero FP32 sum or BF16 norm differences against pinned PyTorch; the serial model
has 46 BF16 differences across those cases.
[Candidate evidence](results/rms-reduction-audit-2026-09-12.json).

The standalone `rtl/fp32_cascade_sum.sv` implements this order with two banks
of 32 FP32 accumulators and a shared two-stage adder. It passes 1,021 comparisons
against pinned PyTorch: every aligned length 8–6912, 155 full-model hidden rows,
and zero/constant rows. Tests also cover stalled input, busy command rejection,
held completion and active reset. Reproduce with
`.venv/bin/python -m tools.sim_cascade_sum`.
[Standalone RTL evidence](results/cascade-sum-2026-09-12.json).

The vector engine now uses this module with an elastic two-stage square
pipeline that holds pending values during cascade flushes. The software
numerical model follows the same order; independent CPU traces are unchanged.
The layer-17 vector regression can be run with
`.venv/bin/python -m tools.sim_vector --layer 17 --reference build/reference/layer17_probe`.
The corrected design now passes routed 100 MHz timing (WNS +0.320 ns,
WHS +0.012 ns) and is deployed. The independent physical layer-17 probe matches
all sixteen retained stages, including input RMSNorm and final layer output;
full model readbacks pass before and after. The five-token decoder benchmark
also passes all 985,600 comparisons with no errors or missed captures and full
model readbacks. [Decoder deployment](decoder-cascade-deployment.md).
[Corrected layer-17 evidence](results/layer17-cascade-2026-09-12.json).
Preserve the original failing captures and
CPU targets. This short-row correction does not resolve the separate
long-context weighted-V discrepancy or the unfinished LM head.

The refreshed public-control simulation also passes AXI-Lite/IRQ and all 67
checkpoint packets with the corrected RTL. The physical probe analyzer removes
stale comparison output before checking inputs and returns a failing exit code
on numerical differences; it still writes the detailed comparison JSON.

## Reproduce the probe

`python -m tools.layer_probe_reference --layer 17` creates the CPU trace and
position-zero input in `build/reference/layer17_probe`. Build `make -C ps
layer_probe`, transfer the C source/Makefile and input to Kria, and build there.
Run the board executable as root under the existing SSH connection:

```bash
/home/ubuntu/bitnet/ps/layer_probe \
  /home/ubuntu/bitnet/build/layer17-probe-results.json \
  /home/ubuntu/bitnet/build/model/model.bin \
  /home/ubuntu/bitnet/build/layer17-probe-input.bin \
  /home/ubuntu/bitnet/build/layer17-probe-capture.bin
```

Retrieve result/capture into `build/board/`, then run
`python -m tools.layer_probe_analyze --layer 17`. The capture is the `0x26000`-byte
workspace followed by the 5,120-byte layer output. Pre-RoPE Q/K projections are
overwritten, so the analyzer reports the sixteen retained stages. The probe
clears context before and after, uses the shared UIO lock and reports execution
success separately from numerical correctness.
