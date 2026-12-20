# BF16 quantizer operand stage

Base: `6ed7a5c4a3150296f54728f7a28725c06e1efab5`. The final routed predecessor path from quantizer RAM data to `bf16_quant_element.product_q` had −0.546 ns slack at 4 ns (4.146 ns data, 66.8% logic, nine levels). Candidate-only synthesis is recorded below; full routing remains pending.

An added elastic stage captures the decoded 8-bit BF16 mantissa, 24-bit scale significand, exact power, bank, sign, last, and error before the existing 8×24 product. Product arithmetic, leading-bit selection, rounding, ROM lookup, and output bits are unchanged. The stage follows the existing valid/ready pattern: a stalled downstream stage holds its operands and tags; reset clears validity. Unstalled element latency is seven cycles instead of six; the element still accepts and emits one item per cycle when ready. The full-vector quantizer has one additional element-pipeline cycle, while its vector load and parameter calculation are unchanged.

| Bounded command | Result |
| --- | --- |
| `python -m tools.sim_quant` | PASS, 2,208,216 exact element vectors, randomized input/output stalls and full-pipeline reset; directed seven-cycle latency and 16 continuous input/output cycles. |
| `python -m tools.sim_quant --params` | PASS, 32,768 parameter cases; the unchanged parameter pipeline retains its original latency test. |
| `python -m tools.sim_quant --vector` | PASS, 19 independent vector cases, including 6912 elements, invalid dimensions/markers, stalls, and load/output reset. |
| `python -m tools.sim_radix3_matvec --quick --parallel-dma --ports 4 --shared-quant` | PASS, 58 four-port projection DMA commands with shared BF16 quantization, exact CPU-reference row sums, faults, bounds, canaries, and reset; at most 25 rows per command. |

The archived logs contain each simulator's PASS line; `shared4-results.json` records source/vector SHA-256 values. Changed source SHA-256: `rtl/bf16_quant_element.sv` `4a0c5f54705ba2a6a4689dc7ca1e66b55df292329c103f55df7c001d4875dbe1`, `tests/bf16_quant_tb.sv` `388a41c0f0a43af0089ef2c8a9d47a491151094f9ad72794e0cf65fac917f136`. No full context, full vocabulary, board test or implementation was run during functional checks.

## Standalone synthesis

One two-thread, 4 ns synthesis of the full quantizer passed with setup WNS
**+0.380 ns**, 1,019 LUT / 638 FF / 12 BRAM / 1 DSP. The new operand registers
are absorbed into the DSP input registers. RAM-to-operand slack is +2.023 ns;
the overall worst setup path is later rounding-to-coefficient-ROM logic.
The operand-to-product query misses absorbed names and is not independent
proof of that path. No baseline synthesis comparison is claimed.

Unplaced hold WNS is **−0.124 ns**, THS −3.140 ns; pulse slack +1.423 ns.
These are OOC estimates, not routed signoff. Full implementation must pass
hold/pulse checks and the explicit setup allowance before board testing.
Reports, synthesis log and source hashes are in [ooc](ooc/summary.json).
