# Captured LM-head partition descriptor validation

Base: `cdd099a790b1666bf0db9be792018cee99aed103`. The selected actual routed path was generation state to the partition controller's busy register through live row-count capture-byte/end-address validation: −0.786 ns at 4 ns, 4.718 ns data and 15 levels. Functional checks passed; a subsequent isolated controller OOC synthesis/timing probe is archived in the [OOC receipt](../rc6-head-partition-validate-ooc-2026-10-07/README.md).

The controller now accepts and stores every command field before descriptor work. `DESC_PREP` registers full-width 33-bit row and 41-bit address endpoints; `DESC_VALIDATE` checks the captured descriptor, including 32-bit row overflow, address alignment and scratch bounds, before narrowing rows to `ROW_W` or preparing any partition. Capture overlap and in-place fallback use only captured values. `child_cmd_valid` remains gated by `RUN`; invalid commands finish with descriptor error and no child command or AXI traffic. Valid child launch is two cycles later; invalid completion takes two busy cycles instead of immediate completion. Partition sizes, argmax tie behavior, counters, fault OR, and ACK semantics are unchanged.

| Bounded xsim command | Result |
| --- | --- |
| `python -m tools.sim_lm_head_partition` | PASS, 96 mocked two-port controller commands. |
| `python -m tools.sim_lm_head_partition_select` | PASS, 96/50/51 mocked controller commands for PORTS=2/3/4. |
| `python -m tools.sim_lm_head_parallel_dma` | PASS, 53 real two-port DMA commands with exact logits/argmax, AXI bounds/canaries/faults and reset. |

Tests poison command pins immediately after valid and invalid handshakes, cover full-width row rejection before narrowing, verify invalid completion in two cycles without child launch/AXI traffic, and exercise setup/active reset and reuse. Cases include 33 vocabulary rows and the full 128256-row descriptor boundary; these are vocabulary rows, not input/context tokens, and no full-vocabulary DMA simulation was run.

The three archived JSON results record all simulated source SHA-256 values. Changed source SHA-256: `rtl/lm_head_partition_controller.sv` `db5918c050f6a9d0717529d1621ba6db361f21a7153d8bc3776bf726e5479dab`; two-port TB `143a9a0fed4f7983b7c6876bec4a4f1732c1fc757be0955b6e44ccc4da5cf1f3`; multiport TB `065a0767dcc9f82cfcc3c8db386b85025ae7e9253fe8250ce8b609ef980a039e`; parallel DMA TB `c598c90ec986b0afe7ef713cdc5dfe97de3cee9e8b6bbef2d25b0714332fe9a1`.

The four-port controller OOC result has setup WNS +0.383 ns, TNS 0; hold WHS −0.124 ns, THS −57.765 ns with 472 failing endpoints; pulse WNS +1.725 ns. It uses 988 LUT, 1,219 FF, 0 BRAM and 0 DSP. Live command-to-decision is `NO_PATH`; captured descriptor-to-decision paths have positive setup slack. This OOC result does not establish full-design timing or eliminate the hold failures. No full-design build or board action was run.
