`timescale 1ns / 1ps
// Four elastic stages. IEEE BF16 round-nearest-even, gradual underflow, signed
// zero and canonical quiet NaN. Error flags any nonfinite input/output or the
// incoming error. For BF16 operands the exact 16-bit significand product has
// enough precision to reproduce BF16(FP32(a)*FP32(b)), including subnormals.
module bf16_mul (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [15:0] in_a, in_b,
    input logic in_last, in_error,
    output logic out_valid,
    input logic out_ready,
    output logic [15:0] out_value,
    output logic out_last, out_error
);
    logic product_valid, product_ready, normal_valid, normal_ready;
    logic shift_valid, shift_ready;
    logic sign_q, last_q, error_q, special_q;
    logic [15:0] product_q, special_value_q;
    logic signed [9:0] power_q;
    logic normal_sign, normal_last, normal_error, normal_special, normal_zero, normal_subnormal;
    logic [15:0] normal_product, normal_special_value;
    logic signed [9:0] normal_exponent, normal_shift;
    logic shift_sign, shift_last, shift_error, shift_special, shift_zero, shift_subnormal;
    logic [15:0] shift_special_value;
    logic signed [9:0] shift_exponent;
    logic [8:0] shift_mantissa;
    logic [15:0] rounded;
    wire [7:0] a_mantissa={in_a[14:7]!=0,in_a[6:0]};
    wire [7:0] b_mantissa={in_b[14:7]!=0,in_b[6:0]};
    wire a_special=in_a[14:7]==255;
    wire b_special=in_b[14:7]==255;
    wire nan_result=(a_special && in_a[6:0]!=0) || (b_special && in_b[6:0]!=0) ||
                    (a_special && in_b[14:0]==0) || (b_special && in_a[14:0]==0);
    wire signed [9:0] product_leading=$signed({6'd0,leading16(product_q)});
    wire signed [9:0] product_exponent=product_leading+power_q+10'sd127;
    function automatic logic [3:0] leading16(input logic [15:0] value);
        logic [7:0] half;
        logic [3:0] quarter;
        logic [1:0] pair;
        logic [3:0] index;
        begin
            index[3]=|value[15:8];
            half=index[3] ? value[15:8] : value[7:0];
            index[2]=|half[7:4];
            quarter=index[2] ? half[7:4] : half[3:0];
            index[1]=|quarter[3:2];
            pair=index[1] ? quarter[3:2] : quarter[1:0];
            index[0]=pair[1];
            leading16=index;
        end
    endfunction

    // The product has only 16 significant bits. Shifts beyond 16 round to
    // zero, so no 32/64-bit variable mask or comparator is needed.
    function automatic logic [8:0] round_product(input logic [15:0] value,
                                                  input logic signed [9:0] shift);
        logic [17:0] jammed;
        logic [4:0] distance;
        begin
            if (shift<=0) round_product=9'(value << -shift);
            else if (shift>=17) round_product=0;
            else begin
                distance=5'(shift);
                jammed={value,2'b00};
                if (distance[4]) jammed=(jammed>>16) | {17'd0,(|jammed[15:0])};
                if (distance[3]) jammed=(jammed>>8) | {17'd0,(|jammed[7:0])};
                if (distance[2]) jammed=(jammed>>4) | {17'd0,(|jammed[3:0])};
                if (distance[1]) jammed=(jammed>>2) | {17'd0,(|jammed[1:0])};
                if (distance[0]) jammed=(jammed>>1) | {17'd0,jammed[0]};
                round_product=9'(jammed[17:2])
                    + 9'(jammed[1] && (jammed[0] || jammed[2]));
            end
        end
    endfunction

    function automatic logic [15:0] pack_product(input logic sign, special, zero, subnormal,
        input logic [15:0] special_value, input logic signed [9:0] exponent,
        input logic [8:0] mantissa);
        logic signed [9:0] rounded_exponent;
        begin
            rounded_exponent=exponent+10'(mantissa[8]);
            if (special) pack_product=special_value;
            else if (zero) pack_product={sign,15'd0};
            else if (subnormal) pack_product={sign,7'd0,mantissa[7:0]};
            else if (rounded_exponent>=10'sd255) pack_product={sign,8'hff,7'd0};
            else pack_product={sign,8'(rounded_exponent),
                               mantissa[8] ? 7'd0 : mantissa[6:0]};
        end
    endfunction

    assign shift_ready=!out_valid || out_ready;
    assign normal_ready=!shift_valid || shift_ready;
    assign product_ready=!normal_valid || normal_ready;
    assign in_ready=resetn && (!product_valid || product_ready);
    assign rounded=pack_product(shift_sign,shift_special,shift_zero,shift_subnormal,
                                shift_special_value,shift_exponent,shift_mantissa);
    always_ff @(posedge clk) begin
        if (!resetn) begin
            product_valid<=0; product_q<=0; power_q<=0; sign_q<=0;
            last_q<=0; error_q<=0; special_q<=0; special_value_q<=0;
            normal_valid<=0; normal_product<=0; normal_exponent<=0; normal_shift<=0;
            normal_sign<=0; normal_last<=0; normal_error<=0; normal_special<=0;
            normal_zero<=0; normal_subnormal<=0; normal_special_value<=0;
            shift_valid<=0; shift_mantissa<=0; shift_exponent<=0;
            shift_sign<=0; shift_last<=0; shift_error<=0; shift_special<=0;
            shift_zero<=0; shift_subnormal<=0; shift_special_value<=0;
            out_valid<=0; out_value<=0; out_last<=0; out_error<=0;
        end else begin
            if (in_ready) begin
                product_valid<=in_valid;
                if (in_valid) begin
                    product_q<=a_mantissa*b_mantissa;
                    power_q<=10'(in_a[14:7]==0 ? 1 : in_a[14:7])+
                             10'(in_b[14:7]==0 ? 1 : in_b[14:7])-10'd268;
                    sign_q<=in_a[15]^in_b[15]; last_q<=in_last;
                    error_q<=in_error || a_special || b_special;
                    special_q<=a_special || b_special;
                    special_value_q<=nan_result ? 16'h7fc0 : {in_a[15]^in_b[15],8'hff,7'd0};
                end
            end
            if (product_ready) begin
                normal_valid<=product_valid;
                if (product_valid) begin
                    normal_product<=product_q;
                    normal_exponent<=product_exponent;
                    normal_subnormal<=product_exponent<=0;
                    normal_shift<=product_exponent<=0
                        ? -10'sd133-power_q : product_leading-10'sd7;
                    normal_zero<=product_q==0;
                    normal_sign<=sign_q; normal_last<=last_q; normal_error<=error_q;
                    normal_special<=special_q; normal_special_value<=special_value_q;
                end
            end
            if (normal_ready) begin
                shift_valid<=normal_valid;
                if (normal_valid) begin
                    shift_mantissa<=round_product(normal_product,normal_shift);
                    shift_exponent<=normal_exponent;
                    shift_sign<=normal_sign; shift_last<=normal_last;
                    shift_error<=normal_error; shift_special<=normal_special;
                    shift_zero<=normal_zero; shift_subnormal<=normal_subnormal;
                    shift_special_value<=normal_special_value;
                end
            end
            if (shift_ready) begin
                out_valid<=shift_valid;
                if (shift_valid) begin
                    out_value<=rounded; out_last<=shift_last;
                    out_error<=shift_error || rounded[14:7]==255;
                end
            end
        end
    end
endmodule
