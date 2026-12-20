# Shared K-cache stream for grouped queries

`attention_group_qk` processes two or four Q heads against one K stream.
It instantiates the existing exact QK arithmetic once per query. Queries arrive
in head-major order; K beats broadcast atomically when every child is ready.
Scores emerge in token-major order with an explicit query-head tag and a
per-head last-token flag. This preserves the accepted FP32 operation order,
causal masking and BF16 rounding for every individual query.

Atomic broadcast prevents fast children from consuming a beat twice while
another child stalls. Round-robin score selection retains stable output under
backpressure. A single latched descriptor owns all children, error flags are
aggregated, and completion requires every child to drain. Query framing is
checked at the group boundary; each child receives its own 16-beat query frame.

RTL validation passes 36 commands with two queries and 26 with four queries.
Cases cover source checkpoint Q/K heads, 1..4096 tokens, odd tails, the
511/512/513 boundary, causal masking, malformed stream markers, nonfinite
queries/keys, invalid commands, reset, randomized input/output stalls, and
competing command/ACK attempts. Every emitted score is compared with the
independent accepted Python QK contract. The K transfer count is exactly
16*tokens for both widths, versus HEADS*16*tokens for sequential single-head
invocations. This is stream reuse evidence, not measured DDR traffic.

At 4096 tokens, the randomized simulations use about 638k cycles for 8192
scores at two queries and 648k cycles for 16384 scores at four queries. No
matched sequential speedup is claimed; the single-head score framing and
stall patterns differ. Receipts are in results/grouped-qk-2026-09-20/.

This is an isolated stage experiment, not integrated attention. Next measure
area/timing, provide score storage for each query, normalize softmax separately
per query, and process shared V data against the resulting probabilities.
Then connect grouped descriptors to layer/multihead control and validate whole
attention, layers, and physical chatbot performance. The grouped K-only stage
does not meet the full grouped attention goal by itself.


## Shared weighted-V stage

`attention_group_v` now accepts token-major probabilities for two/four queries
and broadcasts one V-cache stream to all query accumulators. It returns
head-major output vectors with an explicit head tag. Each child retains the
accepted reversed-adjacent-pair and 512-token-block FP32 accumulation order.
Probability framing and child errors aggregate at group scope; the V beat
handshake is atomic, and completion requires every output vector to drain.

Validation passes 35 two-query and 25 four-query commands. It compares all
128 BF16 output elements per head against the independent Python weighted-V
contract; checkpoint cases additionally match the captured CPU attention
output. Cases cover 1..4096 tokens, odd tails and 511/512/513 boundaries,
nonfinite inputs, malformed markers, invalid commands, active reset,
randomized backpressure, and ignored competing commands/ACKs. Each command
consumes exactly 16*tokens V beats, independent of head count. Receipts are
`results/grouped-qk-2026-09-20/v-{2,4}-heads.json`.

Both grouped arithmetic endpoints now pass isolated RTL verification. They
still need per-query softmax storage/normalization and a shared probability
buffer to connect token-major QK scores to the grouped V stage. There is no
complete grouped attention, AXI DDR, layer, or physical acceptance yet.


## Initial resource estimate

The two-query QK stage synthesizes to 10,392 LUTs, 13,073 registers and eight
DSPs, with +1.836 ns estimated setup slack at 100 MHz. Sources match 6426344.
This quantifies the cost of duplicated exact arithmetic; it does not establish
whole-accelerator fit or routed timing. Four-query QK synthesis is still
running. Grouped V and the required softmax/probability buffers must also be
accounted for before choosing a complete KV260 configuration.


Four-query QK synthesis completes at 20,746 LUTs, 26,094 registers and 16
DSPs, with +1.836 ns estimated setup slack at 100 MHz. Sources still match
6426344. The four-query implementation nearly doubles the two-query area;
this favors evaluating two-query grouping first on KV260 while retaining
four-query grouping as a larger-device or further-area-optimization option.
This is an engineering inference from standalone area, not a full-design fit
failure. Grouped V synthesis at both widths is now running to complete the
arithmetic resource comparison.


## Complete grouped attention

`attention_group_head` now connects the stages through synchronous per-query
score and probability banks. One softmax engine normalizes each query in turn,
then probabilities are read in token-major order for the shared-V stage. The
external interface receives one Q group, one K stream and one V stream, and
emits tagged head-major vectors. Invalid descriptors, error propagation,
completion and reset remain at command scope. Memory contents do not require
reset clearing because every used entry is overwritten by each command.

Complete-stream verification passes 38 two-query and 28 four-query cases. Every
softmax probability and every output BF16 element is checked against the
independent numerical contracts; checkpoint cases also match captured CPU
probabilities and attention outputs. Tests include 4096 tokens, odd lengths,
512-token block boundaries, causal masking, nonfinite operands, stream-framing
faults, descriptor rejection, reset, input stalls and output backpressure.
Accepted K and V counts are each exactly 16*tokens, independent of query count.
Receipts are attention-{2,4}-heads.json in the results directory.

The randomized 4096-token unmasked cases take 1,553,993 cycles for two queries
and 2,223,964 cycles for four queries. Shared softmax serializes normalization,
so complete-group scaling is smaller than QK-only scaling. These are different
random fixtures across widths; no matched sequential-head or physical speedup
is claimed. AXI DMA, multihead/layer integration and physical acceptance are
still required.

Grouped V synthesis uses 14,578 LUTs / 2,530 registers / eight BRAM tiles /
16 DSPs for two queries, or 29,121 LUTs / 5,028 registers / sixteen BRAM tiles /
32 DSPs for four queries. Estimated setup slack is +1.983 ns in both cases at
100 MHz. Complete grouped-attention synthesis is the next resource gate; it
must account for softmax and the additional score/probability storage.


Complete two-query attention synthesizes to 31,032 LUTs, 17,262 registers,
22 BRAM tiles and 28 DSPs, with +1.404 ns estimated setup slack at 100 MHz.
The eight additional score/probability RAM tiles infer as block RAM; no
requested-RAM inference failure was reported. This confirms the full storage
cost of the shared-softmax design. It remains an out-of-context estimate;
choosing a head width and integrating DMA/controllers requires a full-design
resource and timing check. Source snapshot: 14da417.

## AXI DMA and cache-controller integration

`attention_group_dma` reads contiguous Q vectors, reads shared K and V once,
and writes contiguous output vectors. It converts each head's final marker
into a single final marker for the complete DMA write. Bounds/alias checks
cover the entire group; completion waits for both arithmetic and AXI writes.

Two/four-query DMA passes 70/60 commands, including every accepted complete
attention fixture, 4096-token contexts, DDR boundary/canary checks, stalled
AXI, read/write/protocol faults, in-place Q replacement, and system reset.
At 4096 unmasked tokens the simulated counts are 1,567,739 / 2,237,867 cycles.
These fixtures differ between widths, so these counts are not a matched
speedup measurement. Read beats are 16*HEADS + 32*tokens per group.

The multihead controller now accepts GROUP_HEADS=1/2/4, preserving its default
and reporting logical completed heads. It advances only within a shared KV
group. Controller regressions cover every layer and position plus faults and
recovery at each width. Full cache/COPY/attention DMA regressions pass 61
commands per width, comparing 30 full 2560-element output vectors (76,800 BF16
elements) against the CPU checkpoint trace, including in-place outputs,
append ordering, errors and reset. Test address oracles now match ABI2.

Reproduce with `.venv/bin/python -m tools.sim_grouped_attention_dma` after the
complete grouped arithmetic fixtures exist; use
`.venv/bin/python -m tools.sim_multihead --group-heads 2` and add
`--dma --reference-root /home/kyle/fpga_transformer` for the checkpoint path.
Repeat the multihead checks with widths 1 and 4. Receipts live beside the
existing grouped-attention evidence. Layer/public control integration, full
resource/timing checks and board performance remain outstanding.

## Layer integration in progress

The layer controller now forwards GROUP_HEADS=1/2/4 to its cache/attention
controller. All three widths pass complete control sequencing over every
layer and position, including descriptor, ownership, fault and reset checks.
The independent literal tensor/cache oracle and direct DMA harness were
updated to ABI2 (five-trit packing). Full numerical layer DMA simulations
are running for widths 1/2/4; intermediate matches do not establish completion.
Run `.venv/bin/python -m tools.sim_layer --group-heads 2 --dma` with the pinned
model and layer trace present under build/model and build/reference. Public
control grouping remains explicitly rejected by the runner until integrated.

For public integration, preserve standalone one-head attention commands while
using grouped commands under layer ownership. Prefer enabling one active
query in the same grouped datapath over duplicating the complete old engine.
Then connect the group-width parameter through decoder/layer control and test
full public command ownership and IRQ behavior before a combined FPGA build.
