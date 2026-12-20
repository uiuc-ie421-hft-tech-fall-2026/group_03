`timescale 1ns / 1ps
// Correctly rounded IEEE-754 binary32 square root by restoring digit
// recurrence, two radicand bits per cycle. The significand is pre-shifted so
// the radicand always holds an even power of two times a value in [1,4), which
// makes the 25-bit root land in [2**24, 2**25) for every finite input.
module fp32_sqrt (
    input logic clk, resetn,
    input logic in_valid,
    output logic in_ready,
    input logic [31:0] in_value,
    output logic out_valid,
    output logic [31:0] out_result
);
    import bitnet_fp32_pkg::*;
    localparam integer STEPS=25;
    typedef enum logic [2:0] {IDLE,INITIALIZE,ITERATE,ROUND_PREPARE,
                              ROUND_SHIFT,ROUND_PACK} state_t;
    state_t state;
    logic [49:0] radicand;
    logic [27:0] remainder;
    logic [24:0] root;
    logic [4:0] step;
    logic signed [11:0] exponent;
    logic [23:0] normalized_significand;
    logic signed [11:0] normalized_exponent;
    fp32_round_input_t round_input;
    fp32_shift_round_t round_shifted;
    wire [27:0] extended={remainder[25:0],radicand[49:48]};
    wire [27:0] trial={1'b0,root,2'b01};
    wire subtract=extended>=trial;
    // The unbiased weight of the significand, then the nearest even exponent
    // at or below it. Parity of the value plus 23 follows bit zero alone.
    wire signed [11:0] start_base=normalized_exponent-12'sd150;
    wire start_odd=!start_base[0];
    wire signed [11:0] start_even=start_base+(start_odd ? 12'sd22 : 12'sd23);
    wire [5:0] start_shift=start_odd ? 6'd26 : 6'd25;
    assign in_ready=resetn && state==IDLE;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            state<=IDLE; out_valid<=0; out_result<=0;
            radicand<=0; remainder<=0; root<=0; step<=0; exponent<=0;
            normalized_significand<=0; normalized_exponent<=0;
            round_input<='0; round_shifted<='0;
        end else begin
            out_valid<=0;
            case (state)
                IDLE: if (in_valid) begin
                    if (fp32_is_nan(in_value) || (in_value[31] && in_value[30:0]!=0)) begin
                        out_result<=FP32_QNAN; out_valid<=1;
                    end else if (in_value[30:0]==0 || fp32_is_inf(in_value)) begin
                        out_result<=in_value; out_valid<=1;
                    end else begin
                        normalized_significand<=fp32_normal_significand(in_value);
                        normalized_exponent<=12'(fp32_normal_exponent(in_value));
                        state<=INITIALIZE;
                    end
                end
                INITIALIZE: begin
                    radicand<=50'(normalized_significand) << start_shift;
                    remainder<=0; root<=0; step<=0; state<=ITERATE;
                    exponent<=12'sd125+(start_even >>> 1);
                end
                ITERATE: begin
                    remainder<=subtract ? extended-trial : extended;
                    root<={root[23:0],subtract};
                    radicand<={radicand[47:0],2'd0};
                    step<=step+1;
                    if (step==STEPS-1) state<=ROUND_PREPARE;
                end
                ROUND_PREPARE: begin
                    // One extra low bit carries the remainder sticky flag.
                    round_input<=fp32_prepare_round('{special:1'b0,value:32'd0,
                        sign:1'b0,exponent:exponent,
                        significand:{26'd0,root,remainder!=0}});
                    state<=ROUND_SHIFT;
                end
                ROUND_SHIFT: begin
                    round_shifted<=fp32_shift_round(round_input);
                    state<=ROUND_PACK;
                end
                ROUND_PACK: begin
                    out_result<=fp32_pack_round(round_shifted);
                    out_valid<=1; state<=IDLE;
                end
                default: state<=IDLE;
            endcase
        end
    end
endmodule
