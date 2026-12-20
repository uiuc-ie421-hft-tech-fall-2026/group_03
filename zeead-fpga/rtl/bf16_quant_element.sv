`timescale 1ns / 1ps
// One BF16 activation -> ActQuant int8 level -> exact shared int16 coefficient.
// Seven elastic stages: decoded operands, significand product, leading-bit selection, FP32 rounding,
// integer rounding, ROM, sign application. The scale is positive normal FP32 from bf16_quant_params;
// the activation belongs to that vector (so its rounded magnitude is <=127).
// Bad operands, out-of-range levels/banks, or incoming errors return zero+error.
module bf16_quant_element (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [15:0] in_value,
    input logic [31:0] in_scale,
    input logic [7:0] in_bank,
    input logic in_last, in_error,
    output logic out_valid,
    input logic out_ready,
    output logic signed [15:0] out_coefficient,
    output logic signed [7:0] out_q,
    output logic out_last, out_error
);
    import bitnet_float_pkg::*;
    // 128 ordinary banks fit exactly in 16K entries; the 128-entry floor
    // bank must not double the block-ROM address depth for the entire table.
    logic [14:0] coefficient_init[0:16511];
    (* rom_style="block" *) logic [14:0] coefficient_main[0:16383];
    (* rom_style="distributed" *) logic [14:0] coefficient_floor[0:127];
    initial begin
        $readmemh("quant_coeff.mem",coefficient_init);
        for(integer i=0;i<16384;i++) coefficient_main[i]=coefficient_init[i];
        for(integer i=0;i<128;i++) coefficient_floor[i]=coefficient_init[16384+i];
    end
    function automatic logic [4:0] leading32(input logic [31:0] value);
        logic [15:0] block16;
        logic [7:0] block8;
        logic [3:0] block4;
        logic [1:0] block2;
        logic [4:0] index;
        begin
            index[4]=|value[31:16];
            block16=index[4] ? value[31:16] : value[15:0];
            index[3]=|block16[15:8];
            block8=index[3] ? block16[15:8] : block16[7:0];
            index[2]=|block8[7:4];
            block4=index[2] ? block8[7:4] : block8[3:0];
            index[1]=|block4[3:2];
            block2=index[1] ? block4[3:2] : block4[1:0];
            index[0]=block2[1];
            leading32=index;
        end
    endfunction

    // Match round_shift for this module's bounded signed shift inputs without
    // its variable mask, subtract, and remainder comparison.
    function automatic logic [31:0] round_jam32(input logic [31:0] value,
                                                  input logic signed [10:0] shift);
        logic [33:0] jammed;
        logic [4:0] distance;
        begin
            distance=shift[4:0];
            if (shift<=0) round_jam32=value << -shift;
            else if (shift>11'sd32) round_jam32=0;
            else if (shift==11'sd32) round_jam32=value>32'h80000000 ? 32'd1 : 32'd0;
            else begin
                jammed={value,2'b00};
                if (distance[4]) jammed=(jammed>>16) | {33'd0,(|jammed[15:0])};
                if (distance[3]) jammed=(jammed>>8) | {33'd0,(|jammed[7:0])};
                if (distance[2]) jammed=(jammed>>4) | {33'd0,(|jammed[3:0])};
                if (distance[1]) jammed=(jammed>>2) | {33'd0,(|jammed[1:0])};
                if (distance[0]) jammed=(jammed>>1) | {33'd0,jammed[0]};
                round_jam32=jammed[33:2]
                    + {31'd0,(jammed[1] && (jammed[0] || jammed[2]))};
            end
        end
    endfunction

    logic operand_valid, operand_ready, product_valid, product_ready, detect_valid, detect_ready;
    logic round_valid, round_ready, level_valid, level_ready, rom_valid, rom_ready;
    logic [31:0] product_q, detect_product_q, rounded_product, rounded_q, level;
    logic [7:0] mantissa_q, operand_bank;
    logic [23:0] scale_mantissa_q;
    logic signed [9:0] operand_power;
    logic operand_sign,operand_last,operand_error;
    logic signed [5:0] product_shift_q;
    logic signed [10:0] detect_integer_shift_q, integer_shift_q;
    logic round_overflow,round_sign,round_last,round_error;
    logic [7:0] round_bank;
    logic signed [9:0] power_q;
    logic [7:0] bank_q;
    logic sign_q,last_q,error_q,detect_overflow,detect_sign,detect_last,detect_error;
    logic [7:0] detect_bank;
    logic level_sign,level_last,level_error,rom_sign,rom_last,rom_error;
    logic [7:0] level_bank;
    logic [6:0] level_q,rom_level;
    logic [14:0] coefficient_q;
    // Both ROM indices are sliced to their declared depths. An invalid bank
    // may read any entry; rom_error masks coefficient and level at the output.
    wire [14:0] coefficient_address={level_bank,level_q};
    wire [4:0] product_leading=leading32(product_q);
    wire [7:0] mantissa={in_value[14:7]!=0,in_value[6:0]};
    always_comb begin
        // Preserve the FP32 product rounding before the integer rounding.
        rounded_product=round_jam32(detect_product_q,11'($signed(product_shift_q)));
        if (round_overflow) level=128;
        else level=round_jam32(rounded_q,integer_shift_q);
    end
    assign rom_ready=!out_valid || out_ready;
    assign level_ready=!rom_valid || rom_ready;
    assign round_ready=!level_valid || level_ready;
    assign detect_ready=!round_valid || round_ready;
    assign product_ready=!detect_valid || detect_ready;
    assign operand_ready=!product_valid || product_ready;
    assign in_ready=resetn && (!operand_valid || operand_ready);
    always_ff @(posedge clk) if (level_valid && level_ready) begin
        if(coefficient_address[14]) coefficient_q<=coefficient_floor[coefficient_address[6:0]];
        else coefficient_q<=coefficient_main[coefficient_address[13:0]];
    end
    always_ff @(posedge clk) begin
        if (!resetn) begin
            operand_valid<=0; mantissa_q<=0; scale_mantissa_q<=0; operand_power<=0;
            operand_bank<=0; operand_sign<=0; operand_last<=0; operand_error<=0;
            product_valid<=0; product_q<=0; power_q<=0; bank_q<=0; sign_q<=0; last_q<=0; error_q<=0;
            detect_valid<=0; detect_product_q<=0; product_shift_q<=0;
            detect_integer_shift_q<=0; detect_overflow<=0; detect_sign<=0;
            detect_last<=0; detect_error<=0; detect_bank<=0;
            round_valid<=0; rounded_q<=0; integer_shift_q<=0; round_overflow<=0;
            round_sign<=0; round_last<=0; round_error<=0; round_bank<=0;
            level_valid<=0; level_q<=0; level_bank<=0;
            level_sign<=0; level_last<=0; level_error<=0;
            rom_valid<=0; rom_sign<=0; rom_last<=0; rom_error<=0; rom_level<=0;
            out_valid<=0; out_coefficient<=0; out_q<=0; out_last<=0; out_error<=0;
        end else begin
            if (in_ready) begin
                operand_valid<=in_valid;
                if (in_valid) begin
                    mantissa_q<=mantissa;
                    scale_mantissa_q<={1'b1,in_scale[22:0]};
                    operand_power<=10'(in_value[14:7]==0 ? 1 : in_value[14:7])+10'(in_scale[30:23])-10'd284;
                    operand_bank<=in_bank; operand_sign<=in_value[15]; operand_last<=in_last;
                    operand_error<=in_error || in_value[14:7]==255 || in_scale[31] ||
                             in_scale[30:23]==0 || in_scale[30:23]==255 || in_bank>128;
                end
            end
            if (operand_ready) begin
                product_valid<=operand_valid;
                if (operand_valid) begin
                    product_q<=mantissa_q*scale_mantissa_q;
                    power_q<=operand_power;
                    bank_q<=operand_bank; sign_q<=operand_sign; last_q<=operand_last;
                    error_q<=operand_error;
                end
            end
            if (product_ready) begin
                detect_valid<=product_valid;
                if (product_valid) begin
                    detect_product_q<=product_q;
                    product_shift_q<=6'($signed({1'b0,product_leading})-6'sd23);
                    detect_integer_shift_q<=11'(23-$signed({1'b0,product_leading})-$signed(power_q));
                    detect_overflow<=$signed({1'b0,product_leading})+$signed(power_q)>=7;
                    detect_sign<=sign_q; detect_last<=last_q;
                    detect_error<=error_q; detect_bank<=bank_q;
                end
            end
            if (detect_ready) begin
                round_valid<=detect_valid;
                if (detect_valid) begin
                    rounded_q<=rounded_product;
                    integer_shift_q<=detect_integer_shift_q;
                    round_overflow<=detect_overflow;
                    round_sign<=detect_sign; round_last<=detect_last;
                    round_error<=detect_error; round_bank<=detect_bank;
                end
            end
            if (round_ready) begin
                level_valid<=round_valid;
                if (round_valid) begin
                    level_q<=level[6:0]; level_bank<=round_bank;
                    level_sign<=round_sign; level_last<=round_last;
                    level_error<=round_error || level>127;
                end
            end
            if (level_ready) begin
                rom_valid<=level_valid;
                if (level_valid) begin
                    rom_sign<=level_sign; rom_last<=level_last; rom_error<=level_error; rom_level<=level_q;
                end
            end
            if (rom_ready) begin
                out_valid<=rom_valid;
                if (rom_valid) begin
                    out_last<=rom_last; out_error<=rom_error;
                    out_coefficient<=rom_error ? 16'd0 : rom_sign ? -$signed({1'b0,coefficient_q}) : $signed({1'b0,coefficient_q});
                    out_q<=rom_error ? 8'd0 : rom_sign ? -$signed({1'b0,rom_level}) : $signed({1'b0,rom_level});
                end
            end
        end
    end
endmodule
