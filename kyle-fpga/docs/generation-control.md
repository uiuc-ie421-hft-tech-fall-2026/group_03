# Public autonomous generation control

The generation scheduler is integrated at `0x800`, capability bit 13, with
firmware capabilities `0x3fff`. It privately commands the decoder and LM head;
the latter always uses the decoder result, all 128,256 rows and capture disabled.
Physical autonomous-generation tests now pass; see
[deployment evidence](autonomous-deployment.md).

| Offset | Meaning |
| --- | --- |
| `0x800` | CMD low-byte bit 0 start, bit 1 clear context |
| `0x804` | Busy bit 0, done 1, faulted 2, output-valid 3, errors 7:4, ownership 8 |
| `0x808` | Append token ID; all four byte strobes required, zero strobes no-op |
| `0x80c` | Read one generated token; empty/clear-active read returns SLVERR |
| `0x810` | Maximum generated tokens, 13 bits, reset 1; latched at accepted start |
| `0x814` | Token append position |
| `0x818` | Transformer processing position |
| `0x81c` | Latched prompt boundary |
| `0x820` | Generated count for the accepted operation |
| `0x824` | Operation cycles including output backpressure |
| `0x828` | Stop reason: 0 clear/none, 1 EOS, 2 limit, 3 capacity, 4 execution fault |
| `0x82c` | ACK low-byte bit 0; idle only, cannot discard output or clear fault |
| `0x830` | Child decoder committed KV prefix |

Status errors are descriptor bit 0, decoder bit 1, head bit 2 and unexpected
prefix/state bit 3, shifted into `0x804` bits 7:4. Child-detail registers remain
readable for diagnostics. Queue-full/busy/invalid-token appends return SLVERR
without changing context. Generate descriptors rejected by the scheduler complete
with error; commands competing with active ownership return SLVERR at admission.

IRQ source/enable bit 9 (512) remains asserted while output is available, terminal
completion is unacknowledged, or fault persists. The enable register now has ten
bits; byte-one writes update bits 9:8 without changing bits 7:0. Intermediate
child completion IRQs are suppressed. ACK after draining output clears ordinary
completion; fault IRQ requires successful clear.

Ownership spans active execution, output FIFO stalls and retained token context
between prompt turns. Direct DDR/matvec/vector/attention/layer/decoder/head starts
are rejected throughout ownership, and their ACKs cannot release it. Clear the
generation context before returning to standalone diagnostics. Existing PS
diagnostic clients refuse to open while generation owns active or retained state.

AXI reads latch the oldest token into the response. The FIFO pops only on the
response's RVALID/RREADY handshake; backpressure keeps both response and token
stable. No generation/clear command can be admitted with a pending token response
or a token read being accepted that cycle. This prevents delayed reads from
consuming a token in newly cleared/reused state.

Normal software sequence: clear; append prompt IDs; set generation limit; start;
wait for IRQ and drain available tokens; inspect terminal reason and ACK. Before
the next turn, consume all output and append new prompt IDs. The PL processes the
retained last generated token before the new prompt. At capacity, consume output
then clear instead of wrapping the context.

Public simulation checks real decoder clear/fault propagation, existing actual
engine numerical regressions, and successful multi-turn generation with stubbed
children. The stub test verifies descriptor muxes, retained tokens, full FIFO
stalls, IRQ isolation, competing commands/ACKs, descriptor mutation and delayed
output reads. It is not a numerical full-model generation test; physical testing
with actual children remains required.
