# Parallel LM head on physical Kria

The dual-head firmware is deployed on KV260 with capability `0x7fff`. All
transformer arithmetic and token scheduling remain in PL; PS handles text,
tokenization and transport. Full-vocabulary and autonomous regressions pass.

| Physical measurement | Single head | Parallel head |
| --- | --- | --- |
| Mean full-vocabulary head time, capture disabled | 451.465 ms | 225.735 ms |
| Accepted head read bandwidth | 1.455 GB/s | 2.909 GB/s |
| Four-token continuation throughput | 1.162 tokens/s | 1.575 tokens/s |
| First token, tested five-token prompt | 2.392 s | 2.166 s |

The head is **2.00× faster**; tested continuation throughput improves **35.6%**.
These are same-fixture physical measurements, excluding model loading/readback.
They do not establish performance at longer contexts. The
[head comparison](results/parallel-head-2026-09-12/head-comparison.json) checks
actual downloaded logits against pinned fixtures before calculating speedup.
[Autonomous comparison](results/parallel-head-2026-09-12/autonomous-comparison.json).

At 100 MHz, routed WNS is **+0.061 ns**, WHS **+0.011 ns**, with 83,418 LUTs,
52,472 registers, 51 BRAM tiles and 48 DSPs. The completed source/artifact receipt
verifies, and the installed package manifest matches the local package.
[Build receipt](results/parallel-head-2026-09-12/build-receipt.json),
[manifest](results/parallel-head-2026-09-12/deployed-manifest.json), and
[activation/smoke](results/parallel-head-2026-09-12/deployment.json).

## Architecture and contract

`lm_head_partition_controller` owns two complete `lm_head_dma` instances, sharing
HP0 with the DDR diagnostic and HP1 with the matrix engine. The parent validates
the entire descriptor before either child starts and retains both ports until
all enabled children finish and drain their AXI transactions. Competing raw
commands and ACKs cannot release ownership. Generation keeps its existing
private head descriptor/selection interface. Public head registers remain at
`0x700`, IRQ bit 8; capability bit 14 advertises parallel traffic.

Contiguous vocabulary rows split into contiguous partitions. The left count is
half the request rounded up to eight rows, so capture writes never share an AXI
beat. Each child caches the hidden vector independently. Full vocabulary splits
into 64128 rows per child and reads 41,042,560 beats (656,680,960 bytes), including
both hidden copies. Capture writes remain 16,032 beats. Requests of eight rows
or fewer, or capture overlapping the hidden input, use one child. The latter
preserves in-place semantics without a cross-port hidden-load race.

Each child retains exact accumulation, one BF16 rounding and its lowest-index
argmax. The parent selects the larger numeric result; ties, including opposite
signed zeros, select the left partition's lower index. Any child fault suppresses
selection (`0xffffffff`, logit zero); error/detail bits are ORed while both
children drain. Stale child completion is ignored until that child accepts the
current command. Busy commands/ACKs are ignored. Done persists until idle ACK or
new command. Reset must reset both children and AXI peers with the parent.

Read/write counters aggregate accepted child beats; cycles measure parent
elapsed cycles rather than summing child execution times. The PS benchmark and
board verifier use the advertised capability to check the appropriate read count
on both old and new firmware. [Public ABI](lm-head-control.md).

## Verification

- 94 controller commands: partition boundaries, delayed admission, both completion
  orders, ties/signed zero, individual/combined faults, invalid descriptors,
  in-place fallback, hostile busy writes and joint reset.
- 58 actual dual-DMA commands, including five groups of checkpoint-derived rows:
  exact logits/argmax, independent queued AXI peers, partition write isolation,
  canaries, per-port faults, partial capture beats and reset recovery.
- Public control/generation ownership tests and 20 complete public layer commands:
  126 stages / 434,560 exact BF16 intermediates, including faults and recovery.
- Physical head: 13 full-vocabulary captures / 1,667,328 exact BF16 logits, all
  selected IDs/counters/canaries and hidden inputs correct. Full model readbacks
  pass before/after. Downloaded captures also match independent fixture bytes.
- Physical two-turn chat retains the user's name. All 21 output IDs and context
  counters match the prior independent CPU/exact-head audit, with its source
  and vector hashes rechecked. [Chat](results/parallel-head-2026-09-12/chat-results.json)
  and [comparison](results/parallel-head-2026-09-12/chat-comparison.json).
- Physical autonomous generation: five commands / 23 output-ID comparisons and
  7680 exact final hidden values, covering continuous generation, pause/resume
  and a second prompt. Full model readbacks pass before/after.

[Controller](results/parallel-head-2026-09-12/controller.json),
[dual DMA](results/parallel-head-2026-09-12/dma.json),
[public control](results/parallel-head-2026-09-12/public-control.json),
[full layer](results/parallel-head-2026-09-12/public-layer.json),
[physical head](results/parallel-head-2026-09-12/head-results.json), and
[autonomous results](results/parallel-head-2026-09-12/autonomous-results.json).

Captured logits and hidden values are byte-identical to the existing single-head
and autonomous archives. Duplicate binary blobs are not committed; current raw
captures remain under `build/board` and can be reproduced by the benchmarks.

## Reproduce

Use the SSH skill and the existing build/package/deploy commands in `progress.md`.
The generated project used for this build is under
`.cache/parallel-head-worktree/build/control/project`; repository Tcl owns its
inputs. To rerun focused checks from that worktree:

```bash
python3 -m tools.sim_lm_head_partition
/home/kyle/fpga_transformer/.venv/bin/python -m tools.sim_lm_head_parallel_dma --reference-root /home/kyle/fpga_transformer
.venv/bin/python -m tools.sim_dot --control
.venv/bin/python -m tools.sim_layer --control
```

The physical baseline and parallel runs use the same head/generation fixtures.
Download each JSON and its adjacent capture files before comparing:

```bash
python3 -m tools.head_performance_compare build/board/parallel-baseline-head-results.json build/board/parallel-head-results.json --fixtures build/head_fixtures
```

An exported checkout of `58a056d` matched all 456 tracked files and passed all
37 Python tests without skips, first using the development environment and then
a fresh venv with newly installed dependencies. This exposed and fixed a missing
README prerequisite: `tools.fetch_reference` must download the five pinned
upstream files for PyTorch numerical tests. Fresh model packing reproduced the
exact image/manifest, and independent verification matched all 542 tensors.
Only hash-verified checkpoint/tokenizer inputs were reused from cache.
[Fresh-environment receipt](results/parallel-head-2026-09-12/fresh-environment-tests.json),
[resolved dependencies](results/parallel-head-2026-09-12/host-environment.txt), and
[model reproduction](results/parallel-head-2026-09-12/fresh-model-reproduction.json).

Broader prompt/context/backpressure/fault coverage, the long-context weighted-V
numerical discrepancy, performance versus context, practical power measurements
and the final requirement-by-requirement build/deploy/demo audit remain open.
This historical milestone did not complete the then-current project goals; see the [current finish plan](../PERF_GOALPLANsep25.md).

The [post-chat full model readback](results/parallel-head-2026-09-12/post-chat-model-verify.json)
also passes. `/quit` cleared context and released UIO; no build or physical
benchmark remains running.
