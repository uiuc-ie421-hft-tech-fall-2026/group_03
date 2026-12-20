`timescale 1ns / 1ps
// Shared embedding/layer/final-norm control. Arithmetic/DMA engines remain
// external and are owned exclusively until busy falls. Direct layer diagnostics
// reuse the same layer/cache controller; clear decoder context after using them.
module decoder_engine #(parameter integer GROUP_HEADS=1,
                        parameter logic [39:0] CHANNEL_BASE=0, CHANNEL_STRIDE=0) (
    input logic clk,
    input logic resetn,
    input logic engines_idle,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic cmd_clear,
    input logic [31:0] cmd_token,
    input logic [12:0] cmd_position,
    input logic ack,
    output logic busy,
    output logic done,
    output logic faulted,
    output logic [5:0] errors,
    output logic [1:0] embedding_errors,
    output logic [5:0] layer_errors,
    output logic [6:0] norm_errors,
    output logic [5:0] active_stage,
    output logic [5:0] completed_layers,
    output logic stage_done,
    output logic [12:0] valid_tokens,
    output logic [31:0] cycles,
    output logic [39:0] result_addr,
    input logic direct_cmd_valid,
    output logic direct_cmd_ready,
    input logic direct_cmd_clear,
    input logic [5:0] direct_cmd_layer,
    input logic [12:0] direct_cmd_position,
    input logic [39:0] direct_cmd_x_addr,
    input logic [39:0] direct_cmd_y_addr,
    input logic [39:0] direct_cmd_workspace_addr,
    input logic direct_ack,
    output logic direct_busy,
    output logic direct_done,
    output logic direct_faulted,
    output logic [5:0] direct_errors,
    output logic [6:0] direct_vector_errors,
    output logic [8:0] direct_matvec_errors,
    output logic [3:0] direct_multihead_errors,
    output logic [2:0] direct_cache_errors,
    output logic [6:0] direct_copy_errors,
    output logic [5:0] direct_attention_errors,
    output logic [4:0] direct_active_stage,
    output logic [4:0] direct_completed_stages,
    output logic direct_stage_done,
    output logic [31:0] direct_cycles,
    output logic vec_cmd_valid,
    input logic vec_cmd_ready,
    output logic [2:0] vec_op,
    output logic [15:0] vec_length,
    output logic [15:0] vec_position,
    output logic [31:0] vec_epsilon,
    output logic [39:0] vec_a_addr,
    output logic [39:0] vec_b_addr,
    output logic [39:0] vec_y_addr,
    output logic vec_ack,
    input logic vec_done,
    input logic [6:0] vec_result_errors,
    output logic mv_cmd_valid,
    input logic mv_cmd_ready,
    output logic [39:0] mv_activation_addr,
    output logic [39:0] mv_weight_addr,
    output logic [39:0] mv_result_addr,
    output logic [39:0] mv_scale_addr,
    output logic [15:0] mv_cols,
    output logic [15:0] mv_rows,
    output logic [15:0] mv_weight_scale,
    output logic mv_int16,
    output logic mv_bf16_input,
    output logic mv_bf16_output,
    output logic mv_scale_from_ddr,
    output logic signed [8:0] mv_shift,
    output logic mv_ack,
    input logic mv_done,
    input logic [8:0] mv_result_errors,
    output logic attn_cmd_valid,
    input logic attn_cmd_ready,
    output logic [39:0] attn_q_addr,
    output logic [39:0] attn_k_addr,
    output logic [39:0] attn_v_addr,
    output logic [39:0] attn_y_addr,
    output logic [12:0] attn_tokens,
    output logic [12:0] attn_position,
    output logic attn_ack,
    input logic attn_done,
    input logic [5:0] attn_result_errors
);
    logic seq_emb_cmd_valid;
    logic seq_emb_cmd_ready;
    logic [31:0] seq_emb_token;
    logic [39:0] seq_emb_y_addr;
    logic seq_emb_ack;
    logic seq_emb_done;
    logic [1:0] seq_emb_result_errors;
    logic seq_layer_cmd_valid;
    logic seq_layer_cmd_ready;
    logic seq_layer_clear;
    logic [5:0] seq_layer_index;
    logic [12:0] seq_layer_position;
    logic [39:0] seq_layer_x_addr;
    logic [39:0] seq_layer_y_addr;
    logic [39:0] seq_layer_workspace_addr;
    logic seq_layer_ack;
    logic seq_layer_done;
    logic [5:0] seq_layer_result_errors;
    logic seq_vec_cmd_valid;
    logic seq_vec_cmd_ready;
    logic [2:0] seq_vec_op;
    logic [15:0] seq_vec_length;
    logic [31:0] seq_vec_epsilon;
    logic [39:0] seq_vec_a_addr;
    logic [39:0] seq_vec_b_addr;
    logic [39:0] seq_vec_y_addr;
    logic seq_vec_ack;
    logic seq_vec_done;
    logic [6:0] seq_vec_result_errors;
    logic lc_cmd_valid;
    logic lc_cmd_ready;
    logic lc_cmd_clear;
    logic [5:0] lc_cmd_layer;
    logic [12:0] lc_cmd_position;
    logic [39:0] lc_cmd_x_addr;
    logic [39:0] lc_cmd_y_addr;
    logic [39:0] lc_cmd_workspace_addr;
    logic lc_ack;
    logic lc_busy;
    logic lc_done;
    logic lc_faulted;
    logic [5:0] lc_errors;
    logic [6:0] lc_vector_errors;
    logic [8:0] lc_matvec_errors;
    logic [3:0] lc_multihead_errors;
    logic [2:0] lc_cache_errors;
    logic [6:0] lc_copy_errors;
    logic [5:0] lc_attention_errors;
    logic [4:0] lc_active_stage;
    logic [4:0] lc_completed_stages;
    logic lc_stage_done;
    logic [31:0] lc_cycles;
    logic lc_vec_cmd_valid;
    logic lc_vec_cmd_ready;
    logic [2:0] lc_vec_op;
    logic [15:0] lc_vec_length;
    logic [15:0] lc_vec_position;
    logic [31:0] lc_vec_epsilon;
    logic [39:0] lc_vec_a_addr;
    logic [39:0] lc_vec_b_addr;
    logic [39:0] lc_vec_y_addr;
    logic lc_vec_ack;
    logic lc_vec_done;
    logic [6:0] lc_vec_result_errors;
    logic lc_mv_cmd_valid;
    logic lc_mv_cmd_ready;
    logic [39:0] lc_mv_activation_addr;
    logic [39:0] lc_mv_weight_addr;
    logic [39:0] lc_mv_result_addr;
    logic [39:0] lc_mv_scale_addr;
    logic [15:0] lc_mv_cols;
    logic [15:0] lc_mv_rows;
    logic [15:0] lc_mv_weight_scale;
    logic lc_mv_int16;
    logic lc_mv_bf16_input;
    logic lc_mv_bf16_output;
    logic lc_mv_scale_from_ddr;
    logic signed [8:0] lc_mv_shift;
    logic lc_mv_ack;
    logic lc_mv_done;
    logic [8:0] lc_mv_result_errors;
    logic lc_attn_cmd_valid;
    logic lc_attn_cmd_ready;
    logic [39:0] lc_attn_q_addr;
    logic [39:0] lc_attn_k_addr;
    logic [39:0] lc_attn_v_addr;
    logic [39:0] lc_attn_y_addr;
    logic [12:0] lc_attn_tokens;
    logic [12:0] lc_attn_position;
    logic lc_attn_ack;
    logic lc_attn_done;
    logic [5:0] lc_attn_result_errors;
    logic [6:0] emb_copy_errors;
    logic copy_valid,copy_ready,copy_ack;
    logic [39:0] copy_src,copy_dst;
    logic [15:0] copy_length;
    logic seq_ready;
    wire select_layer=!busy || seq_layer_clear || (active_stage>0 && active_stage<=30);
    wire select_embedding=busy && !select_layer && active_stage==0;
    wire select_norm=busy && !select_layer && !select_embedding;
    assign cmd_ready=seq_ready && !lc_busy && engines_idle;
    assign direct_cmd_ready=!busy && !cmd_valid && lc_cmd_ready && engines_idle;
    assign direct_busy=lc_busy;
    assign direct_done=lc_done;
    assign direct_faulted=lc_faulted;
    assign direct_errors=lc_errors;
    assign direct_vector_errors=lc_vector_errors;
    assign direct_matvec_errors=lc_matvec_errors;
    assign direct_multihead_errors=lc_multihead_errors;
    assign direct_cache_errors=lc_cache_errors;
    assign direct_copy_errors=lc_copy_errors;
    assign direct_attention_errors=lc_attention_errors;
    assign direct_active_stage=lc_active_stage;
    assign direct_completed_stages=lc_completed_stages;
    assign direct_stage_done=lc_stage_done;
    assign direct_cycles=lc_cycles;
    decoder_controller sequence_control (
        .clk(clk),
        .resetn(resetn),
        .cmd_valid(cmd_valid && cmd_ready),
        .cmd_ready(seq_ready),
        .cmd_clear(cmd_clear),
        .cmd_token(cmd_token),
        .cmd_position(cmd_position),
        .ack(ack),
        .busy(busy),
        .done(done),
        .faulted(faulted),
        .errors(errors),
        .embedding_errors(embedding_errors),
        .layer_errors(layer_errors),
        .norm_errors(norm_errors),
        .active_stage(active_stage),
        .completed_layers(completed_layers),
        .stage_done(stage_done),
        .valid_tokens(valid_tokens),
        .cycles(cycles),
        .result_addr(result_addr),
        .emb_cmd_valid(seq_emb_cmd_valid),
        .emb_cmd_ready(seq_emb_cmd_ready),
        .emb_token(seq_emb_token),
        .emb_y_addr(seq_emb_y_addr),
        .emb_ack(seq_emb_ack),
        .emb_done(seq_emb_done),
        .emb_result_errors(seq_emb_result_errors),
        .layer_cmd_valid(seq_layer_cmd_valid),
        .layer_cmd_ready(seq_layer_cmd_ready),
        .layer_clear(seq_layer_clear),
        .layer_index(seq_layer_index),
        .layer_position(seq_layer_position),
        .layer_x_addr(seq_layer_x_addr),
        .layer_y_addr(seq_layer_y_addr),
        .layer_workspace_addr(seq_layer_workspace_addr),
        .layer_ack(seq_layer_ack),
        .layer_done(seq_layer_done),
        .layer_result_errors(seq_layer_result_errors),
        .vec_cmd_valid(seq_vec_cmd_valid),
        .vec_cmd_ready(seq_vec_cmd_ready),
        .vec_op(seq_vec_op),
        .vec_length(seq_vec_length),
        .vec_epsilon(seq_vec_epsilon),
        .vec_a_addr(seq_vec_a_addr),
        .vec_b_addr(seq_vec_b_addr),
        .vec_y_addr(seq_vec_y_addr),
        .vec_ack(seq_vec_ack),
        .vec_done(seq_vec_done),
        .vec_result_errors(seq_vec_result_errors)
    );
    embedding_controller embedding (
        .clk(clk),.resetn(resetn),.cmd_valid(seq_emb_cmd_valid),.cmd_ready(seq_emb_cmd_ready),
        .cmd_token(seq_emb_token),.cmd_y_addr(seq_emb_y_addr),.ack(seq_emb_ack),
        .busy(),.done(seq_emb_done),.errors(seq_emb_result_errors),.copy_errors(emb_copy_errors),.cycles(),
        .copy_cmd_valid(copy_valid),.copy_cmd_ready(copy_ready),.copy_ack(copy_ack),
        .copy_src_addr(copy_src),.copy_dst_addr(copy_dst),.copy_length(copy_length),
        .copy_done(vec_done),.copy_result_errors(vec_result_errors)
    );
    assign seq_layer_cmd_ready=lc_cmd_ready;
    assign seq_layer_done=lc_done;
    assign seq_layer_result_errors=lc_errors;
    assign seq_vec_cmd_ready=vec_cmd_ready && select_norm;
    assign seq_vec_done=vec_done;
    assign seq_vec_result_errors=vec_result_errors;
    assign copy_ready=vec_cmd_ready && select_embedding;
    assign lc_cmd_valid=busy ? seq_layer_cmd_valid : (direct_cmd_valid && direct_cmd_ready);
    assign lc_cmd_clear=busy ? seq_layer_clear : direct_cmd_clear;
    assign lc_cmd_layer=busy ? seq_layer_index : direct_cmd_layer;
    assign lc_cmd_position=busy ? seq_layer_position : direct_cmd_position;
    assign lc_cmd_x_addr=busy ? seq_layer_x_addr : direct_cmd_x_addr;
    assign lc_cmd_y_addr=busy ? seq_layer_y_addr : direct_cmd_y_addr;
    assign lc_cmd_workspace_addr=busy ? seq_layer_workspace_addr : direct_cmd_workspace_addr;
    assign lc_ack=busy ? seq_layer_ack : direct_ack;
    layer_controller #(.GROUP_HEADS(GROUP_HEADS),.CHANNEL_BASE(CHANNEL_BASE),.CHANNEL_STRIDE(CHANNEL_STRIDE)) layer (
        .clk(clk),
        .resetn(resetn),
        .cmd_valid(lc_cmd_valid),
        .cmd_ready(lc_cmd_ready),
        .cmd_clear(lc_cmd_clear),
        .cmd_layer(lc_cmd_layer),
        .cmd_position(lc_cmd_position),
        .cmd_x_addr(lc_cmd_x_addr),
        .cmd_y_addr(lc_cmd_y_addr),
        .cmd_workspace_addr(lc_cmd_workspace_addr),
        .ack(lc_ack),
        .busy(lc_busy),
        .done(lc_done),
        .faulted(lc_faulted),
        .errors(lc_errors),
        .vector_errors(lc_vector_errors),
        .matvec_errors(lc_matvec_errors),
        .multihead_errors(lc_multihead_errors),
        .cache_errors(lc_cache_errors),
        .copy_errors(lc_copy_errors),
        .attention_errors(lc_attention_errors),
        .active_stage(lc_active_stage),
        .completed_stages(lc_completed_stages),
        .stage_done(lc_stage_done),
        .cycles(lc_cycles),
        .vec_cmd_valid(lc_vec_cmd_valid),
        .vec_cmd_ready(lc_vec_cmd_ready),
        .vec_op(lc_vec_op),
        .vec_length(lc_vec_length),
        .vec_position(lc_vec_position),
        .vec_epsilon(lc_vec_epsilon),
        .vec_a_addr(lc_vec_a_addr),
        .vec_b_addr(lc_vec_b_addr),
        .vec_y_addr(lc_vec_y_addr),
        .vec_ack(lc_vec_ack),
        .vec_done(lc_vec_done),
        .vec_result_errors(lc_vec_result_errors),
        .mv_cmd_valid(lc_mv_cmd_valid),
        .mv_cmd_ready(lc_mv_cmd_ready),
        .mv_activation_addr(lc_mv_activation_addr),
        .mv_weight_addr(lc_mv_weight_addr),
        .mv_result_addr(lc_mv_result_addr),
        .mv_scale_addr(lc_mv_scale_addr),
        .mv_cols(lc_mv_cols),
        .mv_rows(lc_mv_rows),
        .mv_weight_scale(lc_mv_weight_scale),
        .mv_int16(lc_mv_int16),
        .mv_bf16_input(lc_mv_bf16_input),
        .mv_bf16_output(lc_mv_bf16_output),
        .mv_scale_from_ddr(lc_mv_scale_from_ddr),
        .mv_shift(lc_mv_shift),
        .mv_ack(lc_mv_ack),
        .mv_done(lc_mv_done),
        .mv_result_errors(lc_mv_result_errors),
        .attn_cmd_valid(lc_attn_cmd_valid),
        .attn_cmd_ready(lc_attn_cmd_ready),
        .attn_q_addr(lc_attn_q_addr),
        .attn_k_addr(lc_attn_k_addr),
        .attn_v_addr(lc_attn_v_addr),
        .attn_y_addr(lc_attn_y_addr),
        .attn_tokens(lc_attn_tokens),
        .attn_position(lc_attn_position),
        .attn_ack(lc_attn_ack),
        .attn_done(lc_attn_done),
        .attn_result_errors(lc_attn_result_errors)
    );
    assign vec_cmd_valid=(select_layer && lc_vec_cmd_valid) || (select_embedding && copy_valid) || (select_norm && seq_vec_cmd_valid);
    assign lc_vec_cmd_ready=vec_cmd_ready && select_layer;
    assign vec_op=select_layer ? lc_vec_op : select_embedding ? 3'd0 : seq_vec_op;
    assign vec_length=select_layer ? lc_vec_length : select_embedding ? copy_length : seq_vec_length;
    assign vec_position=select_layer ? lc_vec_position : select_embedding ? 16'd0 : 16'd0;
    assign vec_epsilon=select_layer ? lc_vec_epsilon : select_embedding ? 32'd0 : seq_vec_epsilon;
    assign vec_a_addr=select_layer ? lc_vec_a_addr : select_embedding ? copy_src : seq_vec_a_addr;
    assign vec_b_addr=select_layer ? lc_vec_b_addr : select_embedding ? 40'd0 : seq_vec_b_addr;
    assign vec_y_addr=select_layer ? lc_vec_y_addr : select_embedding ? copy_dst : seq_vec_y_addr;
    assign vec_ack=(select_layer && lc_vec_ack) || (select_embedding && copy_ack) || (select_norm && seq_vec_ack);
    assign lc_vec_done=vec_done;
    assign lc_vec_result_errors=vec_result_errors;
    assign mv_cmd_valid=lc_mv_cmd_valid && select_layer;
    assign lc_mv_cmd_ready=mv_cmd_ready && select_layer;
    assign mv_activation_addr=lc_mv_activation_addr;
    assign mv_weight_addr=lc_mv_weight_addr;
    assign mv_result_addr=lc_mv_result_addr;
    assign mv_scale_addr=lc_mv_scale_addr;
    assign mv_cols=lc_mv_cols;
    assign mv_rows=lc_mv_rows;
    assign mv_weight_scale=lc_mv_weight_scale;
    assign mv_int16=lc_mv_int16;
    assign mv_bf16_input=lc_mv_bf16_input;
    assign mv_bf16_output=lc_mv_bf16_output;
    assign mv_scale_from_ddr=lc_mv_scale_from_ddr;
    assign mv_shift=lc_mv_shift;
    assign mv_ack=lc_mv_ack && select_layer;
    assign lc_mv_done=mv_done;
    assign lc_mv_result_errors=mv_result_errors;
    assign attn_cmd_valid=lc_attn_cmd_valid && select_layer;
    assign lc_attn_cmd_ready=attn_cmd_ready && select_layer;
    assign attn_q_addr=lc_attn_q_addr;
    assign attn_k_addr=lc_attn_k_addr;
    assign attn_v_addr=lc_attn_v_addr;
    assign attn_y_addr=lc_attn_y_addr;
    assign attn_tokens=lc_attn_tokens;
    assign attn_position=lc_attn_position;
    assign attn_ack=lc_attn_ack && select_layer;
    assign lc_attn_done=attn_done;
    assign lc_attn_result_errors=attn_result_errors;
endmodule
