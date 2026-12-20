# ABI-2 integration status

The production packer can now build the five-trit image:

```bash
.venv/bin/python -m tools.pack_model --abi-version 2 --output build/model-radix3-production
.venv/bin/python -m tools.verify_model --abi-version 2 --output build/model-radix3-production
```

The result is byte-for-byte identical to the independently verified candidate:
1,076,318,208 image bytes, SHA-256
`757310a0169c55a4c42ab3ba96cb7a098cb6be8e4afc6df25d92c39057a6008e`.
All 542 tensors and 2,084,044,800 projection weights match the pinned checkpoint.
The production and candidate manifests also match. Generated layer/model RTL
packages match the shared ABI-2 layout.

`model_spec.layout(abi_version=2)` is now the common layout implementation.
`layer_constants` validates all 30 layers, including padded row strides.
The image-header validator supports separate ABI-1 and ABI-2 magic values.
The C loader's expected magic is generated together with its model ABI and size.
The packer and candidate builder share encoding, while verification still
derives each source column independently of that encoder.

The complete host suite passes 77 tests, including source-plane row ordering,
both header versions, cross-version rejection, layout mutation rejection and
all radix-3 byte encodings. The C model loader passes strict host syntax checks.

The control RTL now uses `matvec_parallel_dma`, selecting radix-3 when the
generated `MODEL_ABI` is 2. Child 0 uses HP1, child 1 uses HP0. It rejects
diagnostic commands while matvec owns these ports and rejects matvec commands
while diagnostics are active. The public AXI-Lite regression passes using the
currently configured ABI 2, including exact int32/BF16 results, counters,
output partition boundaries and LM-head/generation ownership.

## Remaining before a board candidate

The default `MODEL_ABI` in `tools/model_spec.py` is now 2, and regenerated model,
board and layer constants select the radix-3 engine in the control design.
The public-control regression passes with this format. Register `0x24` exposes
the model ABI, and native clients reject mismatched firmware before use.
The running board remains RC1. Complete these connected changes next:

1. Run the migrated projection fixtures on hardware. The generator now produces
   128 ABI-2 fixtures covering 364,616 output rows, with checkpoint and independent
   BF16 references unchanged. The native benchmark understands the new payload
   geometry and aggregate two-port counters.
2. Full-layer numerical simulation passes 20 commands, 126 checked stages and
   434,560 exact BF16 values, including faults and recovery. Input regions follow the
   manifest, and the public-control test uses four independent AXI queues backed
   by one shared memory. The original 18 intermediate comparisons remain intact.
3. Migrate any remaining component/reference tests with old layout assumptions
   as they enter the candidate acceptance path. Preserve independent numerical
   references and explicitly separate historical baseline measurements.
4. Finish the full Vivado build in the frozen candidate checkout.
   Standalone dual-DMA timing passes at 100 MHz, but full-design fit/timing is
   still unproven.
5. Deploy the candidate firmware to the new `bitnet-performance-abi2` directory
   on Kria. Its source, model and compiled native clients are already staged;
   the transferred model SHA-256 matches. RC1 assets remain separate.
6. Force full model validation, compare projections/layers/generated tokens
   with the pinned reference and RC1, then measure TTFT/decode on matched
   contexts 8/32/128/512/1024. Continue the remaining performance experiments.

These were integration gates, not completion of the historical performance objective. No new
physical inference throughput is claimed yet.

The full candidate build in `.cache/performance-dual-worktree` at `19dd991`
finished with a failed timing gate. The board's FPGA has not been changed.
[Pre-deployment evidence](results/abi2-active-2026-09-20/acceptance.json).

Placement has completed with estimated setup slack +0.221 ns at 100 MHz,
102,947 LUTs (87.90%), 58,852 registers, 103.5 BRAM tiles and 44 DSPs.
Routing completed, but the detailed pre-optimization routed report has
**-0.599 ns setup slack** and +0.010 ns hold slack. Post-route optimization ended
at **-0.382 ns setup** and +0.006 ns hold; the build exited 1 and must not be
deployed. The longest reported
paths include combined FP32/integer activation rounding and vector operand
selection feeding FP32 arithmetic.

The main worktree now registers those boundaries separately in
`bf16_quant_element.sv` and `bf16_vector_core.sv`. It therefore differs from
the frozen `19dd991` build. Component regressions pass 2,319,576 scalar
quantization cases, 54 quantizer vectors and 396 vector commands. Full-layer
regression for these two changes passes all 20 commands and 434,560 BF16 values.
The final routed critical path also runs from weighted-V accumulator BRAM into
the block-merge FP32 adder. A third change registers those merge operands.
The combined changes pass 380 attention-head commands and the full 20-command
layer regression: 126 stages and 434,560 exact BF16 values, including recovery
after injected faults. The refreshed board-layer fixture payloads are unchanged;
their updated manifest is staged on Kria and all five payload hashes pass.
A new routed build is still required to establish their timing effect.
The board remains on RC1 throughout.
[Failed build timing and source evidence](results/dual-matvec-timing-2026-09-20/result.json).

The next full build is running in `.cache/performance-pipeline-worktree`, frozen
at `a23d8e7`. The staged `~/bitnet-performance-abi2` source archive has been
updated to that commit; all 66 build-source hashes match the frozen checkout.
No candidate firmware has been deployed. Linux reports the running PL0 clock
as 99,999,999 Hz, consistent with the nominal 100 MHz clock contract.

Control-module synthesis for `a23d8e7` uses 96,760 LUTs, 52,918 registers,
103.5 BRAM tiles and 44 DSPs. That is 288 fewer LUTs and 591 more registers
than the prior control-module synthesis. These counts exclude the outer AXI
interconnect and do not establish full-design timing.
[Pipeline simulation acceptance](results/timing-pipelines-2026-09-20/acceptance.json).

The CPU model reference and both exact LM-head audits were regenerated because
their provenance included the changed packing/layout tools. Comparison with
saved baseline arrays found zero differences: 2,280,965 model-reference values,
641,280 full-head logits and 2,072,576 autoregressive hidden/logit values.
All eight greedy output tokens remain unchanged. The generation and head
fixtures now identify the ABI-2 image and have been staged on Kria alongside
the projection and layer fixtures. Their fixture-file ABI remains 1 because
the token/hidden/logit payload format did not change; the model-image ABI is 2.
[Reference comparison](results/abi2-active-2026-09-20/reference-comparison.json),
[generation fixture receipt](results/abi2-active-2026-09-20/generation-fixtures.json).

## Routed-path follow-up: reducer and descriptor boundaries

The frozen `a23d8e7` pipeline candidate completed routing with setup slack
-0.437 ns and hold slack +0.005 ns before the separate post-route physical
optimization step. It is not accepted for deployment. Detailed diagnostics
remain in `build/pipeline-route-diagnostics/`; grouped worst paths are archived
in `docs/results/reducer-descriptor-pipelines-2026-09-20/`.

The worst path runs from the RMSNorm reduction count through accumulator
selection and FP32 addition. A new operand register separates selection from
addition, preserving every reduction and rounding operation in the same order.
It adds one cycle per reduction add. The next path class crosses the layer
command mux and the dual-matvec descriptor validator; the controller now
captures the descriptor before validating/partitioning it, adding one setup
cycle. Invalid commands still launch no child or memory traffic.

The follow-up changes pass 1,021 exact cascade reductions, 302 partition tests,
356 vector commands / 28,081 result beats, and public-control simulation with
39 synthetic packets. These results do not establish complete layer acceptance,
new routed timing or board performance.

Before the next full build, address the remaining routed path classes: the
radix-3 decoder-to-dot adder tree (-0.298 ns), softmax lane selection/addition
(-0.298 ns), and fused exponential alignment/addition (-0.275 ns). Recheck
combined numerical integration and then full implementation. Keep the 125 MHz
clock experiment separate until the complete design passes timing.

## Dot and softmax pipeline follow-up

The `a23d8e7` build is terminal and failed the final timing gate: setup
-0.409 ns, hold +0.005 ns. Its final evidence is archived in
`docs/results/pipeline-routing-2026-09-20/`. No package was accepted or deployed.

The next candidate registers four dot-product subtree sums before combining
them, retaining elastic flow and one accepted beat per cycle. Softmax lane
selection now precedes FP32 addition in its own cycle. The fused exponential
operator registers aligned significands before addition, preserving its full
precision and single final rounding. These changes add latency; they are
timing fixes, not claimed end-to-end speedups.

Targeted acceptance in `docs/results/dot-softmax-pipelines-2026-09-20/` covers
39 dot packets / 3,857 beats, 113 single-DMA commands, 180 dual-DMA commands,
48,859 FMA cases against native fmaf, 222 softmax rows / 107,241 probabilities,
and 380 complete attention heads / 48,640 exact output elements. DMA bounds
tests now use the generated model size rather than the old ABI1 size; invalid
dual commands require one validation cycle and no AXI traffic.

Combined full-layer validation passes for `6dd836c`: 20 commands, 126 stages
and 434,560 exact BF16 intermediate elements, including cache/ownership and
fault recovery. The six complete valid layer commands take 2.09–2.23% more
simulation cycles than `a23d8e7`; useful read/write counts are unchanged.
Public-control integration also passes. These are timing fixes with a measured
simulation latency cost, not a hardware speedup claim.

A new full build is running from frozen `6dd836c` in
`.cache/performance-arithmetic-worktree`. Full routed timing and physical
validation remain required; the board still runs RC1.

## Routed and deployed candidate: `6dd836c`

The frozen arithmetic-pipeline build passes full 100 MHz implementation with
+0.242 ns setup and +0.010 ns hold slack. It uses 101,615 LUTs, 59,781 registers,
103.5 BRAM tiles and 44 DSPs. Source-bound receipts and packaged artifacts
verify. Evidence is in `docs/results/arithmetic-routing-2026-09-20/`.

The independent `~/bitnet-performance-abi2` installation on Kria has all 66
build-source hashes matching the frozen build, compiled native clients and
five verified layer payloads with the updated simulation manifest. The firmware
is now activated. MMIO/IRQ smoke passes (1,024 round trips; 100.003 MHz observed).
Full ABI-2 reload/readback passes for 1,076,318,208 bytes and all 542 tensor
hashes (319.271 seconds). All 128 hardware projection fixtures pass, covering
364,616 output rows, including native BF16 quantization/scaling and invalid
inputs. Large native-BF16 projections deliver roughly 14–15 Gterms/s in this
scratch-weight microbenchmark. Subsequent layer, generation and initial
matched-context acceptance are recorded below. RC1 files remain preserved,
but the live FPGA now runs this candidate.


Physical acceptance now also passes five resident layer-0 tokens and all five
full-model generation scenarios. The 8/32/128 profiles pass matched-history
comparison against RC1, with 1.475x/1.429x/1.304x decode speedups and
1.949x/1.948x/1.683x TTFT speedups. Independent CPU context auditing passes
all 27 output choices; 512/1024 physical profiling remains in progress. See the archived layer,
generation, profile and comparison receipts in
`results/arithmetic-routing-2026-09-20/` for exact validation scope.
