# Matvec weight-input FIFO candidate

Base `f6e401c1fb75a98a3a01ea18380b06f11d361557`. A two-entry `{last,data[127:0]}` FIFO now sits between the AXI weight reader and the ternary/radix-3 core. Reader readiness in `WEIGHTS` uses registered FIFO occupancy only. The core consumes queued weights in `WEIGHTS` and `DRAIN`, and completion waits for an empty weight FIFO as well as core and writer completion. Activation, scalar-scale, quantization and result paths are unchanged. The FIFO starts each command empty and is cleared by reset.

The first weight beat reaches the core one cycle after AXI acceptance. At occupancy one, simultaneous push/pop supports one weight beat per cycle. When the FIFO becomes full, a pop can require one recovery bubble because read readiness deliberately does not look ahead to core readiness. `compute_stalls` now counts cycles with a buffered weight beat blocked by the core, including `DRAIN`; its values are not directly comparable with the previous reader-side definition. This is a timing candidate, not a throughput or board acceptance claim.

## Bounded simulation

All tests used synthetic fixtures without a checkpoint or long token context. The single-DMA quick suites each passed 45 commands with CPU-reference rows, BF16 projection, AXI faults, bounds, canaries and reset. The testbench additionally verified that the weight FIFO fills to two entries, holds `{last,data}` while the output writer is stalled, drains before command completion, clears while queued data exists on reset, and handles AXI RLAST corruption.

| Command | Outcome |
|---|---|
| `.venv/bin/python -m tools.sim_matvec --dma --quick` | PASS, 45 ternary DMA commands |
| `.venv/bin/python -m tools.sim_radix3_matvec --dma --quick` | PASS, 45 radix-3 DMA commands |
| `.venv/bin/python -m tools.sim_radix3_matvec --external-quant --quick` | PASS, 45 external-quant radix-3 DMA commands |
| `.venv/bin/python -m tools.sim_radix3_matvec --parallel-dma --shared-quant --ports 4 --quick` | PASS, 58 four-port shared-quant commands; 236 concurrent-read cycles |

## Standalone 4 ns OOC synthesis

Sequential two-thread baseline/candidate runs used existing `tools/probe_matvec_result.tcl`, top `matvec_dma`, `RADIX3=1`, `EXTERNAL_QUANT=1`. Reports remain under `build/matvec_result_probe/{baseline,candidate}/`. Both are **synthesized and unplaced**. The motivating full-system **routed** path in the address candidate was `core_result_count` through radix reduction/decoder readiness to an AXI slice CE, −0.818 ns, 4.571 ns data with 74% routing. Standalone output timing is not directly comparable with that full-system route.

| Metric | Baseline | Candidate |
|---|---:|---:|
| `m_axi_rready` path slack | +1.680 ns | +2.656 ns |
| `m_axi_rready` path data / LUT levels | 2.244 ns / 7 | 1.268 ns / 4 |
| `m_axi_rready` source | radix dot reduction valid | radix setup-pending |
| Overall worst slack (scaler path) | +0.375 ns | +0.375 ns |
| LUT | 5686 | 5801 |
| FF | 4747 | 4751 |
| CARRY8 | 333 | 333 |
| BRAM / DSP | 22 / 130 | 22 / 130 |

The core-result/decoder-ready chain no longer appears in the worst standalone reader-ready path. The FIFO adds 115 LUT and 4 FF after synthesis; its 129-bit by two-entry storage inferred LUTRAM. No full build, route, or board run was made from this branch.

## Source hashes

| Source | SHA-256 |
|---|---|
| Base `rtl/matvec_dma.sv` | `e870d599ca769bb00fbb85a8a88f51fcb74ec30e3e21527b9ef89c34e7d02ed8` |
| Candidate `rtl/matvec_dma.sv` | `ccdd1d1b193768d80a256984532c7466c7d6d574e3ee266a79d1e7cebac54e51` |
| `tests/matvec_dma_tb.sv` | `2ab337ce11d2249bf7744f82dcc5d206ed5eb031de3145e5a93d1dfb924d3b15` |
| `tools/probe_matvec_result.tcl` | `211de15ba25171622d35d622bd378ac2ddc531bd639bc159f2a0ae5e0399b500` |
