# Matvec result FIFO timing isolation

Base: `77f3145254badcb58fb97872443e5a7eec1a3730`.

`matvec_dma` now buffers `{last, signed 32-bit sum}` in a two-entry FIFO before the BF16 scaler or raw result packer. The core's `result_ready` depends only on registered FIFO occupancy. Occupancy one permits a push and pop on the same cycle; a full FIFO waits one cycle after a pop before accepting another result. The packed-result FIFO downstream is unchanged. The FIFO resets its valid state and is empty when a command finishes.

Bounded simulation passed:

| Test | Result |
| --- | --- |
| `python -m tools.sim_matvec --dma --quick` | 43 ternary DMA commands passed |
| `python -m tools.sim_radix3_matvec --dma --quick` | 43 radix-3 DMA commands passed |
| `python -m tools.sim_radix3_matvec --external-quant --quick` | 43 external-quant DMA commands passed |
| `python -m tools.sim_radix3_matvec --parallel-dma --shared-quant --ports 4 --quick` | 58 four-port projection commands passed |

The single-DMA tests add back-to-back raw and BF16 64-row commands with a held-off AXI writer. They assert occupancy two and producer stall, stable buffered payload for ten stalled cycles, a simultaneous push/pop at occupancy one, and an empty FIFO at `done`. Row results are distinct 0–63 and checked in order through the existing output-memory oracle. Existing commands also cover random results, faults, canaries, and reset.

Vivado 2025.2 standalone OOC synthesis, radix-3 lane with external quantizer, K26 `-2LV`, 4.000 ns clock, two threads, identical sources except `matvec_dma.sv`:

| Metric | Baseline | Candidate |
| --- | ---: | ---: |
| Worst internal setup slack | +0.146 ns | +0.375 ns |
| Constrained `m_axi_rready` output slack | +1.031 ns | +1.637 ns |
| `m_axi_rready` path delay | 2.893 ns / 9 LUT levels | 2.287 ns / 7 LUT levels |
| CLB LUTs | 5,682 | 5,707 |
| CLB registers | 4,740 | 4,744 |
| CARRY8 / DSP / RAMB36 / RAMB18 | 333 / 130 / 18 / 8 | 333 / 130 / 18 / 8 |

The output comparison uses a zero-nanosecond output-delay constraint to make `m_axi_rready` visible to STA; it is not a board timing claim. The original worst internal path began at `bf16_output` and reached the core activation RAM enable through the ready chain. The candidate worst internal path is inside the scaler's rounding datapath. These are synthesized, unplaced estimates; the full routed control design must establish the actual 250 MHz result.

Reproduction: `tools/probe_matvec_result.tcl`, using the baseline source from `git show 77f3145:rtl/matvec_dma.sv` and the candidate source from this branch. Baseline source SHA-256: `819dc59f21d8f8280bd6d67a1d7cb709db3f2a8a945cb988160f81367755e25d`; candidate source SHA-256: `e870d599ca769bb00fbb85a8a88f51fcb74ec30e3e21527b9ef89c34e7d02ed8`.

## Archived evidence

The baseline and two-entry-FIFO candidate OOC reports are archived in
[`baseline/`](baseline/) and [`candidate/`](candidate/) (timing, constrained
RREADY path, and utilization). The exact probe is [probe.tcl](probe.tcl).

The four simulator outputs are also preserved. The ternary flow emits a vector
JSON rather than a `results.json`; its authoritative 43-command pass line is in
[ternary-xsim.log](simulation/ternary-xsim.log), alongside its
[ternary-vectors.json](simulation/ternary-vectors.json). The radix-3 outputs
record `passed: true` directly: [43 DMA](simulation/radix3-dma-results.json),
[43 external-quant DMA](simulation/radix3-external-quant-results.json), and
[58 four-port shared-quant projection](simulation/radix3-parallel-4shared-results.json).

SHA-256 for archived OOC reports:

| Report | SHA-256 |
| --- | --- |
| Baseline timing | `e3271a4397d0a03037c9836b7a071de2ee703e33d7e63a8afc47e793d7016fb4` |
| Baseline RREADY | `e2e3170f36d2043f17da59e12b250f0395484c56df174f5968c6be736cdad255` |
| Baseline utilization | `c3f04ee7a289613e970ed2fb36413b6b447ce7214dfa10db2886d8eba6ab1842` |
| Candidate timing | `77906344b1e29c439a099ec80d7ac8b31583135ad630c0ca44db5c8a87ae8dc1` |
| Candidate RREADY | `50f6a4e6be6909c4a4607d4a778fe862a682e76c088f2f0391d26f4b8cf03091` |
| Candidate utilization | `9e9ed3e28bba4caedc991b8919977ffa1e01d3150f08c39c069787893e985860` |

SHA-256 for archived simulation outputs:

- Ternary vectors: `240804593e8bc352ae3c89fa63fe7c6f65009b8ce09ace2dfb17a7b0f03835b4`
- Ternary xsim log: `f8ca9c12a2089f292236840495dbc13b4ad0e8e8f3dc452771d573214c040b53`
- Radix-3 DMA result: `6dbdd1de4571cdc5c73eaadcefc2dcc2f365fb7c5ca60b80e79f10de4c7338c9`
- External-quant result: `12b38e907926074f59653737f91890db12de8c00d1a34381716387b78118ea83`
- Four-port shared-quant result: `e03195005b3bc12f25a66853739d7e121c05b8fe7ad4f80e530cc805001aa794`
