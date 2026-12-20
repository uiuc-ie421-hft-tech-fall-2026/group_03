`timescale 1ns / 1ps
// One pair of half-split head elements per cycle. The same coefficient applies
// to both halves: y0=BF16(BF16(x0*cos)+BF16(-x1*sin)),
//                    y1=BF16(BF16(x1*cos)+BF16( x0*sin)).
// Coefficients are supplied by the position engine, not computed in this block.
module bf16_rope_pair (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [15:0] in_low, in_high, in_cos, in_sin,
    input logic in_last,
    output logic out_valid,
    input logic out_ready,
    output logic [15:0] out_low, out_high,
    output logic out_last, out_error
);
    import bitnet_fp32_pkg::*;
    import bitnet_float_pkg::fp32_to_bf16;
    fp32_partial_t products[0:3], sums[0:1];
    logic [15:0] rounded[0:3];
    fp32_round_leading_t product_classified[0:3];
    fp32_round_input_t product_prepared[0:3],sum_prepared[0:1];
    logic [31:0] product_fp32[0:3],sum_fp32[0:1];
    fp32_shift_round_t product_shifted[0:3],sum_shifted[0:1];
    fp32_add_input_t sum_aligned[0:1];
    fp32_add_ordered_t sum_ordered[0:1];
    logic [15:0] low_operand, high_operand, cos_operand, sin_operand;
    logic [13:0] valid, last;
    wire advance=!valid[13] || out_ready;
    assign in_ready=resetn && advance;
    assign out_valid=resetn && valid[13];
    assign out_last=last[13];
    assign out_error=out_low[14:7]==255 || out_high[14:7]==255;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            valid<=0; last<=0; out_low<=0; out_high<=0;
        end else if (advance) begin
            valid<={valid[12:0],in_valid};
            last<={last[12:0],in_last};
            if (in_valid) begin
                low_operand<=in_low; high_operand<=in_high;
                cos_operand<=in_cos; sin_operand<=in_sin;
            end
            if (valid[0]) begin
                products[0]<=bf16_mul_partial(low_operand,cos_operand);
                products[1]<=bf16_mul_partial({~high_operand[15],high_operand[14:0]},sin_operand);
                products[2]<=bf16_mul_partial(high_operand,cos_operand);
                products[3]<=bf16_mul_partial(low_operand,sin_operand);
            end
            if (valid[1]) for (integer i=0;i<4;i++) product_classified[i]<=fp32_classify_round(products[i]);
            if (valid[2]) for (integer i=0;i<4;i++) product_prepared[i]<=fp32_finish_prepare_round(product_classified[i]);
            if (valid[3]) for (integer i=0;i<4;i++) product_shifted[i]<=fp32_shift_round(product_prepared[i]);
            if (valid[4]) for (integer i=0;i<4;i++) product_fp32[i]<=fp32_pack_round(product_shifted[i]);
            if (valid[5]) for (integer i=0;i<4;i++) rounded[i]<=fp32_to_bf16(product_fp32[i]);
            if (valid[6]) begin
                sum_ordered[0]<=fp32_order_add({rounded[0],16'd0},{rounded[1],16'd0});
                sum_ordered[1]<=fp32_order_add({rounded[2],16'd0},{rounded[3],16'd0});
            end
            if (valid[7]) for (integer i=0;i<2;i++) sum_aligned[i]<=fp32_align_add(sum_ordered[i]);
            if (valid[8]) for (integer i=0;i<2;i++) sums[i]<=fp32_finish_add(sum_aligned[i]);
            if (valid[9]) for (integer i=0;i<2;i++) sum_prepared[i]<=fp32_prepare_round(sums[i]);
            if (valid[10]) for (integer i=0;i<2;i++) sum_shifted[i]<=fp32_shift_round(sum_prepared[i]);
            if (valid[11]) for (integer i=0;i<2;i++) sum_fp32[i]<=fp32_pack_round(sum_shifted[i]);
            if (valid[12]) begin
                out_low<=fp32_to_bf16(sum_fp32[0]);
                out_high<=fp32_to_bf16(sum_fp32[1]);
            end
        end
    end
endmodule
