# U55C port inventory

Every file in `rtl/`, `boards/`, `ps/`, `scripts/` and `tools/` (298 files), classified for
the KV260 -> Alveo U55C (Vitis/XRT) port. Generated on 2026-11-04 from a marker scan
(regex for KV260/PS/Linux markers: `xck26`, `kv260`, `uio`, `mmap`, `/dev/`,
`DDR_BASE`/`DDR_LIMIT`/`SCRATCH_*`/`PL_CLOCK_HZ`, `S_AXI_HP*`, block-design cells, `xmutil`,
device tree...), followed by a hand review of every rtl/boards/ps/scripts file and of
each tools/ family. Line numbers are where the marker occurs.

- **PORTABLE**: works on the U55C unchanged
- **CONSTANTS**: works, but holds KV260 values that need replacing (lines cited)
- **REWRITE**: PS/board/Linux specific, must be replaced for the Vitis flow
- **DELETE**: no U55C equivalent

Caveat: tools/ rows are classified by family (`sim_*` = xsim testbench drivers, `board_*`
= SSH/UIO runners, `probe_*.tcl` = OOC timing probes) plus per-file markers. A tools/ file
with no markers was marked PORTABLE without reading every line.

| category | files |
|---|---|
| PORTABLE | 180 |
| CONSTANTS | 63 |
| REWRITE | 51 |
| DELETE | 4 |


#### `rtl/`

| file | class | reason |
|---|---|---|
| `attention_dma.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 71,72,73,74. Wrong values reject every HBM address |
| `attention_group_dma.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 185,186,187,188. Wrong values reject every HBM address |
| `attention_group_head.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `attention_group_qk.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `attention_group_v.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `attention_head_engine.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `attention_probability_engine.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `attention_qk_engine.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `attention_weighted_v.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `axi_bandwidth_monitor.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `axi_read_stream.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `axi_write_stream.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_attention_score.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_mul.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_projection_scale.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_quant_element.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_quant_params.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_quantizer.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_rope_pair.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_shared_quantizer.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_to_shared.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bf16_vector_core.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `bitnet_board_pkg.sv` | CONSTANTS | Generated KV260 address map and 245 MHz clock, lines 3,4,5,6,7. Regenerate for the U55C via `tools/gen_board_spec.py` |
| `bitnet_control.sv` | CONSTANTS | Reads back `PL_CLOCK_HZ` at line 1262. The `mv_axi_*[4]` port mux (236-389, 618-714) caps matvec at 4 masters, so it needs rewriting for >4 HBM ports |
| `bitnet_control_wrapper.v` | REWRITE | The Vitis kernel boundary, but its ports are `clk`/`resetn`/`s_axi_*`/40-bit `m_axi_*`. XRT RTL kernels need `ap_clk`, `ap_rst_n`, `s_axi_control` and 64-bit `m_axi_<bundle>`, plus `kernel.xml`. It's a thin rename/pad layer |
| `bitnet_float_pkg.sv` | PORTABLE | Model/numeric package, no board values |
| `bitnet_fp32_pkg.sv` | PORTABLE | Model/numeric package, no board values |
| `bitnet_layer_pkg.sv` | PORTABLE | Model/numeric package, no board values |
| `bitnet_model_pkg.sv` | PORTABLE | Model/numeric package, no board values |
| `bitnet_rope_pkg.sv` | PORTABLE | Model/numeric package, no board values |
| `ddr_test_engine.sv` | CONSTANTS | DDR self-test engine, range-checked against the KV260 window at lines 69,70. A candidate for DELETE in the kernel |
| `decoder_controller.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 51,52,53,81,88. Wrong values reject every HBM address |
| `decoder_engine.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `embedding_controller.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 32,33,52. Wrong values reject every HBM address |
| `fp32_cascade_sum.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `fp32_divide.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `fp32_exp_negative.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `fp32_fma.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `fp32_sqrt.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `generation_controller.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `kv_cache_controller.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 38,58. Wrong values reject every HBM address |
| `layer_controller.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 79,80,81,183. Wrong values reject every HBM address |
| `lm_head_dma.sv` | CONSTANTS | Scratch window checks and `DDR_BASE+EMBEDDING_OFFSET` table address at lines 76,77,78,79,184. The 5120 B row stride is hard-coded bf16 (see Item 5) |
| `lm_head_dot.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `lm_head_engine.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `lm_head_parallel_dma.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `lm_head_partition_controller.sv` | CONSTANTS | KV260 scratch window checks at lines 44,45,46,47. Line 60 `$fatal` limits PORTS to 2..4, and the winner tree is fixed at 4 |
| `lm_head_round.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `lm_head_stream_dot.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `matvec_dma.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 384,385,386,391,392. Wrong values reject every HBM address |
| `matvec_parallel_dma.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `matvec_partition_controller.sv` | CONSTANTS | KV260 DDR window checks at lines 68,69,70,74. The `$fatal` at line 63 also limits PORTS to 1/2/4 |
| `multihead_attention_controller.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 40,63,65. Wrong values reject every HBM address |
| `quant_coeff.mem` | PORTABLE | Data file (ROM init) |
| `quant_scale.mem` | PORTABLE | Data file (ROM init) |
| `quantized_activation_fanout.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `radix3_decode.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `radix3_matvec.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `rope_atan.mem` | PORTABLE | Data file (ROM init) |
| `rope_coefficients.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `rope_frequency.mem` | PORTABLE | Data file (ROM init) |
| `rope_head_engine.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `softmax_row_engine.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `ternary_dot.sv` | PORTABLE | Pure arithmetic. Line 69 only mentions HP3 in a comment. DSP mapping is a U55C tuning question (see Item 1) |
| `ternary_matvec.sv` | PORTABLE | No board constants. Pure logic/arithmetic or package |
| `vector_dma.sv` | CONSTANTS | Range-checks or derives addresses from the KV260 `DDR_*`/`SCRATCH_*` window, lines 85,86,202,203. Wrong values reject every HBM address |

#### `boards/`

| file | class | reason |
|---|---|---|
| `kv260/board_config.tcl` | DELETE | KV260 board/PS config (245 MHz, DDR base 0x8_0000_0000). The Vitis platform `xilinx_u55c_gen3x16_xdma` replaces it |
| `kv260/memory.json` | DELETE | KV260 reserved-DDR map that feeds `gen_board_spec.py`. A new `boards/u55c/memory.json` (HBM layout) replaces it |
| `kv260/pl_clock.xdc` | DELETE | PL clock constraint. Vitis sets the kernel clock via `v++ --kernel_frequency` |

#### `ps/`

| file | class | reason |
|---|---|---|
| `Makefile` | REWRITE | Builds the aarch64 UIO binaries. Replace with an XRT host build (x86, `-lxrt_coreutil`) |
| `attention_bench.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `board_config.h` | REWRITE | KV260 scratch base/size and PL clock (lines 5,6,7,8,9). On U55C these come from XRT buffer objects |
| `control_smoke.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `ddr_bench.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `decoder_bench.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `generation_backpressure.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `generation_bench.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `head_bench.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `layer_bench.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `layer_probe.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `layer_sequence_probe.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `matvec_bench.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `model_config.h` | PORTABLE | Model magic/shape constants only, no board references |
| `model_load.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `model_memory.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `model_memory.h` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `port_bandwidth_bench.c` | REWRITE | HP0/HP1 per-port bandwidth bench, Zynq-specific. Rewrite as a per-HBM-channel bench |
| `reserved_memory.c` | REWRITE | `mmap` of the reserved DDR window at `DDR_BASE`. Replaced by `xrt::bo` HBM allocations |
| `reserved_memory.h` | REWRITE | Reserved-memory API header |
| `token_transport.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |
| `uio_control.c` | REWRITE | Opens `/sys/class/uio` and `mmap`s the AXI-Lite window. XRT `xrt::ip`/`xrt::kernel` replaces it |
| `uio_control.h` | REWRITE | UIO API header |
| `vector_bench.c` | REWRITE | PS-side C on Linux UIO + reserved-memory `mmap`. Becomes XRT host code (`xrt::kernel`, `xrt::bo`) |

#### `scripts/`

| file | class | reason |
|---|---|---|
| `README.md` | PORTABLE | Documentation (describes the KV260 flow, so it needs a U55C section) |
| `board_probe.sh` | DELETE | Runs on the Kria: `xmutil`, `/dev/`, `/sys/class`, device tree. `xbutil examine` replaces it |
| `build_control.tcl` | REWRITE | Runs the KV260 BD implementation flow and reads `board_config`. Replaced by `v++ -l` |
| `check_module_timing.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 13,19. Swap the part |
| `create_control_project.tcl` | REWRITE | Builds the Zynq block design (PS, SmartConnects, `S_AXI_HP*`, clk_wiz). Replaced by `package_xo` + `v++ --link` with HBM `--connectivity.sp`. Also Unix-only (`exec env -u`) |
| `export_control_candidate.tcl` | REWRITE | Exports a KV260 bitstream/firmware candidate. Becomes `.xclbin` packaging |
| `open_control_project.sh` | REWRITE | Opens the KV260 BD project |
| `order_add_probe.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 12,15. Swap the part |
| `probe_control.sh` | CONSTANTS | OOC synthesis of all of control. Includes `bitnet_board_pkg` (line 10), so it works once the pkg is regenerated |
| `probe_head_300.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 11,50,166. Swap the part (also reads `bitnet_board_pkg`) |
| `probe_part.tcl` | PORTABLE | Part is an argument. The KV260 mentions are defaults/comments |
| `probe_softmax_exp4.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 15,36,91. Swap the part |
| `probe_synth.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 8. Swap the part |
| `report_head_300_checkpoint.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 125. Swap the part |
| `resume_control.tcl` | REWRITE | Resumes KV260 BD implementation runs |
| `round_prepare_probe.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 12,15. Swap the part |
| `route_fma_frequency.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 8,15. Swap the part |
| `route_head_sign.tcl` | CONSTANTS | Routes a saved KV260 checkpoint. The part is inherited from the `.dcp`, so it needs re-running from a U55C synth checkpoint |
| `route_head_signed_columns.tcl` | CONSTANTS | Routes a saved KV260 checkpoint. The part is inherited from the `.dcp`, so it needs re-running from a U55C synth checkpoint |
| `route_projection_checkpoint.tcl` | CONSTANTS | Routes a saved KV260 checkpoint. The part is inherited from the `.dcp`, so it needs re-running from a U55C synth checkpoint |
| `run_order_add_probe.sh` | PORTABLE | Wrapper for `order_add_probe.tcl` |
| `run_round_prepare_probe.sh` | PORTABLE | Wrapper for `round_prepare_probe.tcl` |
| `sv_wrapper.py` | PORTABLE | Generates Verilog wrappers for SV modules |
| `synth_dot.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 7,10. Swap the part |
| `synth_generation.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 5. Swap the part |
| `synth_grouped_attention.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 11. Swap the part |
| `synth_grouped_qk.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 11. Swap the part |
| `synth_grouped_v.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 11. Swap the part |
| `synth_head_signed_columns.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 6. Swap the part |
| `synth_limits.tcl` | PORTABLE | Thread caps only |
| `synth_matvec_parallel.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 14,22. Swap the part (also reads `bitnet_board_pkg`) |
| `synth_parallel_head.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 8. Swap the part (also reads `bitnet_board_pkg`) |
| `synth_radix3.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 7,10. Swap the part |
| `synth_radix3_matvec.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 6,10. Swap the part |
| `synth_shared.tcl` | CONSTANTS | OOC/route timing script with `xck26` hard-coded at line 7,10. Swap the part |
| `test_sv_wrapper.py` | PORTABLE | Tests for `sv_wrapper.py` |

#### `tools/`

| file | class | reason |
|---|---|---|
| `__init__.py` | PORTABLE | Package marker. The docstring (line 1) says KV260 |
| `attention_fixtures.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `attention_profile.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `attention_reference.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `audit_attention_decode.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `audit_attention_trace.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `audit_sleef_exp.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `board_attention.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: board_* runner). Port to XRT host calls |
| `board_decoder.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: board_* runner). Port to XRT host calls |
| `board_deploy.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: uio(16) xmutil(6) pl_clock_hz(2) /sys/class(2)). Port to XRT host calls |
| `board_generation.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: kria(1)). Port to XRT host calls |
| `board_head.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: board_* runner). Port to XRT host calls |
| `board_layer.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: board_* runner). Port to XRT host calls |
| `board_matvec.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: board_* runner). Port to XRT host calls |
| `board_memory.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: ddr_base(4) kv260(3) devicetree(1) device(1)). Port to XRT host calls |
| `board_model.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: board_* runner). Port to XRT host calls |
| `board_model_cache.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: uio(1) kria(1)). Port to XRT host calls |
| `board_vector.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: board_* runner). Port to XRT host calls |
| `chat.py` | PORTABLE | Host-side chat/tokenizer frontend |
| `chat_reference_audit.py` | PORTABLE | Host-side chat/tokenizer frontend |
| `chat_tokenizer.py` | PORTABLE | Host-side chat/tokenizer frontend |
| `compare_matvec_dma.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `compare_projection_ports.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `context_hidden_capture.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: mmap(13) board_config(2) scratch_base(1) ddr_base(1)). Port to XRT host calls |
| `context_hidden_compare.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `context_kv_compare.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `context_layer_probe.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `context_layer_trace.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `context_performance_compare.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `context_reference_audit.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `context_stage_compare.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `control_build.py` | REWRITE | KV260 release/bitstream bookkeeping (markers: kv260(3)). Becomes `.xclbin`-based |
| `control_clock.py` | REWRITE | KV260 release/bitstream bookkeeping (markers: PS clock / bitstream). Becomes `.xclbin`-based |
| `decode_bandwidth_bound.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `decoder_board_fixtures.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `dot_vectors.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `exp_approximation.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `fetch_model.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `fetch_reference.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `full_context_acceptance.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: uio(2)). Port to XRT host calls |
| `gen_board_spec.py` | CONSTANTS | Generates `bitnet_board_pkg.sv` from `boards/kv260/memory.json`. KV260 hard-coded at lines 14,15,19,25,30,31,36,37,41. Point it at a U55C spec |
| `gen_model_spec.py` | PORTABLE | Builds or validates the relocatable model image. Works on HBM as one buffer through the HBM switch, but per-channel layout (Phase 2) changes it |
| `gen_quant_tables.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `generation_bandwidth_report.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `generation_board_fixtures.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `generation_profile.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: uio(1) /sys/class(1)). Port to XRT host calls |
| `head_bandwidth_sample.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `head_board_fixtures.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `head_performance_compare.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `kria_control.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: uio(4) kria(3) ssh(2) reserved_memory(2)). Port to XRT host calls |
| `layer_board_fixtures.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `layer_fixtures.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `layer_probe_analyze.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `layer_probe_reference.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `layer_reference.py` | PORTABLE | Host reference model. Line 25 is a NumPy `memmap` of the checkpoint, not device memory |
| `lm_head_audit.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `lm_head_decode_audit.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `lm_head_full_audit.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `matvec_fixtures.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `matvec_vectors.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `model_image.py` | PORTABLE | Builds or validates the relocatable model image. Works on HBM as one buffer through the HBM switch, but per-channel layout (Phase 2) changes it |
| `model_reference.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `model_spec.py` | PORTABLE | Model layout spec. Addresses are already relative (`relative_to_runtime_ddr_base`, line 103) |
| `numerical.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `pack_model.py` | PORTABLE | Builds or validates the relocatable model image. Works on HBM as one buffer through the HBM switch, but per-channel layout (Phase 2) changes it |
| `package_control.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: zynqmp(6) uio(2) dtbo(2) xmutil(1)). Port to XRT host calls |
| `performance_report.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `port_bandwidth_report.py` | CONSTANTS | Analysis keyed to the HP0-HP3 port names (markers: hp1(21) hp0(17)). Rename to HBM channels |
| `prepare_release_assets.py` | REWRITE | KV260 release/bitstream bookkeeping (markers: aarch64(1)). Becomes `.xclbin`-based |
| `probe_add_align.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 18. Swap the part |
| `probe_address_bf16.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 24. Swap the part |
| `probe_ddr_pattern.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 17. Swap the part |
| `probe_divide_stages.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 15. Swap the part |
| `probe_fp32_fma_stage.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 17. Swap the part |
| `probe_fp32_pack_round.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 15. Swap the part |
| `probe_generation_append.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 8. Swap the part |
| `probe_group_dma_check.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 20. Swap the part |
| `probe_head_partition_validate.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 13. Swap the part |
| `probe_layer_validate.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 17. Swap the part |
| `probe_lm_head_final_read.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 30. Swap the part |
| `probe_lm_head_validate.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 16. Swap the part |
| `probe_matvec_check.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 10,24. Swap the part |
| `probe_matvec_result.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 23. Swap the part |
| `probe_qk_query.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 16. Swap the part |
| `probe_quant_operand.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 10,19. Swap the part |
| `probe_radix3_reset.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 8. Swap the part |
| `probe_rope_round_stage.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 14. Swap the part |
| `probe_round_groups.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 14. Swap the part |
| `probe_softmax_stage.tcl` | CONSTANTS | Module timing probe with `xck26` hard-coded at line 10. Swap the part |
| `qk_contract.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `quant_vectors.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `radix3.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `radix3_model.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `reference_oracle.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `release_bundle.py` | REWRITE | KV260 release/bitstream bookkeeping (markers: kv260(1)). Becomes `.xclbin`-based |
| `rms_reduction_audit.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `rope_constants.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `run_bandwidth_mmio.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `run_head4_ownership.py` | CONSTANTS | Analysis keyed to the HP0-HP3 port names (markers: hp3(3)). Rename to HBM channels |
| `sim_attention_dma.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_attention_head.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_attention_qk.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_attention_score.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_axi.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_bf16_mul_partial.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_cascade_body_ii.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_cascade_sum.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_control_clock.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_decoder.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_decoder_bench.py` | REWRITE | Simulates the PS UIO bench flow |
| `sim_dot.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_embedding.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_exp_negative.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_fp32.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_fp32_divide_stage.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_fp32_fma.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_fp32_fma_stage.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_fp32_pack_round.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_fp32_split_mul.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_generation.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_grouped_attention.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_grouped_attention_dma.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_grouped_modes.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_grouped_qk.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_grouped_v.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_kv_cache.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_layer.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_lm_head_dma.py` | CONSTANTS | xsim testbench driver. Hard-codes the KV260 `0x800000000` base at line(s) 70 |
| `sim_lm_head_dot.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_lm_head_engine.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_lm_head_parallel_dma.py` | CONSTANTS | xsim testbench driver. Hard-codes the KV260 `0x800000000` base at line(s) 70 |
| `sim_lm_head_partition.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_lm_head_partition_select.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_lm_head_round.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_lm_head_stream.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_matvec.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_matvec_partition.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_multihead.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_qk_repro.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_qk_scale_exhaustive.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_quant.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_quantized_fanout.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_radix3.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_radix3_matvec.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_radix3_reset.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_rope.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_rope_coefficients.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_rope_head.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_rope_round_stage.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_scale.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_shared.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_shared_quantizer.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_sleef_exp.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_softmax.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_softmax_repro.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_softmax_short.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_softmax_stage.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_timing_repairs_quick.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_vector.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_vector_dma.py` | PORTABLE | xsim testbench driver. Compiles `bitnet_board_pkg` and so follows its values |
| `sim_weighted_v.py` | PORTABLE | xsim testbench driver, no board references |
| `sim_weighted_v_repro.py` | PORTABLE | xsim testbench driver, no board references |
| `sleef_exp_contract.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `sleef_exp_probe.c` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `softmax_contract.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `stage_sampling.py` | REWRITE | Talks to the Kria over SSH/UIO/`mmap` or the reserved DDR (markers: uio(8) mmap(5) /sys/class(1)). Port to XRT host calls |
| `vector_fixtures.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `verify_model.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
| `weighted_v_contract.py` | PORTABLE | Host-side reference/fixture/analysis code, no board markers |
