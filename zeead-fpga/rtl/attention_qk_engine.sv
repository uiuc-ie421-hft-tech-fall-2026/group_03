`timescale 1ns / 1ps
// One Q head reused across 1..4096 contiguous cached K heads. Each head has
// 128 BF16 elements, transported in sixteen 128-bit beats. Output scores are
// scalar BF16, ready for the softmax row buffer. Position applies causal masking.
module attention_qk_engine #(
    // 1: hold the query in a 16 x 128-bit distributed RAM read by beat, like the K
    // buffer, instead of a 2048-bit register behind a 128-way element mux. Same
    // values on the same cycles; it only takes routing pressure off the U55C build.
    parameter integer QUERY_LUTRAM = 0
) (
    input logic clk, resetn,
    input logic cmd_valid,
    output logic cmd_ready,
    input logic [12:0] cmd_tokens, cmd_position,
    input logic ack,
    output logic busy, done,
    output logic [2:0] errors, // descriptor, stream marker, non-finite arithmetic
    input logic [127:0] q_data, k_data,
    input logic q_valid, q_last, k_valid, k_last,
    output logic q_ready, k_ready,
    output logic [15:0] out_score,
    output logic out_valid, out_last,
    input logic out_ready
);
    import bitnet_fp32_pkg::*;
    import bitnet_float_pkg::fp32_to_bf16;
    // Six independent K rows share the six-cycle accumulator pipeline. A row
    // returns only after its previous FP32 sum has retired, preserving the
    // CPU's reversed-adjacent-pair accumulation order without issue bubbles.
    typedef enum logic [3:0] {IDLE,LOAD_Q,LOAD_K,ISSUE,DRAIN,DOT,SCALE,SCALE_COMBINE,PREPARE_SCORE,
                              FINISH_PREPARE_SCORE,SHIFT_SCORE,ROUND_SCORE,PACK_SCORE,EMIT} state_t;
    state_t state;
    logic [2047:0] query;
    logic [127:0] q_capture_data;
    logic [3:0] q_capture_beat;
    logic q_capture_valid;
    // One asynchronous 128-bit read and one synchronous write. A final short
    // batch issues zero-valued dummy rows without reading extra K stream beats.
    (* ram_style = "distributed" *) logic [127:0] key_words [0:95];
    logic [12:0] tokens, position, token;
    logic [3:0] beat;
    logic [6:0] element;
    logic [2:0] load_lane,issue_lane,emit_lane,batch_count;
    wire [6:0] operand_element={element[6:1],~element[0]};
    wire [15:0] query_element;
    if (QUERY_LUTRAM != 0) begin: query_ram
        (* ram_style = "distributed" *) logic [127:0] query_words [0:15];
        always_ff @(posedge clk) if (resetn && q_capture_valid) query_words[q_capture_beat]<=q_capture_data;
        wire [127:0] query_beat=query_words[operand_element[6:3]];
        assign query_element=query_beat[operand_element[2:0]*16+:16];
    end else begin: query_register
        assign query_element=query[operand_element*16+:16];
    end
    wire [127:0] key_beat=key_words[{issue_lane,operand_element[6:3]}];
    wire [15:0] key_element=issue_lane>=batch_count ? 16'd0 : key_beat[operand_element[2:0]*16+:16];
    logic [10:0] valid;
    logic [2:0] lane [0:10];
    logic [15:0] selected_query,selected_key;
    fp32_round_leading_t product_leading,scale_leading;
    fp32_round_input_t product_round,sum_round,scale_round;
    fp32_shift_round_t product_shifted,sum_shifted,scale_shifted;
    fp32_add_ordered_t sum_ordered;
    fp32_add_input_t sum_prepared;
    logic [15:0] dot_bf16;
    wire [7:0] scale_significand={dot_bf16[14:7]!=0,dot_bf16[6:0]};
    // BF16-to-FP32 appends sixteen zero fraction bits. Its exact 8x24
    // significand product fits one DSP and is registered before special-value
    // selection and the unchanged FP32 normalize/round pipeline.
    (* use_dsp="yes" *) logic [31:0] scale_product;
    logic [31:0] score_fp32;
    logic [31:0] product,total[0:5];
    fp32_partial_t product_partial,sum_partial,scale_partial;
    wire [31:0] rounded_product=fp32_pack_round(product_shifted);
    wire [31:0] rounded_sum=fp32_pack_round(sum_shifted);
    wire [15:0] rounded_dot=fp32_to_bf16(total[emit_lane]);
    wire [15:0] rounded_score=fp32_to_bf16(score_fp32);
    assign cmd_ready=resetn && state==IDLE;
    assign q_ready=resetn && state==LOAD_Q;
    assign k_ready=resetn && state==LOAD_K;
    assign out_valid=resetn && state==EMIT;
    assign out_last=token==tokens-1;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; busy<=0; done<=0; errors<=0; out_score<=0;
            q_capture_valid<=0;
            tokens<=0; position<=0; token<=0; beat<=0; element<=0;
            load_lane<=0; issue_lane<=0; emit_lane<=0; batch_count<=0;
            valid<=0; product<=0;
            for (integer i=0;i<11;i++) lane[i]<=0;
            for (integer i=0;i<6;i++) total[i]<=0;
        end else begin
            if (ack) done<=0;
            q_capture_valid<=q_valid && q_ready;
            if (q_valid && q_ready) begin
                q_capture_data<=q_data;
                q_capture_beat<=beat;
            end
            if (QUERY_LUTRAM == 0 && q_capture_valid) query[q_capture_beat*128+:128]<=q_capture_data;
            valid<={valid[9:0],state==ISSUE};
            lane[0]<=issue_lane;
            for (integer i=1;i<11;i++) lane[i]<=lane[i-1];
            if (state==ISSUE) begin
                selected_query<=query_element; selected_key<=key_element;
                if (query_element[14:7]==255 || key_element[14:7]==255) errors[2]<=1;
            end
            if (valid[0])
                product_partial<=bf16_mul_partial(selected_query,selected_key);
            if (valid[1]) product_leading<=fp32_classify_round(product_partial);
            if (valid[2]) product_round<=fp32_finish_prepare_round(product_leading);
            if (valid[3]) product_shifted<=fp32_shift_round(product_round);
            if (valid[4]) begin
                product<=rounded_product;
                if (rounded_product[30:23]==255) errors[2]<=1;
            end
            if (valid[5]) sum_ordered<=fp32_order_add(total[lane[5]],product);
            if (valid[6]) sum_prepared<=fp32_align_add(sum_ordered);
            if (valid[7]) sum_partial<=fp32_finish_add(sum_prepared);
            if (valid[8]) sum_round<=fp32_prepare_round(sum_partial);
            if (valid[9]) sum_shifted<=fp32_shift_round(sum_round);
            if (valid[10]) begin
                total[lane[10]]<=rounded_sum;
                if (rounded_sum[30:23]==255) errors[2]<=1;
            end
            case (state)
                IDLE: if (cmd_valid) begin
                    done<=0; errors<=0; token<=0; beat<=0; element<=0;
                    load_lane<=0; issue_lane<=0; emit_lane<=0; batch_count<=0;
                    if (cmd_tokens==0 || cmd_tokens>4096 || cmd_position>=cmd_tokens) begin
                        done<=1; errors<=1;
                    end else begin
                        tokens<=cmd_tokens; position<=cmd_position;
                        state<=LOAD_Q; busy<=1;
                    end
                end
                LOAD_Q: if (q_valid) begin
                    if (q_last!=(beat==15)) errors[1]<=1;
                    beat<=beat+1;
                    if (beat==15) begin
                        batch_count<=tokens>=6 ? 3'd6 : tokens[2:0];
                        state<=LOAD_K;
                    end
                end
                LOAD_K: if (k_valid) begin
                    key_words[{load_lane,beat}]<=k_data;
                    if (k_last!=(beat==15 && token+{10'd0,load_lane}==tokens-1)) errors[1]<=1;
                    beat<=beat+1;
                    if (beat==15) begin
                        if (load_lane+1<batch_count) load_lane<=load_lane+1;
                        else begin
                            element<=0; issue_lane<=0; emit_lane<=0;
                            for (integer i=0;i<6;i++) total[i]<=0;
                            state<=ISSUE;
                        end
                    end
                end
                ISSUE: begin
                    issue_lane<=issue_lane==5 ? 0 : issue_lane+1;
                    if (issue_lane==5) begin
                        element<=element+1;
                        if (element==127) state<=DRAIN;
                    end
                end
                DRAIN: if (valid==0) state<=DOT;
                DOT: begin dot_bf16<=rounded_dot; state<=SCALE; end
                SCALE: begin
                    scale_product<=scale_significand*24'hb504f3;
                    if (dot_bf16[14:7]==255) errors[2]<=1;
                    state<=SCALE_COMBINE;
                end
                SCALE_COMBINE: begin
                    if (dot_bf16[14:7]==255)
                        scale_partial<=fp32_special(dot_bf16[6:0]!=0 ? FP32_QNAN :
                                                    {dot_bf16[15],31'h7f800000});
                    else
                        scale_partial<='{special:1'b0,value:32'd0,sign:dot_bf16[15],
                            exponent:$signed({4'd0,dot_bf16[14:7]==0 ? 8'd1 : dot_bf16[14:7]})-12'sd27,
                            significand:{4'd0,scale_product,16'd0}};
                    state<=PREPARE_SCORE;
                end
                PREPARE_SCORE: begin
                    scale_leading<=fp32_classify_round(scale_partial); state<=FINISH_PREPARE_SCORE;
                end
                FINISH_PREPARE_SCORE: begin
                    scale_round<=fp32_finish_prepare_round(scale_leading); state<=SHIFT_SCORE;
                end
                SHIFT_SCORE: begin scale_shifted<=fp32_shift_round(scale_round); state<=ROUND_SCORE; end
                ROUND_SCORE: begin
                    score_fp32<=fp32_pack_round(scale_shifted); state<=PACK_SCORE;
                end
                PACK_SCORE: begin
                    out_score<=token>position ? 16'hff7f : rounded_score;
                    if (rounded_score[14:7]==255) errors[2]<=1;
                    state<=EMIT;
                end
                EMIT: if (out_ready) begin
                    if (token==tokens-1) begin busy<=0; done<=1; state<=IDLE; end
                    else begin
                        token<=token+1;
                        if (emit_lane!=batch_count-1) begin emit_lane<=emit_lane+1; state<=DOT; end
                        else begin
                            beat<=0; load_lane<=0;
                            batch_count<=tokens-(token+1)>=6 ? 3'd6 : tokens-(token+1);
                            state<=LOAD_K;
                        end
                    end
                end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
