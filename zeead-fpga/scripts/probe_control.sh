#!/bin/sh
# Synthesize the whole control module out of context at a chosen thread count.
# Vivado resolves $readmemh relative to its working directory, so run from rtl.
set -e
root=$(cd "$(dirname "$0")/.." && pwd)
threads=${1:-4}
cd "$root/rtl"
PROBE_THREADS=$threads exec "${VIVADO_BIN:-/tools/Xilinx/2025.2/Vivado/bin}/vivado" \
    -mode batch -nojournal -nolog -source ../scripts/probe_synth.tcl -tclargs bitnet_control \
    bitnet_board_pkg.sv bitnet_model_pkg.sv bitnet_float_pkg.sv bf16_mul.sv \
    bf16_projection_scale.sv bf16_quant_params.sv bf16_quant_element.sv bf16_quantizer.sv \
    ternary_dot.sv ternary_matvec.sv axi_read_stream.sv axi_write_stream.sv \
    ddr_test_engine.sv matvec_dma.sv bitnet_fp32_pkg.sv fp32_divide.sv fp32_sqrt.sv \
    fp32_cascade_sum.sv bf16_vector_core.sv bitnet_rope_pkg.sv rope_coefficients.sv bf16_rope_pair.sv rope_head_engine.sv vector_dma.sv fp32_fma.sv fp32_exp_negative.sv bf16_attention_score.sv attention_qk_engine.sv softmax_row_engine.sv attention_probability_engine.sv attention_weighted_v.sv attention_head_engine.sv attention_dma.sv bitnet_layer_pkg.sv kv_cache_controller.sv multihead_attention_controller.sv layer_controller.sv embedding_controller.sv decoder_controller.sv decoder_engine.sv lm_head_round.sv lm_head_dot.sv lm_head_stream_dot.sv lm_head_engine.sv lm_head_dma.sv generation_controller.sv bitnet_control.sv
