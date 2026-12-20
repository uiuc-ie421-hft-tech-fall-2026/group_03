# Shared projection activation preparation

The compact-ROM four-port projection still consumes 136 BRAM tiles alone.
Each child repeats activation input buffering and quantization. The next
experiment will prepare the BF16 activation once, broadcast its exact int16
coefficients and common binary shift, and retain independent weight streams
and result writes. Integer-input commands must preserve existing behavior.

`quantized_activation_fanout` is the first implemented component. It holds one
128-bit coefficient beat and tracks consumption separately for each enabled
lane. Healthy stalled lanes retain stable data/last; lanes never receive a
beat twice. Consecutive beats can flow on consecutive cycles once all active
lanes accept. Cancellation is sticky for a command and explicitly permits
withdrawing only that failed lane's pending beat. If every lane is canceled,
the component still consumes upstream through the final beat before done.

The source-bound simulation passes all 256 four-lane enable/cancel mask
combinations with independent stalls, exact ordered delivery, disabled-lane
checks, last/ACK checks, held-beat reset and empty-mask recovery. Run:

```bash
.venv/bin/python -m tools.sim_quantized_fanout
```

## Integration remaining

- Add an external-quantized-activation mode to `matvec_dma`, eliminating its
  local BF16 quantizer while retaining exact common-shift scaling. Keep the
  default mode for the accepted baseline and standalone compatibility.
- Start shared activation DMA only after whole-command validation. Use one
  projection port during preparation; return ownership only after its reads
  and responses fully drain. Hold coefficient output until child commands
  have been admitted and their cores can accept it.
- Enable only nonempty row partitions. Cancel a consumer only on a terminal
  error from that admitted child, never on a stale done flag. Scale-read
  failures must leave healthy children functional.
- Gate parent completion on both child drain and shared quantizer/fanout drain,
  including all-child failure. Propagate shared read/nonfinite/stream errors;
  count activation traffic once, with weight/scale/output traffic per child.
- Validate real DMA, mixed int8/int16/BF16 commands, each peer's scale and AXI
  failures, all-peer failure, reset and retry; then run the complete layer
  and measure area/timing. No shared-quantizer hardware is integrated yet.

This branch is a preparatory experiment. It establishes stream delivery
behavior, not a complete shared quantizer, resource saving or board speedup.

## Shared numerical preparation now implemented

`bf16_shared_quantizer` connects one exact quantizer to the elastic fanout.
It rejects invalid dimensions before starting either child and latches the
quantizer's one-cycle completion pulse until broadcast drain finishes. This
latch fixes a deadlock found by the initial combined test. The common shift
remains stable while coefficients are held for downstream lanes.

The combined test passes all 54 independent/reference BF16 vectors with
four consumers, plus 16 cancellation masks, invalid dimensions, independent
stalls, and reset during load/output. The existing 256-mask fanout acceptance
remains separate. Run `tools.sim_shared_quantizer --reference
build/reference/layer0`. Receipts cover the combined quantizer and fanout,
not an AXI reader or projection DMA. External-activation DMA mode, ownership,
shared error/counter accounting and full-layer integration remain pending.

## External activation DMA mode

`matvec_dma.EXTERNAL_QUANT=1` now accepts externally prepared int16
coefficients, final-beat tag, common shift and quantization errors. Its local
quantizer is removed by the static generate branch, and BF16 commands skip
activation DDR reads while retaining scale, weight and result DMA. Integer
commands keep the original path. External readiness is gated by the active
quantization state, so failed scale reads cannot consume coefficients.

Both external mode and the original local mode pass 113 real-DMA commands
with independent checkpoint-derived references, exact counters, response
errors, canaries and reset/retry. The external test supplies precomputed
coefficients; it does not yet connect the shared quantizer or parent memory
arbitration. The parallel wrapper continues to use the default local mode.
Reproduce with `tools.sim_radix3_matvec --external-quant` and `--dma`.


## Integrated parallel DMA

`matvec_parallel_dma.SHARED_QUANT=1` now owns port 0 temporarily to read
BF16 activations once, runs one shared quantizer, then returns the read port
to its projection lane and broadcasts exact coefficients to all active
children. Integer commands retain their original read path. Per-lane scale
failure cancels that lane without blocking healthy consumers; parent done
waits for both DMA and broadcast drain. Invalid descriptors issue no traffic.

The four-port integrated path passes 190 commands against independent
checkpoint-derived outputs, including read/write faults on every port,
all-lane scale failures, canaries, reset and retry. The original four-port
mode also passed before test parameterization. Active shared preparation
changes scale-failure traffic: one activation read occurs before scale checks,
and the test buffer at offset 0xff0 requires an extra 4-KiB-boundary burst.
The first active run exposed that test expectation; detailed counters proved
324 read beats, 25 bursts, zero writes and fully drained queues.

Reproduce: `.venv/bin/python -m tools.sim_radix3_matvec --parallel-dma
--ports 4 --shared-quant` (one shell line). Receipts and simulation log are in
`results/shared-quant-2026-09-20/parallel-four-*`.

The timing wrapper and `scripts/synth_matvec_parallel.tcl` accept shared mode
as the third Tcl argument (`4 synth 1`). Synthesis, full public-layer
integration/validation and physical timing remain outstanding; this result
establishes functionality, not FPGA fit or chatbot performance.


The two-port shared path also passes its complete DMA suite. A fresh default
four-port run using the same parameterized test passes, and source-verified
comparison covers 143 matched fixture commands. For checkpoint-derived
128-row BF16 cases without resident scale, shared/local cycle ratios stay
within about 1%; randomized AXI stall alignment is part of these measurements.
This supports sharing for resource savings, not an isolated throughput claim.
See `parallel-two-results.json`, `parallel-four-local-results.json`, and
`shared-versus-local-cycles.json`.

`bitnet_control` and the public layer test now expose `SHARED_QUANT` (default
zero). Run `.venv/bin/python -m tools.sim_layer --control --group-heads 2
--mvm-ports 4 --shared-quant` on one line. Full-layer verification is running;
standalone four-port shared synthesis is also running. Do not select this
configuration for board deployment until full-layer correctness, resource
fit, routed timing, and source-bound packaging pass.


## Shared projection synthesis result

Standalone four-port synthesis passes: 31,556 LUTs, 14,063 registers,
83 RAMB36 + 34 RAMB18 = 100 BRAM tiles, and 16 DSPs. Compact replicated
quantizers used 136 tiles and 35,507 LUTs; the original replicated design used
166 tiles. Sharing therefore saves another 36 tiles and 3,951 LUTs relative
to the compact version. Each projection lane retains its 22-tile activation/
decoder storage; the common quantizer uses 12 tiles. These counts include the
registered timing wrapper and do not establish full-accelerator fit. Source
hashes were rechecked after successful synthesis and are archived with the
hierarchical utilization report. Full public-layer simulation is still active.


The Vivado wrapper now selects four projection ports and shared quantization,
and the project source list includes both shared-preparation modules. This
candidate retains the inherited 125 MHz common compute/AXI configuration,
two-query attention and three-port column head. Board configuration generation
checks pass. Full-design synthesis is the next resource gate after the active
125 MHz implementation finishes; no candidate firmware has been built or
deployed from this branch.


Full public-layer validation passes: 20 commands, 126 checked stages,
434,560 exact BF16 intermediates, with real shared quantization, four-port
projections, two-query attention, public ownership rejection, IRQs, faults
and recovery. The source-bound receipt is `layer-results.json`. Full-design
synthesis is starting with one worker; this numerical gate does not establish
fit, timing, or board speed.


The full-layer comparison uses identical fixtures and matches all 20 command
errors, stage counts and write counts. Each successful 18-stage layer saves
8,352 read beats (133,632 bytes). Cycle changes range from about -0.09% to
+0.07%, including random-stall alignment. Shared preparation therefore
preserves layer performance in this model while reducing traffic and storage;
physical gains remain to be measured. See `layer-cycle-comparison.json`.
