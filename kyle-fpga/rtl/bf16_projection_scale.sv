`timescale 1ns / 1ps
// Elastic stages implementing the verified projection output contract:
// BF16(BF16(ldexp(FP32(int32_sum), shift)) * BF16(weight_scale)).
// Keep FP32 integer-conversion rounding: direct int32->BF16 is not equivalent.
module bf16_projection_scale (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic signed [31:0] in_sum,
    input logic signed [8:0] in_shift,
    input logic [15:0] in_weight_scale,
    input logic in_last, in_error,
    output logic out_valid,
    input logic out_ready,
    output logic [15:0] out_value,
    output logic out_last, out_error
);
    import bitnet_float_pkg::*;
    function automatic logic [4:0] leading32(input logic [31:0] value);
        logic [15:0] half;
        logic [7:0] quarter;
        logic [3:0] nibble;
        logic [1:0] pair;
        logic [4:0] index;
        begin
            index[4]=|value[31:16];
            half=index[4] ? value[31:16] : value[15:0];
            index[3]=|half[15:8];
            quarter=index[3] ? half[15:8] : half[7:0];
            index[2]=|quarter[7:4];
            nibble=index[2] ? quarter[7:4] : quarter[3:0];
            index[1]=|nibble[3:2];
            pair=index[1] ? nibble[3:2] : nibble[1:0];
            index[0]=pair[1];
            leading32=index;
        end
    endfunction

    // Convert a 32-bit magnitude to the 25-bit integer FP32 mantissa. Only
    // leading positions 24..31 discard bits; their shifts are at most eight.
    function automatic logic [24:0] integer_mantissa(input logic [31:0] magnitude,
                                                      input logic [4:0] leading);
        logic [33:0] jammed;
        logic [3:0] distance;
        begin
            if (leading<=23) integer_mantissa=25'(magnitude << (5'd23-leading));
            else begin
                distance=4'(leading-5'd23);
                jammed={magnitude,2'b00};
                if (distance[3]) jammed=(jammed>>8) | {33'd0,(|jammed[7:0])};
                if (distance[2]) jammed=(jammed>>4) | {33'd0,(|jammed[3:0])};
                if (distance[1]) jammed=(jammed>>2) | {33'd0,(|jammed[1:0])};
                if (distance[0]) jammed=(jammed>>1) | {33'd0,jammed[0]};
                integer_mantissa=25'(jammed[33:2])
                    + 25'(jammed[1] && (jammed[0] || jammed[2]));
            end
        end
    endfunction

    // An underflowed normal FP32 significand has 24 meaningful bits. Shift
    // distances above 24 round to zero; distances 1..24 keep guard and sticky.
    function automatic logic [23:0] round_underflow24(input logic [23:0] significand,
                                                       input logic [4:0] distance);
        logic [25:0] jammed;
        begin
            jammed={significand,2'b00};
            if (distance[4]) jammed=(jammed>>16) | {25'd0,(|jammed[15:0])};
            if (distance[3]) jammed=(jammed>>8) | {25'd0,(|jammed[7:0])};
            if (distance[2]) jammed=(jammed>>4) | {25'd0,(|jammed[3:0])};
            if (distance[1]) jammed=(jammed>>2) | {25'd0,(|jammed[1:0])};
            if (distance[0]) jammed=(jammed>>1) | {25'd0,jammed[0]};
            round_underflow24=jammed[25:2]
                + {23'd0,(jammed[1] && (jammed[0] || jammed[2]))};
        end
    endfunction

    function automatic logic [31:0] scaled_fp32(input logic [31:0] value,
                                                  input logic signed [9:0] exponent);
        logic [4:0] distance;
        logic [23:0] subnormal;
        begin
            distance=5'(10'sd1-exponent);
            subnormal=round_underflow24({1'b1,value[22:0]},distance);
            if (value[30:0]==0) scaled_fp32=value;
            else if (exponent>=10'sd255) scaled_fp32={value[31],8'hff,23'd0};
            else if (exponent>0) scaled_fp32={value[31],8'(exponent),value[22:0]};
            else if (exponent < -10'sd23) scaled_fp32={value[31],31'd0};
            else scaled_fp32={value[31],7'd0,subnormal};
        end
    endfunction

    typedef struct packed {
        logic [31:0] magnitude;
        logic sign;
        logic signed [8:0] shift;
        logic [15:0] scale;
        logic last, error;
    } magnitude_stage_t;
    typedef struct packed {
        logic [31:0] magnitude;
        logic [4:0] leading;
        logic sign;
        logic signed [8:0] shift;
        logic [15:0] scale;
        logic last, error;
    } leading_stage_t;
    typedef struct packed {
        logic [24:0] mantissa;
        logic [4:0] leading;
        logic zero, sign;
        logic signed [8:0] shift;
        logic [15:0] scale;
        logic last, error;
    } extracted_stage_t;
    magnitude_stage_t magnitude_q;
    leading_stage_t leading_q;
    extracted_stage_t extracted_q;
    logic magnitude_valid, magnitude_ready, leading_valid, leading_ready;
    logic extracted_valid, extracted_ready;
    logic converted_valid, converted_ready, exponent_valid, exponent_ready;
    logic scaled_valid, scaled_ready, linear_valid, linear_ready;
    logic [31:0] converted, exponent_value_q, scaled_q;
    logic signed [8:0] shift_q;
    logic signed [9:0] exponent_q;
    logic [15:0] scale_q, exponent_scale_q, scaled_scale_q, linear_q, linear_scale_q;
    logic last_q, error_q, exponent_last_q, exponent_error_q;
    logic scaled_last_q, scaled_error_q, linear_last_q, linear_error_q;
    assign scaled_ready=!linear_valid || linear_ready;
    assign exponent_ready=!scaled_valid || scaled_ready;
    assign converted_ready=!exponent_valid || exponent_ready;
    assign extracted_ready=!converted_valid || converted_ready;
    assign leading_ready=!extracted_valid || extracted_ready;
    assign magnitude_ready=!leading_valid || leading_ready;
    assign in_ready=resetn && (!magnitude_valid || magnitude_ready);
    always_ff @(posedge clk) begin
        if (!resetn) begin
            magnitude_valid<=0; magnitude_q<='0;
            leading_valid<=0; leading_q<='0;
            extracted_valid<=0; extracted_q<='0;
            converted_valid<=0; converted<=0; shift_q<=0; scale_q<=0; last_q<=0; error_q<=0;
            exponent_valid<=0; exponent_value_q<=0; exponent_q<=0;
            exponent_scale_q<=0; exponent_last_q<=0; exponent_error_q<=0;
            scaled_valid<=0; scaled_q<=0; scaled_scale_q<=0;
            scaled_last_q<=0; scaled_error_q<=0;
            linear_valid<=0; linear_q<=0; linear_scale_q<=0; linear_last_q<=0; linear_error_q<=0;
        end else begin
            if (in_ready) begin
                magnitude_valid<=in_valid;
                if (in_valid) begin
                    magnitude_q.magnitude<=in_sum[31] ? -$unsigned(in_sum) : $unsigned(in_sum);
                    magnitude_q.sign<=in_sum[31]; magnitude_q.shift<=in_shift;
                    magnitude_q.scale<=in_weight_scale;
                    magnitude_q.last<=in_last; magnitude_q.error<=in_error;
                end
            end
            if (magnitude_ready) begin
                leading_valid<=magnitude_valid;
                if (magnitude_valid) begin
                    leading_q.magnitude<=magnitude_q.magnitude;
                    leading_q.leading<=leading32(magnitude_q.magnitude);
                    leading_q.sign<=magnitude_q.sign; leading_q.shift<=magnitude_q.shift;
                    leading_q.scale<=magnitude_q.scale;
                    leading_q.last<=magnitude_q.last; leading_q.error<=magnitude_q.error;
                end
            end
            if (leading_ready) begin
                extracted_valid<=leading_valid;
                if (leading_valid) begin
                    extracted_q.mantissa<=integer_mantissa(leading_q.magnitude,leading_q.leading);
                    extracted_q.leading<=leading_q.leading;
                    extracted_q.zero<=leading_q.magnitude==0;
                    extracted_q.sign<=leading_q.sign; extracted_q.shift<=leading_q.shift;
                    extracted_q.scale<=leading_q.scale;
                    extracted_q.last<=leading_q.last; extracted_q.error<=leading_q.error;
                end
            end
            if (extracted_ready) begin
                converted_valid<=extracted_valid;
                if (extracted_valid) begin
                    converted<=extracted_q.zero ? 32'd0 :
                        {extracted_q.sign,
                         8'(8'd127+{3'd0,extracted_q.leading}+{7'd0,extracted_q.mantissa[24]}),
                         extracted_q.mantissa[24] ? extracted_q.mantissa[23:1]
                                                  : extracted_q.mantissa[22:0]};
                    shift_q<=extracted_q.shift; scale_q<=extracted_q.scale;
                    last_q<=extracted_q.last; error_q<=extracted_q.error;
                end
            end
            if (converted_ready) begin
                exponent_valid<=converted_valid;
                if (converted_valid) begin
                    exponent_value_q<=converted;
                    exponent_q<=10'({1'b0,converted[30:23]})+10'($signed(shift_q));
                    exponent_scale_q<=scale_q; exponent_last_q<=last_q; exponent_error_q<=error_q;
                end
            end
            if (exponent_ready) begin
                scaled_valid<=exponent_valid;
                if (exponent_valid) begin
                    scaled_q<=scaled_fp32(exponent_value_q,exponent_q);
                    scaled_scale_q<=exponent_scale_q;
                    scaled_last_q<=exponent_last_q; scaled_error_q<=exponent_error_q;
                end
            end
            if (scaled_ready) begin
                linear_valid<=scaled_valid;
                if (scaled_valid) begin
                    linear_q<=fp32_to_bf16(scaled_q);
                    linear_scale_q<=scaled_scale_q;
                    linear_last_q<=scaled_last_q; linear_error_q<=scaled_error_q;
                end
            end
        end
    end
    bf16_mul multiply (
        .clk(clk),.resetn(resetn),.in_valid(linear_valid),.in_ready(linear_ready),
        .in_a(linear_q),.in_b(linear_scale_q),.in_last(linear_last_q),.in_error(linear_error_q),
        .out_valid(out_valid),.out_ready(out_ready),.out_value(out_value),.out_last(out_last),.out_error(out_error)
    );
endmodule
