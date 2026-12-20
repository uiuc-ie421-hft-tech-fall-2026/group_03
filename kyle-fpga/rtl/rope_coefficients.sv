`timescale 1ns / 1ps
// Generate one BF16 sin/cos pair from a 12-bit sequence position and 6-bit
// half-head dimension. Static 64-word frequency ROM, FP32 angle multiplication,
// bounded range reduction and 40 Q40 CORDIC iterations; no per-position table.
module rope_coefficients (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [11:0] in_position,
    input logic [5:0] in_dimension,
    output logic out_valid,
    input logic out_ready,
    output logic [15:0] out_cos, out_sin
);
    import bitnet_rope_pkg::*;
    import bitnet_fp32_pkg::*;
    import bitnet_float_pkg::int32_to_fp32;
    import bitnet_float_pkg::fp32_to_bf16;
    typedef enum logic [4:0] {
        IDLE,FREQUENCY,MULTIPLY,MULTIPLY_SUM,MULTIPLY_CLASSIFY,MULTIPLY_PREPARE,MULTIPLY_SHIFT,MULTIPLY_PACK,
        ANGLE,REDUCE,QUADRANT,ROTATE_SHIFT,ROTATE_ADD,
        ROUND_SIGN,ROUND_MAGNITUDE,ROUND_CLASSIFY,ROUND_PREPARE,ROUND_SHIFT,ROUND_PACK,
        ROUND_BF16,HOLD
    } state_t;
    state_t state;
    logic [31:0] frequencies[0:63];
    logic signed [53:0] angles[0:39];
    initial begin
        $readmemh("rope_frequency.mem",frequencies);
        $readmemh("rope_atan.mem",angles);
    end
    logic [31:0] frequency,position_float,angle_float;
    logic [31:0] frequency_operand,position_operand;
    fp32_partial_t product;
    fp32_mul_split_t product_split;
    fp32_round_leading_t product_leading, cos_leading, sin_leading;
    fp32_round_input_t product_prepared, cos_prepared, sin_prepared;
    fp32_shift_round_t product_shifted, cos_shifted, sin_shifted;
    fp32_partial_t cos_partial, sin_partial;
    logic [31:0] cos_float, sin_float;
    logic signed [43:0] cos_signed, sin_signed;
    logic signed [53:0] z;
    logic signed [43:0] x,y;
    logic signed [43:0] dx_reg, dy_reg;
    logic signed [53:0] angle_step;
    logic [3:0] reduction_bit;
    logic [5:0] iteration;
    logic negate;
    wire signed [53:0] reduction=ROPE_TWO_PI<<reduction_bit;
    function automatic fp32_partial_t fixed_partial(input logic signed [43:0] value);
        logic [43:0] magnitude;
        begin
            magnitude=value[43] ? -value : value;
            fixed_partial='{special:1'b0,value:32'd0,sign:value[43],
                           exponent:12'sd110,significand:{8'd0,magnitude}};
        end
    endfunction
    assign in_ready=resetn && state==IDLE;
    assign out_valid=resetn && state==HOLD;
    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; out_cos<=0; out_sin<=0;
            z<=0; x<=0; y<=0; iteration<=0; reduction_bit<=0; negate<=0;
            product<='0; product_prepared<='0; product_shifted<='0;
            product_split<='0;
            product_leading<='0; cos_leading<='0; sin_leading<='0;
            frequency_operand<=0; position_operand<=0;
            cos_partial<='0; sin_partial<='0;
            cos_prepared<='0; sin_prepared<='0;
            cos_shifted<='0; sin_shifted<='0;
            cos_signed<=0; sin_signed<=0; cos_float<=0; sin_float<=0;
            dx_reg<=0; dy_reg<=0; angle_step<=0;
        end else case (state)
            IDLE: if (in_valid) begin
                frequency<=frequencies[in_dimension];
                position_float<=int32_to_fp32({20'd0,in_position});
                state<=FREQUENCY;
            end
            FREQUENCY: begin
                frequency_operand<=frequency;
                position_operand<=position_float;
                state<=MULTIPLY;
            end
            MULTIPLY: begin
                product_split<=fp32_split_mul_partial(position_operand,frequency_operand);
                state<=MULTIPLY_SUM;
            end
            MULTIPLY_SUM: begin
                product<=fp32_finish_split_mul(product_split);
                state<=MULTIPLY_CLASSIFY;
            end
            MULTIPLY_CLASSIFY: begin
                product_leading<=fp32_classify_round(product);
                state<=MULTIPLY_PREPARE;
            end
            MULTIPLY_PREPARE: begin
                product_prepared<=fp32_finish_prepare_round(product_leading);
                state<=MULTIPLY_SHIFT;
            end
            MULTIPLY_SHIFT: begin
                product_shifted<=fp32_shift_round(product_prepared);
                state<=MULTIPLY_PACK;
            end
            MULTIPLY_PACK: begin
                angle_float<=fp32_pack_round(product_shifted);
                state<=ANGLE;
            end
            ANGLE: begin
                if (angle_float==0) begin out_cos<=16'h3f80; out_sin<=0; state<=HOLD; end
                else begin
                    // min nonzero angle is >2**-19, so exponent >=108. A
                    // 24-bit significand loses at most two low bits in Q40.
                    if (angle_float[30:23]>=110)
                        z<=$signed({30'd0,1'b1,angle_float[22:0]})<<(angle_float[30:23]-8'd110);
                    else z<=$signed({30'd0,1'b1,angle_float[22:0]})>> (8'd110-angle_float[30:23]);
                    reduction_bit<=9; state<=REDUCE;
                end
            end
            REDUCE: begin
                if (z>=reduction) z<=z-reduction;
                if (reduction_bit==0) state<=QUADRANT;
                else reduction_bit<=reduction_bit-1;
            end
            QUADRANT: begin
                // Reduce [0,2*pi) into [-pi/2,pi/2], flipping both outputs
                // in the middle half of the circle.
                negate<=0;
                if (z>ROPE_PI+(ROPE_PI>>>1)) z<=z-ROPE_TWO_PI;
                else if (z>(ROPE_PI>>>1)) begin z<=z-ROPE_PI; negate<=1; end
                x<=ROPE_GAIN; y<=0; iteration<=0; state<=ROTATE_SHIFT;
            end
            ROTATE_SHIFT: begin
                dx_reg<=y>>>iteration;
                dy_reg<=x>>>iteration;
                angle_step<=angles[iteration];
                state<=ROTATE_ADD;
            end
            ROTATE_ADD: begin
                if (z>=0) begin x<=x-dx_reg; y<=y+dy_reg; z<=z-angle_step; end
                else begin x<=x+dx_reg; y<=y-dy_reg; z<=z+angle_step; end
                if (iteration==39) state<=ROUND_SIGN;
                else begin iteration<=iteration+1; state<=ROTATE_SHIFT; end
            end
            ROUND_SIGN: begin
                cos_signed<=negate ? -x : x;
                sin_signed<=negate ? -y : y;
                state<=ROUND_MAGNITUDE;
            end
            ROUND_MAGNITUDE: begin
                cos_partial<=fixed_partial(cos_signed);
                sin_partial<=fixed_partial(sin_signed);
                state<=ROUND_CLASSIFY;
            end
            ROUND_CLASSIFY: begin
                cos_leading<=fp32_classify_round(cos_partial);
                sin_leading<=fp32_classify_round(sin_partial);
                state<=ROUND_PREPARE;
            end
            ROUND_PREPARE: begin
                cos_prepared<=fp32_finish_prepare_round(cos_leading);
                sin_prepared<=fp32_finish_prepare_round(sin_leading);
                state<=ROUND_SHIFT;
            end
            ROUND_SHIFT: begin
                cos_shifted<=fp32_shift_round(cos_prepared);
                sin_shifted<=fp32_shift_round(sin_prepared);
                state<=ROUND_PACK;
            end
            ROUND_PACK: begin
                cos_float<=fp32_pack_round(cos_shifted);
                sin_float<=fp32_pack_round(sin_shifted);
                state<=ROUND_BF16;
            end
            ROUND_BF16: begin
                out_cos<=fp32_to_bf16(cos_float);
                out_sin<=fp32_to_bf16(sin_float);
                state<=HOLD;
            end
            HOLD: if (out_ready) state<=IDLE;
            default: state<=IDLE;
        endcase
    end
endmodule
