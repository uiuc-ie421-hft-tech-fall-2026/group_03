`timescale 1ns / 1ps
// Fixed BitNet head: 128 BF16 pairs -> BF16 dot -> FP32 scale -> BF16 score.
// Products and the serial FP32 sum each use two stages. Accept one pair every
// two cycles; no reassociation or fused multiply-add changes the contract.
// Each group of 128 accepted pairs is a head, regardless of last-marker errors.
module bf16_attention_score (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [15:0] in_q, in_k,
    input logic in_last,
    output logic out_valid,
    input logic out_ready,
    output logic [15:0] out_dot, out_score,
    output logic [1:0] out_errors
);
    import bitnet_fp32_pkg::*;
    import bitnet_float_pkg::fp32_to_bf16;
    typedef enum logic [2:0] {RUN, DRAIN, ROUND_SCORE, OUTPUT_SCORE} state_t;
    state_t state;
    logic phase;
    logic [6:0] index;
    fp32_partial_t product_partial, sum_partial, scale_partial;
    logic product_partial_valid, product_valid, sum_valid;
    logic [31:0] product, total;
    logic [1:0] errors;
    wire [31:0] rounded_product=fp32_round(product_partial);
    wire [31:0] rounded_sum=fp32_round(sum_partial);
    wire [15:0] rounded_dot=fp32_to_bf16(total);
    wire [15:0] rounded_score=fp32_to_bf16(fp32_round(scale_partial));
    assign in_ready=resetn && state==RUN && !phase;
    assign out_valid=resetn && state==OUTPUT_SCORE;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=RUN; phase<=0; index<=0; total<=0; errors<=0;
            product_partial_valid<=0; product_valid<=0; sum_valid<=0;
            out_dot<=0; out_score<=0; out_errors<=0;
        end else begin
            if (state==RUN || state==DRAIN) begin
                phase<=!phase;
                if (!phase) begin
                    product_partial_valid<=in_valid && in_ready;
                    if (in_valid && in_ready) begin
                        product_partial<=fp32_mul_partial({in_q,16'd0},{in_k,16'd0});
                        if (in_last!=(index==127)) errors[0]<=1;
                        if (in_q[14:7]==255 || in_k[14:7]==255) errors[1]<=1;
                        index<=index+1;
                        if (index==127) state<=DRAIN;
                    end
                    sum_valid<=product_valid;
                    product_valid<=0;
                    if (product_valid) sum_partial<=fp32_add_partial(total,product);
                end else begin
                    product_partial_valid<=0;
                    if (product_partial_valid) begin
                        product<=rounded_product; product_valid<=1;
                        if (rounded_product[30:23]==255) errors[1]<=1;
                    end
                    sum_valid<=0;
                    if (sum_valid) begin
                        total<=rounded_sum;
                        if (rounded_sum[30:23]==255) errors[1]<=1;
                    end
                end
            end
            if (state==DRAIN && !product_partial_valid && !product_valid && !sum_valid) begin
                out_dot<=rounded_dot;
                // FP32(1/sqrt(128)), pinned head dimension; not a PS parameter.
                scale_partial<=fp32_mul_partial({rounded_dot,16'd0},32'h3db504f3);
                state<=ROUND_SCORE;
            end
            if (state==ROUND_SCORE) begin
                out_score<=rounded_score;
                out_errors<=errors | {out_dot[14:7]==255 || rounded_score[14:7]==255,1'b0};
                state<=OUTPUT_SCORE;
            end
            if (out_valid && out_ready) begin
                state<=RUN; phase<=0; index<=0; total<=0; errors<=0;
            end
        end
    end
endmodule
