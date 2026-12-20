`timescale 1ns / 1ps
// FP32 fused multiply-add: full 48-bit product, aligned addition, one RNE round.
// Registers separate leading-bit detection, variable shifts, and rounding.
module fp32_fma (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [31:0] in_a, in_b, in_c,
    output logic out_valid,
    input logic out_ready,
    output logic [31:0] out_value
);
    import bitnet_fp32_pkg::*;
    typedef enum logic [3:0] {
        IDLE, MULTIPLY, MULTIPLY_SUM, NORMALIZE_DETECT, NORMALIZE_SHIFT, ALIGN_ORDER, ALIGN_SHIFT,
        ADD, ROUND_PREPARE, ROUND_EXPONENT, ROUND_FINISH, EMIT
    } state_t;
    state_t state;
    fp32_partial_t product, sum;
    fp32_mul_split_t split_product;
    fp32_round_leading_t classified;
    fp32_round_input_t prepared;
    logic [31:0] operand_a, operand_b, addend;

    typedef struct packed {
        logic bypass;
        fp32_partial_t result;
        logic [47:0] product_bits;
        logic [23:0] addend_bits;
        logic [5:0] product_shift, addend_shift;
        logic signed [12:0] product_weight, addend_weight;
        logic product_sign, addend_sign;
    } detected_t;
    detected_t detected;

    typedef struct packed {
        logic bypass;
        fp32_partial_t result;
        logic [51:0] product_bits, addend_bits;
        logic signed [12:0] product_weight, addend_weight;
        logic product_sign, addend_sign;
    } normalized_t;
    normalized_t normalized;

    typedef struct packed {
        logic bypass;
        fp32_partial_t result;
        logic [51:0] major, minor;
        logic major_sign, minor_sign;
        logic signed [11:0] weight;
        logic [5:0] distance;  // Saturated at 52.
    } ordered_t;
    ordered_t ordered;

    typedef struct packed {
        logic bypass;
        fp32_partial_t result;
        logic [51:0] major, shifted;
        logic major_sign, minor_sign;
        logic signed [11:0] weight;
    } aligned_t;
    aligned_t aligned;

    function automatic detected_t detect_leading(input fp32_partial_t p,
                                                  input logic [31:0] c);
        logic [47:0] ps;
        logic [23:0] cs;
        logic [5:0] pl, cl;
        begin
            detect_leading='0;
            detect_leading.bypass=1'b1;
            if (p.special) detect_leading.result=fp32_add_partial(p.value,c);
            else if (fp32_is_nan(c)) detect_leading.result=fp32_special(FP32_QNAN);
            else if (fp32_is_inf(c)) detect_leading.result=fp32_special(c);
            else if (p.significand==0) detect_leading.result=fp32_add_partial({p.sign,31'd0},c);
            else if (c[30:0]==0) detect_leading.result=p;
            else begin
                ps=p.significand[47:0];
                cs={c[30:23]!=0,c[22:0]};
                pl=0; cl=0;
                for (integer i=0;i<48;i++) if (ps[i]) pl=6'(i);
                for (integer i=0;i<24;i++) if (cs[i]) cl=6'(i);
                // No low product bits are discarded during normalization.
                detect_leading.product_bits=ps;
                detect_leading.addend_bits=cs;
                detect_leading.product_shift=6'd50-pl;
                detect_leading.addend_shift=6'd50-cl;
                detect_leading.product_weight=13'($signed(p.exponent))-13'(6'd50-pl);
                detect_leading.addend_weight=13'({5'd0,c[30:23]==0 ? 8'd1 : c[30:23]})-13'(6'd50-cl);
                detect_leading.product_sign=p.sign;
                detect_leading.addend_sign=c[31];
                detect_leading.bypass=1'b0;
            end
        end
    endfunction

    function automatic ordered_t order_operands(input normalized_t n);
        logic product_major;
        logic [12:0] difference;
        begin
            order_operands='0;
            order_operands.bypass=n.bypass;
            order_operands.result=n.result;
            if (!n.bypass) begin
                product_major=n.product_weight>n.addend_weight ||
                    (n.product_weight==n.addend_weight && n.product_bits>=n.addend_bits);
                if (product_major) begin
                    order_operands.major=n.product_bits;
                    order_operands.minor=n.addend_bits;
                    order_operands.weight=12'(n.product_weight);
                    order_operands.major_sign=n.product_sign;
                    order_operands.minor_sign=n.addend_sign;
                    difference=13'(n.product_weight-n.addend_weight);
                end else begin
                    order_operands.major=n.addend_bits;
                    order_operands.minor=n.product_bits;
                    order_operands.weight=12'(n.addend_weight);
                    order_operands.major_sign=n.addend_sign;
                    order_operands.minor_sign=n.product_sign;
                    difference=13'(n.addend_weight-n.product_weight);
                end
                order_operands.distance=difference>=13'd52 ? 6'd52 : 6'(difference);
            end
        end
    endfunction

    // Fold every removed bit into the low sticky bit as the barrel shifter runs.
    function automatic logic [51:0] shift_right_jam(input logic [51:0] value,
                                                     input logic [5:0] distance);
        logic [51:0] shifted;
        logic sticky;
        begin
            shifted=value;
            sticky=0;
            if (distance[5]) begin sticky=sticky | (|shifted[31:0]); shifted=shifted >> 32; end
            if (distance[4]) begin sticky=sticky | (|shifted[15:0]); shifted=shifted >> 16; end
            if (distance[3]) begin sticky=sticky | (|shifted[7:0]); shifted=shifted >> 8; end
            if (distance[2]) begin sticky=sticky | (|shifted[3:0]); shifted=shifted >> 4; end
            if (distance[1]) begin sticky=sticky | (|shifted[1:0]); shifted=shifted >> 2; end
            if (distance[0]) begin sticky=sticky | shifted[0]; shifted=shifted >> 1; end
            shift_right_jam=shifted | {51'd0,sticky};
        end
    endfunction

    wire [51:0] total=aligned.major_sign==aligned.minor_sign ?
        aligned.major+aligned.shifted : aligned.major-aligned.shifted;

    assign in_ready=resetn && state==IDLE;
    assign out_valid=resetn && state==EMIT;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE;
            product<='0; split_product<='0; operand_a<=0; operand_b<=0; addend<=0;
            detected<='0; normalized<='0;
            ordered<='0; aligned<='0; sum<='0; prepared<='0; out_value<=0;
        end else case (state)
            IDLE: if (in_valid) begin
                operand_a<=in_a; operand_b<=in_b; addend<=in_c;
                state<=MULTIPLY;
            end
            MULTIPLY: begin
                split_product<=fp32_split_mul_partial(operand_a,operand_b);
                state<=MULTIPLY_SUM;
            end
            MULTIPLY_SUM: begin
                product<=fp32_finish_split_mul(split_product);
                state<=NORMALIZE_DETECT;
            end
            NORMALIZE_DETECT: begin
                detected<=detect_leading(product,addend);
                state<=NORMALIZE_SHIFT;
            end
            NORMALIZE_SHIFT: begin
                normalized.bypass<=detected.bypass;
                normalized.result<=detected.result;
                normalized.product_bits<={4'd0,detected.product_bits} << detected.product_shift;
                normalized.addend_bits<={28'd0,detected.addend_bits} << detected.addend_shift;
                normalized.product_weight<=detected.product_weight;
                normalized.addend_weight<=detected.addend_weight;
                normalized.product_sign<=detected.product_sign;
                normalized.addend_sign<=detected.addend_sign;
                state<=ALIGN_ORDER;
            end
            ALIGN_ORDER: begin
                ordered<=order_operands(normalized);
                state<=ALIGN_SHIFT;
            end
            ALIGN_SHIFT: begin
                aligned.bypass<=ordered.bypass;
                aligned.result<=ordered.result;
                aligned.major<=ordered.major;
                aligned.shifted<=shift_right_jam(ordered.minor,ordered.distance);
                aligned.major_sign<=ordered.major_sign;
                aligned.minor_sign<=ordered.minor_sign;
                aligned.weight<=ordered.weight;
                state<=ADD;
            end
            ADD: begin
                sum<=aligned.bypass ? aligned.result :
                    fp32_partial_t'('{special:1'b0,value:32'd0,
                                      sign:total!=0 && aligned.major_sign,
                                      exponent:aligned.weight,significand:total});
                state<=ROUND_PREPARE;
            end
            ROUND_PREPARE: begin classified<=fp32_classify_round(sum); state<=ROUND_EXPONENT; end
            ROUND_EXPONENT: begin prepared<=fp32_finish_prepare_round(classified); state<=ROUND_FINISH; end
            ROUND_FINISH: begin out_value<=fp32_finish_round(prepared); state<=EMIT; end
            EMIT: if (out_ready) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
endmodule
