`timescale 1ns / 1ps
package bitnet_float_pkg;
    // Unsigned shift with round-to-nearest, ties-to-even. Left shifts are exact
    // for the bounded significands used below; large right shifts become zero.
    function automatic logic [31:0] round_shift(input logic [31:0] value, input integer shift);
        logic [31:0] retained, remainder, halfway;
        begin
            if (shift<=0) round_shift=value << -shift;
            else if (shift>32) round_shift=0;
            else if (shift==32) round_shift=value>32'h80000000 ? 1 : 0;
            else begin
                retained=value >> shift;
                remainder=value & ((32'd1 << shift)-1);
                halfway=32'd1 << (shift-1);
                round_shift=retained + (remainder>halfway || (remainder==halfway && retained[0]));
            end
        end
    endfunction

    function automatic logic [31:0] int32_to_fp32(input logic signed [31:0] value);
        logic [31:0] magnitude, mantissa;
        integer leading, exponent;
        begin
            magnitude=value[31] ? -$unsigned(value) : $unsigned(value);
            leading=0;
            for (integer bit_index=0;bit_index<32;bit_index++)
                if (magnitude[bit_index]) leading=bit_index;
            mantissa=round_shift(magnitude,leading-23);
            if (mantissa[24]) begin mantissa=mantissa >> 1; leading=leading+1; end
            exponent=leading+127;
            int32_to_fp32=magnitude==0 ? 0 : {value[31],8'(exponent),mantissa[22:0]};
        end
    endfunction

    // Input is the normal-or-zero result of int32_to_fp32. The intermediate
    // FP32 underflow rounding is preserved before a later BF16 conversion.
    function automatic logic [31:0] scale_integer_fp32(input logic [31:0] value,
                                                       input logic signed [8:0] shift);
        integer exponent;
        logic [31:0] mantissa;
        begin
            exponent=integer'({1'b0,value[30:23]})+$signed(shift);
            mantissa=0;
            if (value[30:0]==0) scale_integer_fp32=value;
            else if (exponent>=255) scale_integer_fp32={value[31],8'hff,23'd0};
            else if (exponent>0) scale_integer_fp32={value[31],8'(exponent),value[22:0]};
            else begin
                mantissa=round_shift({8'd0,1'b1,value[22:0]},1-exponent);
                // Rounding can promote the largest subnormal to minimum normal.
                scale_integer_fp32={value[31],7'd0,mantissa[23:0]};
            end
        end
    endfunction

    function automatic logic [15:0] fp32_to_bf16(input logic [31:0] value);
        logic [31:0] rounded;
        begin
            rounded=value+32'h7fff+value[16];
            fp32_to_bf16=(value[30:23]==255 && value[22:0]!=0) ? 16'h7fc0 : rounded[31:16];
        end
    endfunction

    // Exact finite BF16 product: magnitude * 2**power, before BF16 rounding.
    // Eight-bit input significands need at most sixteen product bits.
    function automatic logic [15:0] bf16_product_round(input logic sign,
        input logic [15:0] magnitude, input logic signed [9:0] power);
        integer leading, exponent;
        logic [31:0] mantissa;
        begin
            leading=0;
            for (integer bit_index=0;bit_index<16;bit_index++)
                if (magnitude[bit_index]) leading=bit_index;
            exponent=leading+$signed(power)+127;
            mantissa=0;
            if (magnitude==0) bf16_product_round={sign,15'd0};
            else if (exponent<=0) begin
                mantissa=round_shift({16'd0,magnitude},-133-$signed(power));
                bf16_product_round={sign,7'd0,mantissa[7:0]};
            end else begin
                mantissa=round_shift({16'd0,magnitude},leading-7);
                if (mantissa[8]) begin mantissa=mantissa >> 1; exponent=exponent+1; end
                bf16_product_round=exponent>=255 ? {sign,8'hff,7'd0} : {sign,8'(exponent),mantissa[6:0]};
            end
        end
    endfunction
endpackage
