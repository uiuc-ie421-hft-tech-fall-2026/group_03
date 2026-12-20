`timescale 1ns / 1ps
// Correctly rounded IEEE-754 binary32 division by restoring long division.
// One quotient bit per cycle; the final remainder collapses into a sticky bit
// below the retained quotient, so the shared rounding stage stays exact.
// RMSNorm needs two divisions per vector, so throughput is not a concern.
module fp32_divide (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [31:0] in_a, in_b,
    output logic out_valid,
    output logic [31:0] out_value
);
    import bitnet_fp32_pkg::*;
    localparam integer STEPS=26;
    typedef enum logic [2:0] {IDLE,NORMALIZE,INITIALIZE,ITERATE,ROUND_CLASSIFY,
                              ROUND_PREPARE,ROUND_SHIFT,ROUND_PACK} state_t;
    state_t state;
    logic [31:0] operand_a, operand_b;
    logic [23:0] numerator, divisor, remainder;
    logic [26:0] quotient;
    logic [4:0] step;
    logic signed [11:0] exponent;
    logic sign;
    fp32_round_leading_t round_leading;
    fp32_round_input_t round_input;
    fp32_shift_round_t round_shifted;
    wire [24:0] shifted={remainder,1'b0};
    wire subtract=shifted>={1'b0,divisor};
    // Both significands lie in [2**23, 2**24), so the quotient lies in (0.5, 2)
    // and one pre-subtraction is needed to bring the remainder below the
    // divisor before the restoring recurrence becomes valid.
    wire [23:0] first_significand=fp32_normal_significand(operand_a);
    wire [23:0] second_significand=fp32_normal_significand(operand_b);
    wire first_subtract=numerator>=divisor;
    // Twenty-six quotient bits plus a sticky bit sit below the retained
    // significand, so the shared rounding stage sees an exact tie or a
    // decided comparison.
    wire signed [11:0] start_exponent=12'sd123+12'(fp32_normal_exponent(operand_a))
                                             -12'(fp32_normal_exponent(operand_b));
    assign in_ready=resetn && state==IDLE;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; out_valid<=0; out_value<=0;
            operand_a<=0; operand_b<=0; round_leading<='0;
            numerator<=0; divisor<=0; remainder<=0; quotient<=0;
            step<=0; exponent<=0; sign<=0; round_input<='0; round_shifted<='0;
        end else begin
            out_valid<=0;
            case (state)
                IDLE: if (in_valid) begin
                    sign<=in_a[31]^in_b[31];
                    if (fp32_is_nan(in_a) || fp32_is_nan(in_b) ||
                        (fp32_is_inf(in_a) && fp32_is_inf(in_b)) ||
                        (in_a[30:0]==0 && in_b[30:0]==0)) begin
                        out_value<=FP32_QNAN; out_valid<=1;
                    end else if (fp32_is_inf(in_a) || in_b[30:0]==0) begin
                        out_value<={in_a[31]^in_b[31],31'h7f800000}; out_valid<=1;
                    end else if (fp32_is_inf(in_b) || in_a[30:0]==0) begin
                        out_value<={in_a[31]^in_b[31],31'd0}; out_valid<=1;
                    end else begin
                        operand_a<=in_a; operand_b<=in_b;
                        state<=NORMALIZE;
                    end
                end
                NORMALIZE: begin
                    numerator<=first_significand;
                    divisor<=second_significand;
                    exponent<=start_exponent;
                    state<=INITIALIZE;
                end
                INITIALIZE: begin
                    remainder<=first_subtract ? numerator-divisor : numerator;
                    quotient<={26'd0,first_subtract};
                    step<=0;
                    state<=ITERATE;
                end
                ITERATE: begin
                    remainder<=subtract ? 24'(shifted-{1'b0,divisor}) : 24'(shifted);
                    quotient<={quotient[25:0],subtract};
                    step<=step+1;
                    if (step==STEPS-1) state<=ROUND_CLASSIFY;
                end
                ROUND_CLASSIFY: begin
                    round_leading<=fp32_classify_round('{special:1'b0,value:32'd0,
                        sign:sign,exponent:exponent,
                        significand:{24'd0,quotient,remainder!=0}});
                    state<=ROUND_PREPARE;
                end
                ROUND_PREPARE: begin
                    round_input<=fp32_finish_prepare_round(round_leading);
                    state<=ROUND_SHIFT;
                end
                ROUND_SHIFT: begin
                    round_shifted<=fp32_shift_round(round_input);
                    state<=ROUND_PACK;
                end
                ROUND_PACK: begin
                    out_value<=fp32_pack_round(round_shifted);
                    out_valid<=1; state<=IDLE;
                end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
