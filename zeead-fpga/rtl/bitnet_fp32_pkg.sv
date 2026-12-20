`timescale 1ns / 1ps
// Correctly rounded IEEE-754 binary32 addition and multiplication. Each
// operation is split into an operand-alignment half and a normalize/round half
// so the halves can occupy separate pipeline stages. A partial result denotes
// (-1)**sign * significand * 2**(exponent-150), or a literal special value.
package bitnet_fp32_pkg;
    localparam logic [31:0] FP32_QNAN=32'h7fc00000;

    typedef struct packed {
        logic special;
        logic [31:0] value;
        logic sign;
        logic signed [11:0] exponent;
        logic [51:0] significand;
    } fp32_partial_t;

    function automatic logic fp32_is_nan(input logic [31:0] value);
        fp32_is_nan=value[30:23]==255 && value[22:0]!=0;
    endfunction

    function automatic logic fp32_is_inf(input logic [31:0] value);
        fp32_is_inf=value[30:23]==255 && value[22:0]==0;
    endfunction

    function automatic logic [31:0] bf16_to_fp32(input logic [15:0] value);
        bf16_to_fp32={value,16'd0};
    endfunction

    // torch.maximum propagates a NaN operand, so a negative NaN is not clamped.
    function automatic logic [15:0] bf16_relu(input logic [15:0] value);
        bf16_relu=(value[14:7]==255 && value[6:0]!=0) ? value
                  : (value[15] && value[14:0]!=0) ? 16'd0 : value;
    endfunction

    typedef struct packed {
        logic [63:0] retained;
        logic increment;
    } fp32_shift_bits_t;

    // Each fixed shift jams discarded bits into bit zero. With two extra low
    // bits, the result carries retained bits, guard, and sticky together.
    // Callers keep at most 52 significant bits, so a shift of 64 rounds to 0.
    function automatic fp32_shift_bits_t fp32_shift_bits(input logic [63:0] value,
                                                          input logic signed [12:0] shift);
        logic [65:0] jammed;
        logic [5:0] distance;
        begin
            fp32_shift_bits='0;
            distance=6'(shift);
            if (shift<=0) fp32_shift_bits.retained=value << -shift;
            else if (shift<64) begin
                jammed={value,2'b00};
                if (distance[5]) jammed=(jammed>>32) | {65'd0,(|jammed[31:0])};
                if (distance[4]) jammed=(jammed>>16) | {65'd0,(|jammed[15:0])};
                if (distance[3]) jammed=(jammed>>8) | {65'd0,(|jammed[7:0])};
                if (distance[2]) jammed=(jammed>>4) | {65'd0,(|jammed[3:0])};
                if (distance[1]) jammed=(jammed>>2) | {65'd0,(|jammed[1:0])};
                if (distance[0]) jammed=(jammed>>1) | {65'd0,jammed[0]};
                fp32_shift_bits.retained=jammed[65:2];
                fp32_shift_bits.increment=jammed[1] && (jammed[0] || jammed[2]);
            end
        end
    endfunction

    function automatic logic [63:0] fp32_round_shift(input logic [63:0] value,
                                                   input logic signed [12:0] shift);
        fp32_shift_bits_t shifted;
        begin
            shifted=fp32_shift_bits(value,shift);
            fp32_round_shift=shifted.retained+{63'd0,shifted.increment};
        end
    endfunction

    // Select the highest set bit in six balanced groups. Zero maps to zero.
    function automatic logic [5:0] fp32_leading52(input logic [51:0] value);
        logic [31:0] block32;
        logic [15:0] block16;
        logic [7:0] block8;
        logic [3:0] block4;
        logic [1:0] block2;
        logic [5:0] index;
        begin
            index[5]=|value[51:32];
            block32=index[5] ? {12'd0,value[51:32]} : value[31:0];
            index[4]=|block32[31:16];
            block16=index[4] ? block32[31:16] : block32[15:0];
            index[3]=|block16[15:8];
            block8=index[3] ? block16[15:8] : block16[7:0];
            index[2]=|block8[7:4];
            block4=index[2] ? block8[7:4] : block8[3:0];
            index[1]=|block4[3:2];
            block2=index[1] ? block4[3:2] : block4[1:0];
            index[0]=block2[1];
            fp32_leading52=index;
        end
    endfunction

    function automatic logic [26:0] fp32_shift_right_jam27(input logic [26:0] value,
                                                              input logic [4:0] distance);
        logic [26:0] shifted;
        begin
            shifted=value;
            if (distance[4]) shifted=(shifted>>16) | {26'd0,(|shifted[15:0])};
            if (distance[3]) shifted=(shifted>>8) | {26'd0,(|shifted[7:0])};
            if (distance[2]) shifted=(shifted>>4) | {26'd0,(|shifted[3:0])};
            if (distance[1]) shifted=(shifted>>2) | {26'd0,(|shifted[1:0])};
            if (distance[0]) shifted=(shifted>>1) | {26'd0,shifted[0]};
            fp32_shift_right_jam27=shifted;
        end
    endfunction

    // Register between these functions to separate leading-bit/exponent
    // selection from the variable shift and round-to-nearest-even increment.
    typedef struct packed {
        logic special;
        logic [31:0] value;
        logic sign, subnormal;
        logic signed [12:0] exponent, shift;
        logic [51:0] significand;
    } fp32_round_input_t;

    // Register this classification before exponent selection and shifting.
    // The original partial retains the literal special value and signed zero.
    typedef struct packed {
        fp32_partial_t partial;
        logic [5:0] leading;
        logic zero;
    } fp32_round_leading_t;

    typedef struct packed {
        logic special;
        logic [31:0] value;
        logic sign, subnormal;
        logic signed [12:0] exponent;
        logic [24:0] retained;
        logic increment;
    } fp32_shift_round_t;

    function automatic fp32_round_leading_t fp32_classify_round(input fp32_partial_t partial);
        begin
            fp32_classify_round.partial=partial;
            fp32_classify_round.leading=fp32_leading52(partial.significand);
            fp32_classify_round.zero=partial.significand==0;
        end
    endfunction

    function automatic fp32_round_input_t fp32_finish_prepare_round(input fp32_round_leading_t classified);
        logic signed [6:0] offset, threshold;
        logic signed [11:0] weight;
        logic subnormal;
        begin
            fp32_finish_prepare_round='0;
            fp32_finish_prepare_round.sign=classified.partial.sign;
            fp32_finish_prepare_round.significand=classified.partial.significand;
            if (classified.partial.special || classified.zero) begin
                fp32_finish_prepare_round.special=1;
                fp32_finish_prepare_round.value=classified.partial.special
                    ? classified.partial.value : {classified.partial.sign,31'd0};
            end else begin
                weight=classified.partial.exponent;
                offset=$signed({1'b0,classified.leading})-7'sd23;
                threshold=7'sd23-$signed({1'b0,classified.leading});
                subnormal=weight<=$signed({{5{threshold[6]}},threshold});
                fp32_finish_prepare_round.exponent=13'(weight)+13'(offset);
                fp32_finish_prepare_round.subnormal=subnormal;
                fp32_finish_prepare_round.shift=subnormal ? 13'sd1-13'(weight) : 13'(offset);
            end
        end
    endfunction

    function automatic fp32_round_input_t fp32_prepare_round(input fp32_partial_t partial);
        fp32_prepare_round=fp32_finish_prepare_round(fp32_classify_round(partial));
    endfunction

    function automatic fp32_shift_round_t fp32_shift_round(input fp32_round_input_t prepared);
        fp32_shift_bits_t bits;
        begin
            bits=fp32_shift_bits({12'd0,prepared.significand},$signed(prepared.shift));
            fp32_shift_round='{special:prepared.special,value:prepared.value,
                sign:prepared.sign,subnormal:prepared.subnormal,exponent:prepared.exponent,
                retained:bits.retained[24:0],increment:bits.increment};
        end
    endfunction

    function automatic logic [31:0] fp32_pack_round(input fp32_shift_round_t shifted);
        logic [24:0] rounded;
        logic normalize, overflow;
        logic [7:0] exponent;
        begin
            // Each short increment uses a carry from the original lower bits,
            // so no group waits for another group's adder result.
            rounded[4:0]=shifted.retained[4:0]+{4'd0,shifted.increment};
            rounded[9:5]=shifted.retained[9:5]+{4'd0,shifted.increment && (&shifted.retained[4:0])};
            rounded[14:10]=shifted.retained[14:10]+{4'd0,shifted.increment && (&shifted.retained[9:0])};
            rounded[19:15]=shifted.retained[19:15]+{4'd0,shifted.increment && (&shifted.retained[14:0])};
            rounded[23:20]=shifted.retained[23:20]+{3'd0,shifted.increment && (&shifted.retained[19:0])};
            normalize=shifted.retained[24] ^ (shifted.increment && (&shifted.retained[23:0]));
            rounded[24]=normalize;
            exponent=shifted.exponent[7:0]+{7'd0,normalize};
            // Preserve the original signed 13-bit increment, including the
            // positive maximum wrapping to -4096 before the overflow test.
            overflow=($signed(shifted.exponent)>=13'sd255
                      && !(normalize && shifted.exponent==13'sd4095))
                     || (normalize && shifted.exponent==13'sd254);
            if(shifted.special) fp32_pack_round=shifted.value;
            else if(shifted.subnormal) fp32_pack_round={shifted.sign,7'd0,rounded[23:0]};
            else begin
                fp32_pack_round=overflow ? {shifted.sign,8'hff,23'd0}
                    : {shifted.sign,exponent,normalize ? rounded[23:1] : rounded[22:0]};
            end
        end
    endfunction

    function automatic logic [31:0] fp32_finish_round(input fp32_round_input_t prepared);
        fp32_finish_round=fp32_pack_round(fp32_shift_round(prepared));
    endfunction

    function automatic logic [31:0] fp32_round(input fp32_partial_t partial);
        begin
            fp32_round=fp32_finish_round(fp32_prepare_round(partial));
        end
    endfunction

    function automatic fp32_partial_t fp32_special(input logic [31:0] value);
        fp32_special='{special:1'b1,value:value,sign:1'b0,exponent:12'sd0,significand:52'd0};
    endfunction

    // Register this value between alignment and the signed significand sum.
    typedef struct packed {
        logic special;
        logic [31:0] value;
        logic major_sign, same_sign, zero_sign;
        logic signed [11:0] exponent;
        logic [26:0] major_significand, minor_significand;
    } fp32_add_input_t;

    // Ordering and exponent distance are registered before the alignment
    // barrel shifter in the weighted-V datapath.
    typedef struct packed {
        logic special;
        logic [31:0] value;
        logic major_sign, same_sign, zero_sign;
        logic signed [11:0] exponent;
        logic [26:0] major_significand, minor_significand;
        logic [4:0] distance;
    } fp32_add_ordered_t;

    // Guard, round and sticky bits below the aligned significands. Massive
    // cancellation only happens when the exponents differ by at most one, and
    // that case discards nothing, so three extra bits round correctly.
    function automatic fp32_add_ordered_t fp32_order_add(input logic [31:0] a, b);
        logic [31:0] major, minor;
        logic [8:0] major_exponent;
        logic [8:0] a_exponent, b_exponent;
        logic [8:0] delta_ab, delta_ba;
        logic [4:0] distance_ab, distance_ba;
        begin
            fp32_order_add='0;
            if (fp32_is_nan(a) || fp32_is_nan(b)) begin
                fp32_order_add.special=1;
                fp32_order_add.value=FP32_QNAN;
            end
            else if (fp32_is_inf(a) && fp32_is_inf(b))
                begin
                    fp32_order_add.special=1;
                    fp32_order_add.value=a[31]==b[31] ? a : FP32_QNAN;
                end
            else if (fp32_is_inf(a)) begin
                fp32_order_add.special=1;
                fp32_order_add.value=a;
            end
            else if (fp32_is_inf(b)) begin
                fp32_order_add.special=1;
                fp32_order_add.value=b;
            end
            else begin
                major=b[30:0]>a[30:0] ? b : a;
                minor=b[30:0]>a[30:0] ? a : b;
                a_exponent=a[30:23]==0 ? 9'd1 : {1'b0,a[30:23]};
                b_exponent=b[30:23]==0 ? 9'd1 : {1'b0,b[30:23]};
                delta_ab=a_exponent-b_exponent;
                delta_ba=b_exponent-a_exponent;
                distance_ab=delta_ab>9'd31 ? 5'd31 : delta_ab[4:0];
                distance_ba=delta_ba>9'd31 ? 5'd31 : delta_ba[4:0];
                major_exponent=major[30:23]==0 ? 9'd1 : {1'b0,major[30:23]};
                fp32_order_add.distance=delta_ab[8] ? distance_ba : distance_ab;
                fp32_order_add.major_sign=major[31];
                fp32_order_add.same_sign=major[31]==minor[31];
                fp32_order_add.zero_sign=a[31] && b[31];
                fp32_order_add.exponent=$signed({3'd0,major_exponent})-12'sd3;
                fp32_order_add.major_significand={major[30:23]!=0,major[22:0],3'd0};
                fp32_order_add.minor_significand={minor[30:23]!=0,minor[22:0],3'd0};
            end
        end
    endfunction

    function automatic fp32_add_input_t fp32_align_add(input fp32_add_ordered_t ordered);
        begin
            fp32_align_add.special=ordered.special;
            fp32_align_add.value=ordered.value;
            fp32_align_add.major_sign=ordered.major_sign;
            fp32_align_add.same_sign=ordered.same_sign;
            fp32_align_add.zero_sign=ordered.zero_sign;
            fp32_align_add.exponent=ordered.exponent;
            fp32_align_add.major_significand=ordered.major_significand;
            fp32_align_add.minor_significand=fp32_shift_right_jam27(
                ordered.minor_significand,ordered.distance);
        end
    endfunction

    function automatic fp32_add_input_t fp32_prepare_add(input logic [31:0] a, b);
        fp32_prepare_add=fp32_align_add(fp32_order_add(a,b));
    endfunction

    function automatic fp32_partial_t fp32_finish_add(input fp32_add_input_t prepared);
        logic [27:0] sum;
        logic sign;
        begin
            if (prepared.special) fp32_finish_add=fp32_special(prepared.value);
            else begin
                sum=prepared.same_sign
                    ? {1'b0,prepared.major_significand}+{1'b0,prepared.minor_significand}
                    : {1'b0,prepared.major_significand}-{1'b0,prepared.minor_significand};
                // Exact cancellation is +0, except for two negative zeros.
                sign=sum==0 ? prepared.zero_sign : prepared.major_sign;
                fp32_finish_add='{special:1'b0,value:32'd0,sign:sign,
                                  exponent:prepared.exponent,significand:{24'd0,sum}};
            end
        end
    endfunction

    function automatic fp32_partial_t fp32_add_partial(input logic [31:0] a, b);
        fp32_add_partial=fp32_finish_add(fp32_prepare_add(a,b));
    endfunction

    function automatic fp32_partial_t fp32_mul_partial(input logic [31:0] a, b);
        logic [8:0] a_exponent, b_exponent;
        logic [23:0] a_significand, b_significand;
        logic [47:0] product;
        begin
            if (fp32_is_nan(a) || fp32_is_nan(b)) fp32_mul_partial=fp32_special(FP32_QNAN);
            else if (fp32_is_inf(a)) fp32_mul_partial=fp32_special(b[30:0]==0 ? FP32_QNAN : {a[31]^b[31],31'h7f800000});
            else if (fp32_is_inf(b)) fp32_mul_partial=fp32_special(a[30:0]==0 ? FP32_QNAN : {a[31]^b[31],31'h7f800000});
            else begin
                a_exponent=a[30:23]==0 ? 9'd1 : {1'b0,a[30:23]};
                b_exponent=b[30:23]==0 ? 9'd1 : {1'b0,b[30:23]};
                a_significand={a[30:23]!=0,a[22:0]};
                b_significand={b[30:23]!=0,b[22:0]};
                // Assign through a full-width variable: a concatenated product
                // would be self-determined and truncate to 24 bits.
                product={24'd0,a_significand}*{24'd0,b_significand};
                fp32_mul_partial='{special:1'b0,value:32'd0,sign:a[31]^b[31],
                                   exponent:$signed({3'd0,a_exponent})+$signed({3'd0,b_exponent})-12'sd150,
                                   significand:{4'd0,product}};
            end
        end
    endfunction

    // Exact 24x24 multiplication split for a register before the full-width
    // sum. Only the caller that registers these terms selects this pipeline.
    typedef struct packed {
        fp32_partial_t partial;
        logic [40:0] low_product;
        logic [30:0] high_product;
    } fp32_mul_split_t;

    function automatic fp32_mul_split_t fp32_split_mul_partial(input logic [31:0] a,b);
        logic [8:0] a_exponent,b_exponent;
        logic [23:0] a_significand,b_significand;
        logic [40:0] low_product;
        logic [30:0] high_product;
        begin
            fp32_split_mul_partial='0;
            if (fp32_is_nan(a) || fp32_is_nan(b))
                fp32_split_mul_partial.partial=fp32_special(FP32_QNAN);
            else if (fp32_is_inf(a))
                fp32_split_mul_partial.partial=fp32_special(b[30:0]==0 ? FP32_QNAN : {a[31]^b[31],31'h7f800000});
            else if (fp32_is_inf(b))
                fp32_split_mul_partial.partial=fp32_special(a[30:0]==0 ? FP32_QNAN : {a[31]^b[31],31'h7f800000});
            else begin
                a_exponent=a[30:23]==0 ? 9'd1 : {1'b0,a[30:23]};
                b_exponent=b[30:23]==0 ? 9'd1 : {1'b0,b[30:23]};
                a_significand={a[30:23]!=0,a[22:0]};
                b_significand={b[30:23]!=0,b[22:0]};
                low_product={17'd0,a_significand}*{24'd0,b_significand[16:0]};
                high_product={7'd0,a_significand}*{24'd0,b_significand[23:17]};
                fp32_split_mul_partial.partial='{special:1'b0,value:32'd0,sign:a[31]^b[31],
                    exponent:$signed({3'd0,a_exponent})+$signed({3'd0,b_exponent})-12'sd150,
                    significand:52'd0};
                fp32_split_mul_partial.low_product=low_product;
                fp32_split_mul_partial.high_product=high_product;
            end
        end
    endfunction

    function automatic fp32_partial_t fp32_finish_split_mul(input fp32_mul_split_t split);
        logic [47:0] high_shifted,product;
        begin
            high_shifted={17'd0,split.high_product}<<17;
            product={7'd0,split.low_product}+high_shifted;
            fp32_finish_split_mul=split.partial;
            if (!split.partial.special) fp32_finish_split_mul.significand={4'd0,product};
        end
    endfunction

    // Exact specialization of fp32_mul_partial({a,16'd0},{b,16'd0}).
    // BF16 inputs have sixteen zero fraction bits, so the 24x24
    // significand product is precisely an 8x8 product followed by 32 zeros.
    function automatic fp32_partial_t bf16_mul_partial(input logic [15:0] a, b);
        logic [8:0] a_exponent,b_exponent;
        logic [7:0] a_significand,b_significand;
        logic [15:0] product;
        begin
            if ((a[14:7]==255 && a[6:0]!=0) || (b[14:7]==255 && b[6:0]!=0))
                bf16_mul_partial=fp32_special(FP32_QNAN);
            else if (a[14:7]==255)
                bf16_mul_partial=fp32_special(b[14:0]==0 ? FP32_QNAN : {a[15]^b[15],31'h7f800000});
            else if (b[14:7]==255)
                bf16_mul_partial=fp32_special(a[14:0]==0 ? FP32_QNAN : {a[15]^b[15],31'h7f800000});
            else begin
                a_exponent=a[14:7]==0 ? 9'd1 : {1'b0,a[14:7]};
                b_exponent=b[14:7]==0 ? 9'd1 : {1'b0,b[14:7]};
                a_significand={a[14:7]!=0,a[6:0]};
                b_significand={b[14:7]!=0,b[6:0]};
                product=a_significand*b_significand;
                bf16_mul_partial='{special:1'b0,value:32'd0,sign:a[15]^b[15],
                                   exponent:$signed({3'd0,a_exponent})+$signed({3'd0,b_exponent})-12'sd150,
                                   significand:{4'd0,product,32'd0}};
            end
        end
    endfunction

    function automatic integer fp32_leading(input logic [23:0] value);
        begin
            fp32_leading=0;
            for (integer index=0;index<24;index++) if (value[index]) fp32_leading=index;
        end
    endfunction

    // Significand and exponent of a finite nonzero operand, with subnormals
    // shifted up so the implicit bit is always present.
    function automatic logic [23:0] fp32_normal_significand(input logic [31:0] value);
        logic [23:0] raw;
        begin
            raw={value[30:23]!=0,value[22:0]};
            fp32_normal_significand=value[30:23]!=0 ? raw : raw << (23-fp32_leading(raw));
        end
    endfunction

    function automatic integer fp32_normal_exponent(input logic [31:0] value);
        begin
            fp32_normal_exponent=value[30:23]!=0 ? integer'(value[30:23])
                                                 : 1-(23-fp32_leading({1'b0,value[22:0]}));
        end
    endfunction

    function automatic logic [31:0] fp32_add(input logic [31:0] a, b);
        fp32_add=fp32_round(fp32_add_partial(a,b));
    endfunction

    function automatic logic [31:0] fp32_mul(input logic [31:0] a, b);
        fp32_mul=fp32_round(fp32_mul_partial(a,b));
    endfunction
endpackage
