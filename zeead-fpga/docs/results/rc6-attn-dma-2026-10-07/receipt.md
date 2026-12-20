# Captured grouped DMA validation and epsilon add split

Base: `7445136`. Prior full-design post-place physical optimization report at `.cache/rc6-axi-validate-worktree/build/clock_path_probe/critical.rpt` (SHA-256 `cfe0076c2af9a388cecfc131f720b74bd598d8f681b57ad9cc6ccaebd3bc3f4a`) showed a −0.603 ns layer FSM to grouped DMA `busy` path through live address-end validation (15 levels, 6 CARRY8). It also showed `mean` → `epsilon_aligned` at −0.597 ns and `epsilon` → `epsilon_aligned` at −0.585 ns. This branch has no new physical timing result.

The grouped DMA now captures every command field on handshake, sets `busy`, and validates only those captured fields during existing `PREPARE`. Valid commands still enter `START` from `PREPARE` at the same edge as before, with no added child-launch cycle. Invalid commands finish from `PREPARE` one cycle after acceptance with descriptor error, zero work counters, and no child AXI requests. Bounds, 41-bit end arithmetic, Q/Y in-place alias, K/V preservation, sticky status, ACK, and reset behavior are retained. The vector core registers `fp32_order_add(mean,epsilon)` in `EPS_ORDER`, then applies `fp32_align_add` in `EPS_ALIGN`; this exactly composes the prior `fp32_prepare_add` and adds one cycle to RMS normalization. Other vector operations are unchanged.

| Bounded validation | Result |
| --- | --- |
| `tools/sim_grouped_attention.py --quick` | PASS, 15 exact arithmetic commands each for HEADS=2/4, up to 32 tokens |
| `tools/sim_grouped_attention_dma.py` on those quick fixtures | PASS, 47 commands each for HEADS=2/4, including 22 invalid descriptors per run whose live ports are changed to a valid descriptor after acceptance; no rejected AXI traffic, exact DDR output, faults, boundaries, aliases, ACK and reset |
| `tools/sim_grouped_modes.py --fixture-root .` on those quick fixtures | PASS, 45 arithmetic and 77 DMA commands each for HEADS=2/4; 30 single-mode and 15 grouped fixtures per configuration, maximum 32 tokens |
| `tools/sim_vector.py --quick --no-reference` | PASS, 33 commands and 7248 exact result beats including full 2560/6912-element widths, stalls and reset |

The existing quick vector suite finished at 910445 ns on base `7445136` and 910545 ns on this branch. That 10-cycle aggregate difference includes randomized stream scheduling and is not a per-command latency measurement; the deterministic epsilon FSM adds exactly one state transition per accepted RMS command. The grouped DMA valid-command cadence is structurally unchanged because the same `PREPARE`→`START` transition remains, now conditional on the captured descriptor. The previous invalid path completed on the handshake edge; this one completes on the following `PREPARE` edge.

SHA-256 base RTL: `attention_group_dma.sv` `a89e186f92cab2e78784765183e517ee51f77b42e7c038a6690f5db4c4994598`; `bf16_vector_core.sv` `aeb331c627e172276aea2fbb751c7cbc5baf41a788f595131cf1dd219172ab36`.

SHA-256 tested sources: `attention_group_dma.sv` `c79c80b7a54adf7ed77fd1bc2a872c93f0794f92d22dd9aa5dbc52f26afc6f8f`; `bf16_vector_core.sv` `520631037afafe2b604460a56e236a51229ec10f2ead5bffb73e4779a2f8decc`; `sim_grouped_attention.py` `1549f0a597d7a6c0f09a00049565d74e02c55abb7f1e82fe8b94a52894f1ed71`; `attention_group_dma_tb.sv` `f55cc89fff14fe0ca2afa75296b8be17f45eca766e529f2f3d8ffaaebef8190d`. Quick grouped fixture hashes: HEADS=2 `403e2d678f12a17de1b0926d30447fd0388166e5103a89d592e365d104b5000f`, HEADS=4 `40f28723c53c2a927234342b6557593a514d15b9ac0298cd56eb1ebba5a71f33`.

No full build, route, board test, or grouped-core OOC synthesis was run. Structural path cuts and isolated simulation do not prove full-design 250 MHz timing closure.
