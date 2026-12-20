# LM-head finalizer read register

Base: `0c4b12803b9512e6d250ce5d5a4fb02e427a6388` (`performance-rc6-group-dma-check`). This candidate inserts `FIN_READ` between finalizer column selection and the four 42-bit pair additions. Eight selected operands are registered; the existing pair/half/column/fold/round order and accumulator banks are unchanged. The last product reserves the completed bank before `FIN_READ`, and the following row writes the other bank.

## Bounded XSim evidence

| Check | Result |
| --- | --- |
| Continuous stream, `python3 -m tools.sim_lm_head_stream` | PASS: two commands of three 320-beat rows, every beat accepted through both row boundaries; the second command blocks output and holds the next final beat for eight cycles. |
| Same stream test, direct XSim profile with base dot RTL from `git show 0c4b128:rtl/lm_head_stream_dot.sv` | Six finalizers: **47 clocks** each from last product to `out_valid`. The baseline copy of the test omits only its new `FIN_READ` state-name assertion. |
| Same stream test, candidate RTL | Six finalizers: **57 clocks** each. Exact outputs and row-bank assertions pass; +10 clocks/row, below the 320-beat row interval. |
| `tools.sim_lm_head_engine` | PASS: 20 commands, full 2560-element hidden vectors, exact logits/argmax, malformed markers, range faults, output stalls and reset. |
| `tools.sim_lm_head_dma` | PASS: 37 commands, exact AXI DMA logits/argmax, invalid descriptors, faults and reset. |
| `tools.sim_lm_head_parallel_dma` | PASS: 53 commands, exact two-lane DMA logits/argmax, 33-vocabulary-row tail case, faults, backpressure and reset. |

The stream test checks that `FIN_READ` and `FIN_PAIR` read the completed bank, that the next first product uses the other bank, and that a blocked output cannot accept the following row's last beat. The exact suites use synthetic bounded data; no full-vocabulary or long-context simulation was run. No synthesis, OOC timing probe, implementation, or board test was run; the routing benefit remains unmeasured.

## Source and result hashes (SHA-256)

| File | Hash |
| --- | --- |
| Base `rtl/lm_head_stream_dot.sv` | `43f22553e8eb4d12926df94521b2eb941ac6eb3a34cffda11a23dcc5d3fd8e8e` |
| Candidate `rtl/lm_head_stream_dot.sv` | `7f6a1e23e20284cefacad984abba1da221b723edd6a0be3f2ce9cacb3023b158` |
| `tests/lm_head_stream_engine_tb.sv` | `2e5a8aecdd128c9eb009fa5a136ac99315d2742f80dd7d242d12b41c1e874eb5` |
| `build/lm_head_engine_sim/results.json` | `ed5230932841b2dbca3148bff3a06b1e6cd2e36f197bac963033b0caa302d668` |
| `build/lm_head_dma_sim/results.json` | `4bb3cc4d53b71cbe4ac2d480d31ce0b51b73a21717dfb94a78ba208fe9408385` |
| `build/lm_head_parallel_dma_sim/results.json` | `5eccc48e690c435ff4086c4f2798d2d70e55fac0a2db508c244fdd75423d0de8` |

The three `results.json` files are generated under ignored `build/` directories by their recorded tools, and each records source hashes and a passing command count.
