# Historical ABI-2 traffic bounds

The port counts/clocks below describe the early 100 MHz candidate, not RC5/RC6.
For current architecture and the whole-DDR utilization target, see
[RC6 plan](performance-rc6.md); the weight-byte accounting remains applicable.

These are analytical bounds, not measured chatbot performance. Values derive
from `tools.model_spec.layout(abi_version=2)` and the pinned model configuration.
The candidate image SHA-256 is
`757310a0169c55a4c42ab3ba96cb7a098cb6be8e4afc6df25d92c39057a6008e`.

## Weight traffic and interface limits

One pass over all 210 projection matrices reads **417,546,240 bytes**, including
radix-3 row padding. One full BF16 vocabulary pass reads **656,670,720 bytes**.
Their sum is **1,074,216,960 bytes**. The tied embedding table is counted once
for the vocabulary pass; fetching the input token adds one 5,120-byte row.
Image alignment gaps and the image header are not inference weight traffic.

The weight-only limit at the user's hypothetical 19 GB/s is **17.687 tok/s**.
This omits KV, normalization/scales, intermediate transfers and all computation.
It is not a measured sustainable DDR rate or an attainable throughput claim.

Each HP port transfers 16 bytes per accepted beat. With four active ports:

| AXI clock | One port | Two ports | Four ports |
| --- | ---: | ---: | ---: |
| 100 MHz | 1.6 GB/s | 3.2 GB/s | 6.4 GB/s |
| 150 MHz | 2.4 GB/s | 4.8 GB/s | 9.6 GB/s |
| 200 MHz | 3.2 GB/s | 6.4 GB/s | 12.8 GB/s |

The current candidate uses two ports for projections and two for the LM head,
sequentially, at 100 MHz. Even perfectly saturated weight transfers therefore
take at least **0.335693 seconds/token**, or at most **2.979 weight-only tok/s**.
Using all four ports for both stages would halve that ideal transfer time.
These interface bounds assume no stalls; all ports share the DDR subsystem.
Clock rows above 100 MHz are exploration targets, not timing-qualified builds.

The earlier physical HP0 checksum plus HP1 matrix experiment measured about
3.009 GB/s aggregate reads. It used two ports and a different access pattern;
it cannot establish four-port bandwidth or the new candidate's sustainable rate.
See `tools/port_bandwidth_report.py` and the retained physical port receipts.

## Context-dependent optimistic decode traffic

Let C include the token currently being processed. Across 30 layers, two K/V
tensors, five KV heads and 128 BF16 elements/head, one position occupies
**76,800 bytes**. Assume each historical K/V position is read once and reused
across its four query heads, current-token K/V is retained for attention and
written once to DDR, and weights are streamed once per token. Then:

```text
optimistic bytes/token = 1,074,216,960 + 5,120 + 76,800*C
```

| C | Optimistic bytes/token | tok/s at 19 GB/s | tok/s at 6.4 GB/s |
| --- | ---: | ---: | ---: |
| 8 | 1,074,836,480 | 17.677 | 5.954 |
| 32 | 1,076,679,680 | 17.647 | 5.944 |
| 128 | 1,084,052,480 | 17.527 | 5.904 |
| 512 | 1,113,543,680 | 17.063 | 5.747 |
| 1024 | 1,152,865,280 | 16.481 | 5.551 |

This deliberately optimistic model omits norm/scale reads, activation spills,
attention scratch, protocol inefficiency and possible current-KV rereads.
It assumes grouped-query reuse that the current implementation does not provide.
It is not the actual candidate traffic, nor a proof of the minimum achievable
with the KV260's finite on-chip storage. Measure counters before explaining the
remaining performance gap. The 6.4 GB/s column additionally assumes dynamic
four-port ownership for every transfer, which is not implemented yet.

## Why prefill must be measured separately

For N prompt tokens, token-major execution reads the projection matrices N
times, whereas tiled prefill could read them once per token tile. A full
vocabulary pass is needed only for the final prompt token to produce the first
output. Under ideal once-per-query KV reads, token-major optimistic traffic is:

```text
N*417,546,240 + 656,670,720 + N*5,120 + 76,800*N*(N+1)/2
```

With unlimited retention of a layer's prompt state, an aspirational single-pass
prefill bound is `417,546,240 + 656,670,720 + N*(5,120 + 76,800)` bytes.
This assumes all prompt K/V attention reuse happens on chip, and omits
intermediate spills. It is not a claim that the KV260 can retain that state.
At N=1024 and hypothetical 19 GB/s, these two assumptions yield respectively
**24.660 s** and **0.061 s** of transfer time alone. The large difference is why
raising clocks and speeding up single-token decode cannot finish the TTFT goal.
Two- and four-token tiles must be evaluated with their actual spill/reuse costs.

## Measurements still required

Run matched physical workloads at contexts 8/32/128/512/1024. Record actual
clock, stage cycles, per-port accepted beats/stalls and host TTFT/decode rate.
Measure sustainable bandwidth with the same simultaneous streams and address
layout as the candidate. Replace the hypothetical rate with that measurement,
add actual scratch and repeated-read traffic, and separate transfer time from
compute/dependency time. Do not add port ceilings as if they were independent
DDR channels, or label these calculations as completed performance acceptance.
