# PL generation controller implementation plan

This describes the implemented generation architecture. The
[core](generation-controller.md), public integration and physical deployment
are complete for the tested traces; see [current evidence](autonomous-deployment.md). Reuse `decoder_engine` and `lm_head_dma` as
children of one parent, so PS submits prompt IDs and receives generated IDs
without scheduling transformer operations.

## State and invariant

Store the complete token sequence in 4096 entries of 17-bit RAM. Use 13-bit
cursors so the full value 4096 is representable without wrapping:

| State | Meaning |
| --- | --- |
| append position | Number of accepted input plus selected output tokens in RAM |
| processing position | Index of the next token to execute through the decoder |
| valid KV length | Child decoder's committed prefix; equals processing position between commands |
| prompt boundary | Append position latched by an accepted generate command |
| output queue | Selected IDs waiting for PS consumption, independent of processing |
| generated count | Outputs selected during this generate command |

Between decoder commands preserve `valid KV length = processing position <=
append position <= 4096`. While a decoder command is active, processing position
identifies that in-flight token; the child's prefix may advance to processing
position plus one before the parent observes successful completion and catches
up. The parent advances only on that successful completion. No PS write may
alter these cursors directly. Invalid tokens, empty generation, invalid limits
and full-context appends fail before changing state.

Input append is allowed only when generation is idle, unfaulted and all output
has been consumed. Serialize input and generated appends through one RAM port.
A start command requires at least one unprocessed token and room for a generated
token. It latches the prompt boundary and positive generation limit. Appending
multiple input IDs before start is the initial prompt transport; bulk DMA input
can follow after a working product.

## Execution

1. Read token RAM at processing position through its synchronous read port.
2. Issue the decoder with that token and position. On success, require its KV
   prefix to equal the previous processing position plus one, then advance the
   parent processing position. A decoder failure poisons the parent.
3. Repeat until processing position reaches the prompt boundary. Intermediate
   prompt tokens do not run the LM head.
4. Ensure the output FIFO has a free slot and append position is below 4096.
   Start the head over all 128,256 rows, using the decoder's final-norm address
   directly, with capture disabled. The PS does not copy hidden activations.
5. On successful head completion, append the selected ID to token RAM and the
   output FIFO atomically; increment append position and generated count once.
   Stop on EOS 128001/128009, generation limit, or full context. Otherwise process
   the just-selected token through the decoder and repeat from step 4.

The final selected token remains in RAM but has not yet been processed. This is
intentional: its KV entry is only needed when generation continues or a later
prompt arrives. After output consumption and a new input append, the next
generate operation first processes this retained token, then the new prompt.
Never pretend that selection or PS output consumption committed KV state.

At context capacity, stop without wrap or KV eviction. Output already selected
must remain readable, including the token occupying entry 4095. Reject more
input until reset. No speculative selection may be discarded because the output
queue was full; wait before starting the head instead.

## Ownership, completion and reset

The parent owns every child across prefill, head execution and output FIFO
backpressure. Gate direct diagnostic/layer/decoder/head starts throughout that
ownership, including gaps between child commands. Parent-private child commands
must bypass host admission gates, with descriptor muxes selected by ownership.
Child completion IRQs are suppressed while owned by the parent.

Use a level IRQ for output-available, terminal completion or fault. Reading a
valid output pops exactly one ID using an aligned 32-bit MMIO transaction; empty
reads return an error without advancing a cursor. ACK clears terminal completion
only while idle and cannot discard output or clear a fault. Stop reasons must
distinguish EOS, requested limit, context capacity and execution fault.

A software clear is accepted only when no child is executing. It may discard
pending output, clears the child decoder's context, then atomically invalidates
all parent cursors and output state. On clear failure remain faulted. An active
DMA transaction is drained through its child before reporting failure; no
software ACK/reset path may abandon AXI traffic. Full fabric reset remains a
separate operation coupled to the AXI fabric reset.

## Verification gates

- Standalone parent simulation: variable child latency, backpressure, EOS,
  generation limit, last context entry, reset, child failures, busy/invalid
  commands, and output reads interleaved with processing.
- Assert exact token/position descriptors and child call order for two prompt
  turns, including the retained final generated token and independent output
  consumption. Check no head calls on intermediate prefill tokens.
- Public-control simulation: exclusive ownership across child gaps and FIFO
  stalls, IRQ/ACK semantics, queued descriptor mutations, and output pop strobes.
- Physical test: use actual decoder outputs as head inputs, compare the audited
  eight generated tokens and available logits/hidden captures, and verify model
  readbacks plus KV-prefix continuity across multiple turns.
- Build the PS tokenizer/chat interface against this ABI, then validate real
  formatted prompts and report measured time to first token and decode rate.

The pinned tokenizer metadata and generation configuration are already downloaded
under the locked model revision. Its chat template renders `Role: content` plus
`<|eot_id|>` for each message and `Assistant: ` for generation. Verify tokenizer
and template behavior against these local pinned assets when implementing PS;
do not substitute a generic Llama chat format. Greedy argmax is the accepted
initial product mode even though the downloaded generation defaults use sampling.
