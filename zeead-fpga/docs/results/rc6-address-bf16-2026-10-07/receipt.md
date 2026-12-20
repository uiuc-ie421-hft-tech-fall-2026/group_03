# KV slot address and BF16 product specialization

Base: `4b6d92c`. The prior full-chip post-place probe in `.cache/rc6-qk-query-worktree/build/clock_path_probe/critical.rpt` (SHA-256 `76f27eb4789dccf09a2555cbb3bcbb81435b84237300933fa4a4340fa08c7fae`) identified a −0.858 ns DSP-to-`copy_dst_addr` path in the KV controller, with additional vector second-product and RoPE product paths. This branch has no full-chip timing result.

The KV controller forms a nine-bit `[layer,K/V,head]` slot index, concatenates its validated 12-bit position and eight zero byte bits, then adds the actual cache base once. The base `0x840275000` is not head-slot aligned, and this addition preserves its carries. A compile-time guard pins the address formula to the model dimensions (30 layers, five KV heads, 128 elements/head, 4096 positions). Lookup and append keep their original command cadence. In the vector core, only the second BF16×BF16 normalization-weight product uses the previously proven exact `bf16_mul_partial`; the mixed FP32 first product is unchanged. All four RoPE BF16×BF16 products use that same exact helper, including sign-flipped high input. Their pipeline stages and rounding remain unchanged.

| Bounded simulation | Result |
| --- | --- |
| `tools/sim_kv_cache.py --bounded` | PASS, 270 controller commands: low and highest layer, all grouped-query head mappings, positions 0–3, 4095/4096 boundary rejection, failures, clear, ACK and reset |
| `tools/sim_kv_cache.py --dma` | PASS, 1219 cache commands through real vector DMA, exact DDR prefixes, faults, canaries and reset; at most 18 actual tokens |
| `tools/sim_multihead.py --bounded --group-heads {1,2,4}` | PASS, respectively 176/126/101 controller commands, up to four actual tokens |
| `tools/sim_layer.py --bounded --group-heads {1,2,4}` | PASS, respectively 384/334/309 layer commands with behavioral engine peers |
| `tools/sim_vector.py --quick --no-reference` | PASS, 33 commands and 7248 exact beats including full 2560/6912-element widths |
| `tools/sim_rope.py --quick` | PASS, 512 independent BF16 pairs with stalls, markers and reset |

The KV test runner and two testbench cache/scratch constants were updated from a stale older layout to the independent current `model/layout.json` offset `1076318208`; the first run failed at the old oracle base, and the corrected bounded run passed. No model layout or runtime RTL interface changed.

Three baseline/candidate pairs ran sequentially with two Vivado threads, standalone unplaced OOC synthesis and a 4.000 ns clock. Full utilization and targeted path reports are archived in `ooc/`.

| Module | LUT base→new | FF base→new | BRAM base→new | DSP base→new | Worst slack base→new |
| --- | ---: | ---: | ---: | ---: | ---: |
| KV controller | 433→421 | 686→639 | 0→0 | 2→0 | +0.178→+1.130 ns |
| Vector core | 5971→5862 | 5208→5175 | 4→4 | 4→2 | −0.340→−0.340 ns |
| RoPE pair | 2546→2240 | 1850→1586 | 0→0 | 8→0 | +0.183→+0.157 ns |

The KV targeted destination path changed from DSP→`copy_dst_addr` (3.783 ns data, 10 levels) to `is_value`→`copy_dst_addr` (1.347 ns, four levels). The vector targeted second-product path changed from a DSP path (2.526 ns data, 2.118 ns logic) to fabric (2.555 ns data, 1.219 ns logic); the overall worst path remains in the divider. The RoPE targeted product path likewise changed from a DSP path (2.538 ns data, 2.118 ns logic) to fabric (2.594 ns data, 1.219 ns logic), while the overall worst path remains in sum-round preparation. Thus OOC does **not** show a net targeted-delay improvement for the two BF16 paths, although it shows DSP and area relief. These unplaced estimates do not establish routed 250 MHz closure.

SHA-256 base RTL: `kv_cache_controller.sv` `66f6978eeb2d7caf94c2b4cba7222e04e0b9a174434dfb773dfccb5747f4136d`; `bf16_vector_core.sv` `520631037afafe2b604460a56e236a51229ec10f2ead5bffb73e4779a2f8decc`; `bf16_rope_pair.sv` `b6c646636c0587e55ab9979a6bc0b3647d6d6329852324a4cf77a5ddfffcf365`.

SHA-256 tested RTL: `kv_cache_controller.sv` `21b68805e2856daed9b63200cb7fcd1cca1179537f58dbc1da11666ceb6ee8e9`; `bf16_vector_core.sv` `15d3f4e7e9d6d75206b22a14a28dcf279e7b50aaf14460a1d37e0867b51f5a06`; `bf16_rope_pair.sv` `4e0f8afa05466d7cf8e95fe7f49f02b39765328c227d4d39fa2928a9cc90e54f`; probe script `f405b9dc17dda361da0ec1e7bbc9e72b1a6c937ab0304adb10258a23555b0e66`.

Core synthesis completed at 13:19 PDT on 2026-10-07: **91,199 LUT, 73,067 FF, 136 BRAM tiles and 612 DSPs**. Relative to the query candidate, this saves 479 LUT, 519 FF and 12 DSPs; BRAM is unchanged. Full synthesis subsequently passed at 13:21:33 PDT; implementation launched at 13:21:35. Routing and FPGA acceptance remain pending. The archived build-input hashes bind this trial to its tested sources.

Read-only post-place physical-optimization probe: WNS **−0.567 ns**, versus −0.858 ns in the query candidate at this stage. This is not routed acceptance. The leading path is DDR diagnostic seed→mismatch-counter enable (4.293 ns data, nine logic levels, 64.9% estimated routing). Prior KV address and second-vector-product paths are absent from the leading source families. Other remaining families include QK readiness→AXI register-slice enable, vector length→divider normalization, and RoPE generator rounding preparation. Full routing continues unchanged.
